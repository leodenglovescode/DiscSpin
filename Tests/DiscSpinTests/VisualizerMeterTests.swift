import AVFoundation
import Testing
@testable import DiscSpin

@Test func visualizerReactsToBassInTheFirstShortAudioBuffer() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
    buffer.frameLength = 512
    let channels = try #require(buffer.floatChannelData)
    for frame in 0..<512 {
        let sample = Float(0.75 * sin(2 * .pi * 80 * Double(frame) / 44_100))
        channels[0][frame] = sample
        channels[1][frame] = sample
    }

    let meter = VisualizerMeter()
    meter.analyze(buffer)
    let result = meter.latest
    #expect(result.waveform.count == 128)
    #expect(result.peak > 0.7)
    #expect(result.pulse > 0.5)
    meter.clear()
    #expect(meter.latest.waveform.isEmpty)
    #expect(meter.latest.pulse == 0)
}
