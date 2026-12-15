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
        let occurrence: Int
        let sample: AVAudioFramePosition
        let offset: TimeInterval
        let duration: TimeInterval
        let hdcd: HDCDStatus
    }

    private var graph: Graph?
    private var reader = OpticalReader()
    private var readTask: Task<Void, Never>?
    private var tracks: [DiscTrack] = []
    private var order = PlaybackOrder()
    private var readIndex: Int?
    private var readOccurrence = 0
    private var readFrame: AVAudioFramePosition?
    private var startOffset = 0.0
    private var timeline: [Boundary] = []
    private var tail: AVAudioFramePosition = 0
    private var lastSample: AVAudioFramePosition = 0
    private var wantsPlayback = false
    private var tapInstalled = false
    private let meter = VisualizerMeter()

    var onError: ((Error) -> Void)?
    var volume: Float = 0.85 { didSet { graph?.node.volume = volume } }
    var decodesHDCD = true
    var measuresVisualizer = false { didSet { updateTap() } }
    var hasTrack: Bool { !tracks.isEmpty }
    var visualizerFrame: VisualizerFrame { meter.latest }
    var buffering: Bool { wantsPlayback && (graph?.node.isPlaying != true) }

    func load(_ tracks: [DiscTrack], index: Int, at time: TimeInterval = 0, playing: Bool, order: PlaybackOrder) {
        resetTimeline()
        self.tracks = tracks
        self.order = order
        readIndex = index
        startOffset = time
        wantsPlayback = playing
        fill()
    }

    // Keep the current buffers when the new order agrees with every scheduled transition.
    // AVAudioPlayerNode can only discard its queue as a whole.
    func changeOrder(_ replacement: PlaybackOrder) -> Bool {
        var previous: Boundary?
        for boundary in timeline where boundary.occurrence != previous?.occurrence {
            if let previous, replacement.following(previous.index, automatic: true) != boundary.index {
                return false
            }
            previous = boundary
        }
        order = replacement
        if readFrame == nil, let previous {
            let next = order.following(previous.index, automatic: true)
            if next != readIndex {
                readTask?.cancel()
                readTask = nil
                readIndex = next
            }
        }
        fill()
        return true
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

    func tick() -> (index: Int, occurrence: Int, position: TimeInterval, duration: TimeInterval, ended: Bool, hdcd: HDCDStatus)? {
        let graph = self.graph
        if let node = graph?.node, node.isPlaying,
           let render = node.lastRenderTime, let time = node.playerTime(forNodeTime: render) {
            lastSample = max(lastSample, min(tail, time.sampleTime))
        }
        let ended = !timeline.isEmpty && readIndex == nil && lastSample >= tail
        if wantsPlayback, !ended {
            // Pause before starving the render timeline, then resume once more PCM is queued.
            if let graph, readIndex != nil, tail - lastSample < AVAudioFramePosition(graph.format.sampleRate * 0.08) {
                graph.node.pause()
            }
            fill()
            do { try startIfReady() }
            catch { onError?(error) }
        }
        while timeline.count >= 2 && timeline[1].sample <= lastSample { timeline.removeFirst() }
        guard let graph, let boundary = timeline.first else { return nil }
        let position = boundary.offset + Double(lastSample - boundary.sample) / graph.format.sampleRate
        return (boundary.index, boundary.occurrence, min(boundary.duration, position), boundary.duration, ended, boundary.hdcd)
    }

    private func resetTimeline() {
        readTask?.cancel()
        readTask = nil
        graph?.node.stop()
        timeline = []
        tail = 0
        lastSample = 0
        readOccurrence = 0
        readIndex = nil
        readFrame = nil
    }

    private func fill() {
        guard readTask == nil, let index = readIndex, tracks.indices.contains(index) else { return }
        if let graph, tail - lastSample >= AVAudioFramePosition(graph.format.sampleRate * 6) { return }
        let url = tracks[index].file
        let frame = readFrame
        let offset = startOffset
        let reader = self.reader
        let decodeHDCD = decodesHDCD
        readTask = Task { [weak self] in
            do {
                let chunk = try await reader.read(url, frame: frame, time: offset, decodeHDCD: decodeHDCD)
                guard !Task.isCancelled, let self else { return }
                self.readTask = nil
                try self.enqueue(chunk, index: index)
                self.fill()
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.readTask = nil
                self.onError?(error)
            }
        }
    }

    private func enqueue(_ chunk: AudioChunk, index: Int) throws {
        let format = chunk.buffer.format
        let graph = self.graph ?? Graph(format: format)
        self.graph = graph
        guard graph.format == format else { throw DiscError.emptyTrack }
        graph.node.volume = volume
        if readFrame == nil || timeline.last?.hdcd != chunk.hdcd {
            timeline.append(Boundary(index: index, occurrence: readOccurrence, sample: tail,
                                     offset: Double(chunk.firstFrame) / format.sampleRate,
                                     duration: Double(chunk.totalFrames) / format.sampleRate, hdcd: chunk.hdcd))
        }
        graph.node.scheduleBuffer(chunk.buffer)
        tail += AVAudioFramePosition(chunk.buffer.frameLength)
        let nextFrame = chunk.firstFrame + AVAudioFramePosition(chunk.buffer.frameLength)
        if nextFrame >= chunk.totalFrames {
            readIndex = order.following(index, automatic: true)
            readOccurrence += 1
            readFrame = nil
            startOffset = 0
        } else {
            readFrame = nextFrame
        }
        try startIfReady()
    }

    private func startIfReady() throws {
        guard wantsPlayback, let graph, !graph.node.isPlaying, tail > lastSample else { return }
        guard readIndex == nil || tail - lastSample >= AVAudioFramePosition(graph.format.sampleRate * 1.3) else { return }
        if !graph.engine.isRunning {
            graph.engine.prepare()
            try graph.engine.start()
        }
        updateTap()
        graph.node.play()
    }

    private func updateTap() {
        guard let engine = graph?.engine else { return }
        if tapInstalled && !measuresVisualizer {
            engine.mainMixerNode.removeTap(onBus: 0)
            tapInstalled = false
            meter.clear()
        }
        guard measuresVisualizer, !tapInstalled, engine.isRunning else { return }
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 512, format: nil, block: meter.tap)
        tapInstalled = true
    }
}
