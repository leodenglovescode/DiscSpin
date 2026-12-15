import AVFoundation
import Foundation

private struct AudioChunk: @unchecked Sendable {
    // The reader relinquishes this PCM buffer after filling it.
    let buffer: AVAudioPCMBuffer
    let firstFrame: AVAudioFramePosition
    let totalFrames: AVAudioFramePosition
    let hdcd: HDCDStatus
}

private actor OpticalReader {
    private var file: AVAudioFile?
    private var totalFrames: AVAudioFramePosition = 0
    private var decoder: HDCDDecoder?
    private var detectedTracks: Set<URL> = []

    func read(_ url: URL, frame: AVAudioFramePosition?, time: TimeInterval, decodeHDCD: Bool) throws -> AudioChunk {
        try Task.checkCancellation()
        if file?.url != url {
            let opened = try AVAudioFile(forReading: url)
            totalFrames = opened.length
            file = opened
        }
        guard let file, totalFrames > 0 else { throw DiscError.emptyTrack }
        let total = totalFrames
        let rate = file.processingFormat.sampleRate
        let firstFrame = min(total - 1, frame ?? AVAudioFramePosition(time * rate))
        if frame == nil || file.framePosition != firstFrame {
            let source = file.fileFormat.streamDescription.pointee
            let isCDPCM = source.mFormatID == kAudioFormatLinearPCM && source.mBitsPerChannel == 16
                && source.mChannelsPerFrame == 2 && source.mSampleRate == Double(AudioCDFormat.sampleRate)
            decoder = isCDPCM ? HDCDDecoder() : nil
            if let decoder, decodeHDCD, firstFrame > 0, detectedTracks.contains(url) {
                let preroll = min(firstFrame, AVAudioFramePosition(rate * 2))
                file.framePosition = firstFrame - preroll
                if let lead = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(preroll)),
                   (try? file.read(into: lead, frameCount: AVAudioFrameCount(preroll))) != nil,
                   lead.frameLength > 0 {
                    _ = decoder.process(lead, decode: true, preroll: true)
                }
                try Task.checkCancellation()
            }
            file.framePosition = firstFrame
        }
        let count = AVAudioFrameCount(min(AVAudioFramePosition(rate), total - firstFrame))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else {
            throw DiscError.emptyTrack
        }
        try file.read(into: buffer, frameCount: count)
        try Task.checkCancellation()
        guard buffer.frameLength > 0 else { throw DiscError.emptyTrack }
        let hdcd = decoder?.process(buffer, decode: decodeHDCD) ?? .none
        if hdcd.detected { detectedTracks.insert(url) }
        return AudioChunk(buffer: buffer, firstFrame: firstFrame, totalFrames: total, hdcd: hdcd)
    }

    func close() { file = nil }
}

@MainActor
final class CDPlayback {
    private struct Graph {
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        var format: AVAudioFormat

        init(format: AVAudioFormat) {
            self.format = format
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
    }

    private struct Boundary {
        let index: Int
        let sample: AVAudioFramePosition
        let offset: TimeInterval
        let duration: TimeInterval
        let hdcd: HDCDStatus
    }

    private var graph: Graph?
    private var reader = OpticalReader()
    private var readTask: Task<Void, Never>?
    private var tracks: [DiscTrack] = []
    private var readIndex = 0
    private var readFrame: AVAudioFramePosition?
    private var startOffset = 0.0
    private var timeline: [Boundary] = []
    private var tail: AVAudioFramePosition = 0
    private var lastSample: AVAudioFramePosition = 0
    private var wantsPlayback = false
    private var tapInstalled = false
    private let meter = SpectrumMeter()

    var onError: ((Error) -> Void)?
    var volume: Float = 0.85 { didSet { graph?.node.volume = volume } }
    var decodesHDCD = true
    var measuresSpectrum = false { didSet { updateTap() } }
    var hasTrack: Bool { !tracks.isEmpty }
    var spectrum: [Float] { meter.values }
    var buffering: Bool { wantsPlayback && (graph?.node.isPlaying != true) }

    func load(_ tracks: [DiscTrack], index: Int, at time: TimeInterval = 0, playing: Bool) {
        resetTimeline()
        self.tracks = tracks
        readIndex = index
        startOffset = time
        wantsPlayback = playing
        fill()
    }

    func resume() {
        wantsPlayback = true
        do { try startIfReady() }
        catch { onError?(error) }
        fill()
    }

    func pause() {
        wantsPlayback = false
        graph?.node.pause()
        meter.clear()
    }

