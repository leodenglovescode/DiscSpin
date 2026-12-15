import AVFoundation
import Testing
@testable import DiscSpin

@Test func hdcdDetectsPeakExtendAndLeavesBypassedPCMUntouched() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
    let original: Float = 30_000 / 32_768
    let plain = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2_048))
    plain.frameLength = plain.frameCapacity
    let plainChannels = try #require(plain.floatChannelData)
    for frame in 0..<Int(plain.frameLength) {
        plainChannels[0][frame] = original
        plainChannels[1][frame] = -original
    }

    let decoder = try #require(HDCDDecoder())
    #expect(decoder.process(plain, decode: true) == .none)
    #expect(plainChannels[0][2_047] == original)
    #expect(plainChannels[1][2_047] == -original)

    // Type A sync followed by the Peak Extend bit. Undo the decoder's XOR taps.
    let packet: UInt64 = 0x7e0fa00510
    var encoded: UInt64 = 0
    for bit in (0..<40).reversed() {
        encoded |= ((packet ^ (encoded >> 5) ^ (encoded >> 23)) & (1 << bit))
    }
    let coded = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: plain.frameLength))
    coded.frameLength = coded.frameCapacity
    let channels = try #require(coded.floatChannelData)
    let input = (0..<Int(coded.frameLength)).map { frame -> Int in
        let packetFrame = frame % 512
        return packetFrame < 40 ? Int((encoded >> (39 - packetFrame)) & 1) : 0
    }
    for frame in input.indices {
        channels[0][frame] = Float(30_000 + input[frame]) / 32_768
        channels[1][frame] = Float(-30_000 + input[frame]) / 32_768
    }

    let bypass = try #require(HDCDDecoder())
    #expect(bypass.process(coded, decode: false) == HDCDStatus(detected: true, decoded: false, peakExtend: true))
    #expect(input.indices.allSatisfy { frame in
        channels[0][frame] == Float(30_000 + input[frame]) / 32_768
            && channels[1][frame] == Float(-30_000 + input[frame]) / 32_768
    })

    #expect(decoder.process(coded, decode: true) == HDCDStatus(detected: true, decoded: true, peakExtend: true))
    let decoded = channels[0][2_047]
    #expect(decoded > original / 2)
    #expect(decoded < original)
    #expect(channels[1][2_047] == -decoded)
}
