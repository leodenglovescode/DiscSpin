import AVFoundation
import CHDCD

struct HDCDStatus: Equatable, Sendable {
    let detected: Bool
    let decoded: Bool
    let peakExtend: Bool

    static let none = Self(detected: false, decoded: false, peakExtend: false)
}

// Owned by the optical reader. Each instance follows one continuous track position.
final class HDCDDecoder {
    private let context: OpaquePointer
    private var samples: [Int32] = []
    private var detected = false
    private var hasEffects = false
    private var peakExtend = false
    private var hasOutput = false
    private var wasDecoding = false

    init?() {
        guard let context = hdcd_new() else { return nil }
        self.context = context
    }

    deinit { hdcd_free(context) }

    func process(_ buffer: AVAudioPCMBuffer, decode: Bool, preroll: Bool = false) -> HDCDStatus {
        guard let channels = buffer.floatChannelData, buffer.format.channelCount == 2,
              !buffer.format.isInterleaved else { return .none }
        let frames = Int(buffer.frameLength)
        if samples.count != frames * 2 { samples = [Int32](repeating: 0, count: frames * 2) }
        for frame in 0..<frames {
            // Float32 exactly preserves the original signed 16-bit CD samples and their LSBs.
            samples[frame * 2] = Int32(channels[0][frame] * 32_768)
            samples[frame * 2 + 1] = Int32(channels[1][frame] * 32_768)
        }
        samples.withUnsafeMutableBufferPointer { hdcd_process(context, $0.baseAddress, Int32(frames)) }
        let result = hdcd_detected(context)
        detected = detected || result != Int32(HDCD_NONE.rawValue)
        hasEffects = hasEffects || result == Int32(HDCD_EFFECTUAL.rawValue)
        peakExtend = peakExtend || (detected && hdcd_detect_peak_extend(context) != Int32(HDCD_PE_NEVER.rawValue))
        let decoding = decode && hasEffects

        if decoding && !preroll {
            // Ramp in briefly if the first valid control packets arrived mid-track.
            let ramp = hasOutput && !wasDecoding ? min(frames, 441) : 0
            for frame in 0..<frames {
                for channel in 0..<2 {
                    let output = Float(samples[frame * 2 + channel]) / 2_147_483_648
                    if frame < ramp {
                        let blend = Float(frame + 1) / Float(ramp)
                        channels[channel][frame] += (output - channels[channel][frame]) * blend
                    } else {
                        channels[channel][frame] = output
                    }
                }
            }
        }
        if !preroll {
            hasOutput = true
            wasDecoding = decoding
        }
        return HDCDStatus(detected: detected, decoded: decoding, peakExtend: peakExtend)
    }
}
