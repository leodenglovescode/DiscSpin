import AVFoundation

struct VisualizerFrame: Sendable {
    let waveform: [Float]
    let peak: Float
    let bass: Float
    let pulse: Float

    static let silence = Self(waveform: [], peak: 0, bass: 0, pulse: 0)
}

final class VisualizerMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var frame = VisualizerFrame.silence
    private var timestamp = 0.0
    private var bassFilter: Float = 0
    private var bassAverage: Float = 0
    private var pulse: Float = 0

    var latest: VisualizerFrame {
        lock.lock()
        defer { lock.unlock() }
        return ProcessInfo.processInfo.systemUptime - timestamp < 0.15 ? frame : .silence
    }

    var tap: AVAudioNodeTapBlock { { [self] buffer, _ in analyze(buffer) } }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        frame = .silence
        timestamp = 0
        bassFilter = 0
        bassAverage = 0
        pulse = 0
    }

    func analyze(_ buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        let count = Int(buffer.frameLength)
        let stride = buffer.stride
        let left = channels[0]
        let right = channels[buffer.format.channelCount > 1 ? 1 : 0]
        let sampleRate = buffer.format.sampleRate
        let frequencyWeight = Float(1 - exp(-2 * .pi * 180 / sampleRate))
        let seconds = Double(count) / sampleRate

        lock.lock()
        defer { lock.unlock() }
        var peak: Float = 0
        var bassEnergy: Float = 0
        for index in 0..<count {
            let sample = left[index * stride]
            let other = right[index * stride]
            peak = max(peak, max(abs(sample), abs(other)))
            bassFilter += frequencyWeight * (sample - bassFilter)
            bassEnergy += bassFilter * bassFilter
        }
        let bass = sqrt(bassEnergy / Float(count))
        let attack = max(0, bass - bassAverage * 1.18)
        pulse = min(1, max(attack * 7, pulse * Float(exp(-seconds / 0.11))))
        bassAverage += (bass - bassAverage) * Float(1 - exp(-seconds / 0.24))

        let waveformCount = min(128, count)
        let window = min(count, Int(sampleRate * 0.021))
        let waveform = (0..<waveformCount).map { point in
            left[(count - window + point * window / waveformCount) * stride]
        }
        frame = VisualizerFrame(waveform: waveform, peak: min(1, peak), bass: min(1, bass * 4), pulse: pulse)
        timestamp = ProcessInfo.processInfo.systemUptime
    }
}