    @discardableResult
    func close() -> Task<Void, Never> {
        resetTimeline()
        wantsPlayback = false
        tracks = []
        let oldReader = reader
        reader = OpticalReader()
        let released = Task { await oldReader.close() }
        if tapInstalled {
            graph?.engine.mainMixerNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        graph?.engine.stop()
        graph = nil
        meter.clear()
        return released
    }

    func tick() -> (index: Int, position: TimeInterval, duration: TimeInterval, ended: Bool, hdcd: HDCDStatus)? {
        let graph = self.graph
        if let node = graph?.node, node.isPlaying,
           let render = node.lastRenderTime, let time = node.playerTime(forNodeTime: render) {
            lastSample = max(lastSample, min(tail, time.sampleTime))
        }
        let ended = !timeline.isEmpty && readIndex == tracks.count && lastSample >= tail
        if wantsPlayback, !ended {
            // Pause before starving the render timeline, then resume once more PCM is queued.
            if let graph, readIndex < tracks.count, tail - lastSample < AVAudioFramePosition(graph.format.sampleRate * 0.08) {
                graph.node.pause()
            }
            fill()
            do { try startIfReady() }
            catch { onError?(error) }
        }
        while timeline.count >= 2 && timeline[1].sample <= lastSample { timeline.removeFirst() }
        guard let graph, let boundary = timeline.first else { return nil }
        let position = boundary.offset + Double(lastSample - boundary.sample) / graph.format.sampleRate
        return (boundary.index, min(boundary.duration, position), boundary.duration, ended, boundary.hdcd)
    }

    private func resetTimeline() {
        readTask?.cancel()
        readTask = nil
        graph?.node.stop()
        timeline = []
        tail = 0
        lastSample = 0
        readFrame = nil
    }

    private func fill() {
        guard readTask == nil, tracks.indices.contains(readIndex) else { return }
        if let graph, tail - lastSample >= AVAudioFramePosition(graph.format.sampleRate * 6) { return }
        let url = tracks[readIndex].file
        let frame = readFrame
        let offset = startOffset
        let reader = self.reader
        let decodeHDCD = decodesHDCD
        readTask = Task { [weak self] in
            do {
                let chunk = try await reader.read(url, frame: frame, time: offset, decodeHDCD: decodeHDCD)
                guard !Task.isCancelled, let self else { return }
                self.readTask = nil
                try self.enqueue(chunk)
                self.fill()
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.readTask = nil
                self.onError?(error)
            }
        }
    }

    private func enqueue(_ chunk: AudioChunk) throws {
        let format = chunk.buffer.format
        let graph = self.graph ?? Graph(format: format)
        self.graph = graph
        guard graph.format == format else { throw DiscError.emptyTrack }
        graph.node.volume = volume
        if readFrame == nil || timeline.last?.hdcd != chunk.hdcd {
            timeline.append(Boundary(index: readIndex, sample: tail,
                                     offset: Double(chunk.firstFrame) / format.sampleRate,
                                     duration: Double(chunk.totalFrames) / format.sampleRate, hdcd: chunk.hdcd))
        }
        graph.node.scheduleBuffer(chunk.buffer)
        tail += AVAudioFramePosition(chunk.buffer.frameLength)
        let nextFrame = chunk.firstFrame + AVAudioFramePosition(chunk.buffer.frameLength)
        if nextFrame >= chunk.totalFrames {
            readIndex += 1
            readFrame = nil
            startOffset = 0
        } else {
            readFrame = nextFrame
        }
        try startIfReady()
    }

    private func startIfReady() throws {
        guard wantsPlayback, let graph, !graph.node.isPlaying, tail > lastSample else { return }
        guard readIndex == tracks.count || tail - lastSample >= AVAudioFramePosition(graph.format.sampleRate * 1.3) else { return }
        if !graph.engine.isRunning {
            graph.engine.prepare()
            try graph.engine.start()
        }
        updateTap()
        graph.node.play()
    }

    private func updateTap() {
        guard let engine = graph?.engine else { return }
        if tapInstalled && !measuresSpectrum {
            engine.mainMixerNode.removeTap(onBus: 0)
            tapInstalled = false
            meter.clear()
        }
        guard measuresSpectrum, !tapInstalled, engine.isRunning else { return }
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 2048, format: nil, block: meter.tap)
        tapInstalled = true
    }
}

private final class SpectrumMeter: @unchecked Sendable {
    private static let count = 26
    private static let window: [Float] = (0..<1024).map { index in
        Float(0.5 - 0.5 * cos(2 * Double.pi * Double(index) / 1023))
    }
    private let lock = NSLock()
    private var state = [Float](repeating: 0, count: count)

    var values: [Float] {
        lock.lock()
        defer { lock.unlock() }
        return state
    }
    var tap: AVAudioNodeTapBlock { { [self] buffer, _ in analyze(buffer) } }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        state = Array(repeating: 0, count: Self.count)
    }

    func analyze(_ buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData, buffer.frameLength >= 1024 else { return }
        let rate = buffer.format.sampleRate
        let first = channels[0]
        let second = channels[buffer.format.channelCount > 1 ? 1 : 0]
        let stride = buffer.stride
        var magnitudes = [Float](repeating: 0, count: Self.count)
        for band in magnitudes.indices {
            let frequency = 50 * pow(1.26, Double(band))
            let coefficient = Float(2 * cos(2 * .pi * frequency / rate))
            var previous: Float = 0
            var older: Float = 0
            for frame in Self.window.indices {
                let sample = (first[frame * stride] + second[frame * stride]) * 0.5
                let current = sample * Self.window[frame] + coefficient * previous - older
                older = previous
                previous = current
            }
            let energy = previous * previous + older * older - coefficient * previous * older
            magnitudes[band] = min(1, log1p(0.3 * sqrt(max(0, energy))) / 3)
        }
        lock.lock()
        defer { lock.unlock() }
        for band in state.indices {
            state[band] = max(magnitudes[band], state[band] * 0.78)
        }
    }
}
