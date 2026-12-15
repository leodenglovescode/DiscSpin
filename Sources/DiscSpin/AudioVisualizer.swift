import AppKit
import SwiftUI

struct AudioVisualizer: NSViewRepresentable {
    let playing: Bool
    let readAudio: @MainActor () -> VisualizerFrame
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> FeedbackView {
        let view = FeedbackView()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.image)
        view.setAccessibilityLabel("Audio-reactive visualizer")
        return view
    }

    func updateNSView(_ view: FeedbackView, context: Context) {
        view.configure(animates: playing && !reduceMotion, readAudio: readAudio)
    }

    static func dismantleNSView(_ view: FeedbackView, coordinator: ()) {
        view.configure(animates: false, readAudio: { .silence })
    }
}

final class FeedbackView: NSView {
    private let renderer = WaveformFeedback()
    private var timer: Timer?
    private var animates = false
    private var readAudio: @MainActor () -> VisualizerFrame = { .silence }

    func configure(animates: Bool, readAudio: @escaping @MainActor () -> VisualizerFrame) {
        self.readAudio = readAudio
        guard self.animates != animates else { return }
        self.animates = animates
        synchronizeTimer()
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        synchronizeTimer()
    }

    private func synchronizeTimer() {
        if animates && window != nil {
            guard timer == nil else { return }
            let timer = Timer(timeInterval: 1.0 / 60, target: self,
                              selector: #selector(advance), userInfo: nil, repeats: true)
            timer.tolerance = 0.002
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    @objc private func advance() {
        guard window?.occlusionState.contains(.visible) == true else { return }
        renderer.advance(audio: readAudio(), at: ProcessInfo.processInfo.systemUptime)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext,
              bounds.width > 0, bounds.height > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.addPath(CGPath(roundedRect: bounds, cornerWidth: 18, cornerHeight: 18, transform: nil))
        context.clip()
        if renderer.image == nil { renderer.advance(audio: .silence, at: ProcessInfo.processInfo.systemUptime) }
        if let image = renderer.image { context.draw(image, in: bounds) }
    }
}

@MainActor
final class WaveformFeedback {
    private static let size = 448
    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let area = CGRect(x: 0, y: 0, width: size, height: size)
    private let targets: [CGContext] = (0..<2).compactMap { _ in
        CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    }
    private var nextTarget = 0
    private var previousTime: TimeInterval?
    private var phase = 0.0
    private var hit: CGFloat = 0
    private(set) var image: CGImage?

    func advance(audio: VisualizerFrame, at time: TimeInterval) {
        guard targets.count == 2 else { return }
        let elapsed = min(0.04, max(0.001, time - (previousTime ?? time - 1.0 / 60)))
        previousTime = time
        let bass = CGFloat(audio.bass)
        let peak = CGFloat(audio.peak)
        hit = max(CGFloat(audio.pulse), hit * exp(-elapsed / 0.10))
        phase += elapsed * (0.54 + 0.56 * bass)
        let palette = 0.65 + 0.17 * sin(phase * 0.42)
        let tint = color(palette, 0.76, 1)
        let edge = color(palette - 0.24, 0.81, 0.99)
        let area = Self.area
        let context = targets[nextTarget]
        nextTarget = 1 - nextTarget

        context.setFillColor(CGColor(red: 0.016, green: 0.017, blue: 0.058, alpha: 1))
        context.fill(area)
        if let previous = image {
            // Enlarge and turn the previous frame before adding the current waveform.
            // Opacity decays with time so the trail stays similar at different frame rates.
            context.saveGState()
            context.translateBy(x: area.midX, y: area.midY)
            let zoom = 1 + elapsed * (0.70 + 1.05 * hit)
            context.scaleBy(x: zoom, y: zoom)
            context.rotate(by: elapsed * (0.46 * cos(phase) + 0.32 * bass))
            context.setAlpha(exp(-elapsed / 0.31))
            context.draw(previous, in: area.offsetBy(dx: -area.midX, dy: -area.midY))
            context.restoreGState()
        }

        context.saveGState()
        context.translateBy(x: area.midX, y: area.midY)
        context.scaleBy(x: area.width, y: area.height)
        let nucleus = CGPoint(x: 0.067 * sin(phase), y: 0.049 * sin(phase * 0.73))
        let radius = 0.14 + 0.045 * bass + 0.046 * hit
        let halo = color(palette + 0.06, 0.89, 0.48, alpha: 0.08 + 0.18 * hit)
        if let gradient = CGGradient(colorsSpace: Self.colorSpace,
                                     colors: [halo, color(palette, 0.81, 0.12, alpha: 0)] as CFArray,
                                     locations: nil) {
            context.setBlendMode(.plusLighter)
            context.drawRadialGradient(gradient, startCenter: nucleus, startRadius: 0,
                                       endCenter: nucleus, endRadius: radius * 2.15, options: [])
        }
        let waveform = CGMutablePath()
        let points = audio.waveform
        for index in 0..<128 {
            let angle = CGFloat(index) * .pi * 2 / 128
            let sample = points.isEmpty ? 0 : CGFloat(points[index * points.count / 128])
            let r = radius + 0.012 * sin(3 * angle - phase) + 0.115 * sample
            let point = CGPoint(x: nucleus.x + r * cos(angle), y: nucleus.y + r * sin(angle) * 0.90)
            if index == 0 { waveform.move(to: point) }
            else { waveform.addLine(to: point) }
        }
        waveform.closeSubpath()
        context.setLineJoin(.round)
        stroke(waveform, in: context, tint: edge, alpha: 0.07 + 0.14 * hit, width: 0.038)
        stroke(waveform, in: context, tint: tint, alpha: 0.14 + 0.23 * hit, width: 0.016)
        stroke(waveform, in: context, tint: tint, alpha: 0.39 + 0.37 * peak, width: 0.0038)
        stroke(waveform, in: context, tint: color(palette, 0.24, 1),
               alpha: 0.20 + 0.47 * hit, width: 0.0016)
        context.restoreGState()
        image = context.makeImage()
    }

    private func color(_ hue: CGFloat, _ saturation: CGFloat, _ brightness: CGFloat, alpha: CGFloat = 1) -> CGColor {
        NSColor(hue: hue - floor(hue), saturation: saturation, brightness: brightness, alpha: alpha).cgColor
    }

    private func stroke(_ path: CGPath, in context: CGContext, tint: CGColor, alpha: CGFloat, width: CGFloat) {
        context.setStrokeColor(tint.copy(alpha: alpha) ?? tint)
        context.setLineWidth(width)
        context.addPath(path)
        context.strokePath()
    }
}
