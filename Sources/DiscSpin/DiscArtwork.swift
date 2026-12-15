import AppKit
import SwiftUI

struct DiscArtwork: View {
    let image: NSImage
    let exposures: DiscArtworkExposures?
    let rpm: Double

    var body: some View {
        let position = exposures == nil ? 0 : DiscArtworkExposures.blendPosition(rpm: rpm)
        ZStack {
            Image(nsImage: image).resizable().scaledToFill()
                .opacity(position < 1 ? 1 : 0)
            if let exposures {
                ForEach(exposures.images.indices, id: \.self) { index in
                    let level = Double(index + 1)
                    let opacity = position >= level + 1 ? 0 : min(1, max(0, position - level + 1))
                    Image(decorative: exposures.images[index], scale: 1).resizable().scaledToFill()
                        .opacity(opacity)
                }
            }
        }
        .accessibility(hidden: true)
    }
}

struct DiscArtworkExposures: Sendable {
    private static let side = 384
    private static let angles = [60, 120, 180]
    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let images: [CGImage]

    static func blendPosition(rpm: Double) -> Double {
        // A slow disc retains its printed detail. Blend continuously from clear
        // to the longest exposure as the spindle approaches its 1× inner-track speed.
        min(Double(angles.count), max(0, (rpm - 120) / 120))
    }

    static func render(_ source: CGImage) -> Self? {
        guard let bitmap = bitmap() else { return nil }
        let size = CGFloat(side)
        let scale = max(size / CGFloat(source.width), size / CGFloat(source.height))
        let width = CGFloat(source.width) * scale
        let height = CGFloat(source.height) * scale
        bitmap.draw(source, in: CGRect(x: (size - width) / 2, y: (size - height) / 2, width: width, height: height))
        guard let base = bitmap.makeImage() else { return nil }

        let rect = CGRect(x: -size / 2, y: -size / 2, width: size, height: size)
        var images = [CGImage]()
        for degrees in angles {
            guard !Task.isCancelled, let exposure = Self.bitmap() else { return nil }
            let samples = degrees / 3 + 1
            exposure.translateBy(x: size / 2, y: size / 2)
            exposure.setBlendMode(.plusLighter)
            exposure.setAlpha(1 / CGFloat(samples))
            for index in 0..<samples {
                let angle = (CGFloat(index) / CGFloat(samples - 1) - 0.5) * CGFloat(degrees) * .pi / 180
                exposure.saveGState()
                exposure.rotate(by: angle)
                exposure.draw(base, in: rect)
                exposure.restoreGState()
            }
            guard let image = exposure.makeImage() else { return nil }
            images.append(image)
        }
        return Self(images: images)
    }

    private static func bitmap() -> CGContext? {
        CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}
