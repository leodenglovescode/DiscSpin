import SwiftUI

struct DiscRotation {
    private var start = Date()
    private var phase = 0.0
    private var initialRPM = 0.0
    private var ramp = 0.0
    private(set) var targetRPM = 0.0

    var isMoving: Bool { initialRPM > 0 || targetRPM > 0 }

    static func simulatedRPM(progress: Double) -> Double {
        // A constant linear velocity of 1.3 m/s, across the CD's 25–58 mm program area.
        let radius = sqrt(0.025 * 0.025 + min(1, max(0, progress)) * (0.058 * 0.058 - 0.025 * 0.025))
        return (60 * 1.3) / (2 * .pi * radius)
    }

    func angle(at date: Date) -> Double {
        let elapsed = max(0, date.timeIntervalSince(start))
        guard ramp > 0 else { return phase + 6 * targetRPM * elapsed }
        let t = min(1, elapsed / ramp)
        // Integrate the smoothstep speed ramp to preserve the angle across transitions.
        let integratedRPM = ramp * (initialRPM * t + (targetRPM - initialRPM) * t * t * t * (1 - t / 2))
        return phase + 6 * (integratedRPM + targetRPM * max(0, elapsed - ramp))
    }

    func rpm(at date: Date) -> Double {
        let t = ramp > 0 ? min(1, max(0, date.timeIntervalSince(start) / ramp)) : 1
        return initialRPM + (targetRPM - initialRPM) * t * t * (3 - 2 * t)
    }

    mutating func retarget(_ rpm: Double, over duration: TimeInterval, at date: Date) {
        let speed = self.rpm(at: date)
        phase = angle(at: date).truncatingRemainder(dividingBy: 360)
        start = date
        initialRPM = duration > 0 ? speed : rpm
        targetRPM = rpm
        ramp = duration
    }

    func hasFinishedCoasting(at date: Date) -> Bool {
        targetRPM == 0 && initialRPM > 0 && date.timeIntervalSince(start) >= ramp
    }
}

struct RotatingDisc<Content: View>: View {
    let rotation: DiscRotation
    @ViewBuilder let content: (Double) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var legacyFrame = Date()

    var body: some View {
        if reduceMotion {
            content(0)
        } else if !rotation.isMoving {
            content(0).rotationEffect(.degrees(rotation.angle(at: Date())))
        } else if #available(macOS 12.0, *) {
            TimelineView(.animation) { context in
                content(rotation.rpm(at: context.date)).rotationEffect(.degrees(rotation.angle(at: context.date)))
            }
        } else {
            content(rotation.rpm(at: legacyFrame)).rotationEffect(.degrees(rotation.angle(at: legacyFrame)))
                .onReceive(Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()) {
                    legacyFrame = $0
                }
        }
    }
}
