import SwiftUI

struct MediaPaneLayout<Content: View>: View {
    let showsAudioQuality: Bool
    let hasAudio: Bool
    let hdcd: HDCDStatus
    @ViewBuilder let content: (CGFloat) -> Content

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let labelHeight: CGFloat = 22
            let spacing: CGFloat = 10
            let labelSpace = showsAudioQuality ? labelHeight + spacing : 0
            let side = max(0, min(min(size.width, size.height) * 0.86, size.height - labelSpace))
            VStack(spacing: spacing) {
                content(side).frame(width: side, height: side)
                if showsAudioQuality {
                    AudioQualityLabel(hasAudio: hasAudio, hdcd: hdcd).frame(height: labelHeight)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct AudioQualityLabel: View {
    let hasAudio: Bool
    let hdcd: HDCDStatus
    @Environment(\.colorScheme) private var colorScheme

    private var losslessColor: Color {
        colorScheme == .dark ? Color(red: 0.55, green: 0.88, blue: 0.66) : Color(red: 0.12, green: 0.44, blue: 0.25)
    }

    private static let sampleRate = NumberFormatter.localizedString(
        from: NSNumber(value: Double(AudioCDFormat.sampleRate) / 1_000), number: .decimal
    )

    var body: some View {
        if hasAudio {
            HStack(spacing: 8) {
                Text("Lossless")
                    .fontWeight(.semibold)
                    .foregroundColor(losslessColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(losslessColor.opacity(0.13)))
                if hdcd.detected { hdcdBadge }
                Text("\(AudioCDFormat.bitDepth)-bit · \(Self.sampleRate) kHz · Stereo")
                    .foregroundColor(.secondary)
            }
            .font(.caption)
            .accessibilityElement(children: .combine)
        } else {
            Text("No audio source")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    private var hdcdBadge: some View {
        let color = colorScheme == .dark
            ? Color(red: 1, green: 0.80, blue: 0.43)
            : Color(red: 0.55, green: 0.32, blue: 0.05)
        let description = hdcd.decoded
            ? (hdcd.peakExtend ? "HDCD decoding active with Peak Extend" : "HDCD decoding active")
            : "HDCD detected"
        return Text("HDCD")
            .fontWeight(.semibold)
            .foregroundColor(hdcd.decoded ? color : .secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(hdcd.decoded ? color.opacity(0.17) : Color.secondary.opacity(0.12)))
            .shadow(color: hdcd.decoded ? color.opacity(0.36) : .clear, radius: 6)
            .accessibility(label: Text(description))
    }
}

@available(macOS 26.0, *)
struct MediaDisplay: View {
    @ObservedObject var player: Player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        MediaPaneLayout(showsAudioQuality: player.preferences.showsAudioQuality, hasAudio: player.track != nil,
                        hdcd: player.hdcd) { side in
            let pane = player.preferences.visiblePane
            Group {
                switch pane {
                case .disc:
                    ZStack {
                        TimelineView(.animation(paused: !player.playing || !player.preferences.rotatesDisc || reduceMotion)) { context in
                            CompactDisc(artwork: player.artwork)
                                .rotationEffect(.degrees(reduceMotion ? 0 : player.angle(at: context.date)))
                        }
                        if player.preferences.showsReadHead && player.disc != nil {
                            OpticalHead(progress: player.discProgress)
                                .animation(reduceMotion ? nil : .easeInOut(duration: 0.34), value: player.currentIndex)
                                .accessibilityHidden(true)
                                .allowsHitTesting(false)
                        }
                    }
                    .accessibilityLabel(player.playing && player.preferences.rotatesDisc && !reduceMotion
                                        ? "Spinning audio CD" : "Audio CD")
                case .artwork:
                    if let artwork = player.artwork {
                        Image(nsImage: artwork)
                            .resizable()
                            .scaledToFill()
                            .frame(width: side, height: side)
                            .clipShape(.rect(cornerRadius: 14))
                            .accessibilityLabel("Album cover")
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14).fill(.background.opacity(0.24))
                            Image(systemName: "music.note")
                                .font(.system(size: 62, weight: .ultraLight))
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityLabel("No album artwork")
                    }
                case .visualizer:
                    SpectrumView(levels: player.spectrum)
                        .accessibilityLabel("Audio spectrum")
                }
            }
            .shadow(color: .black.opacity(0.24), radius: 23, y: 12)
        }
    }
}

@available(macOS 26.0, *)
private struct CompactDisc: View {
    let artwork: NSImage?

    var body: some View {
        GeometryReader { proxy in
            let side = proxy.size.width
            ZStack {
                Circle().fill(AngularGradient(
                    colors: [
                        Color(red: 0.55, green: 0.60, blue: 0.72), Color(red: 0.85, green: 0.89, blue: 0.96),
                        Color(red: 0.62, green: 0.59, blue: 0.85), Color(red: 0.33, green: 0.40, blue: 0.62),
                        Color(red: 0.65, green: 0.82, blue: 0.89), Color(red: 0.92, green: 0.79, blue: 0.92),
                        Color(red: 0.49, green: 0.55, blue: 0.73), Color(red: 0.55, green: 0.60, blue: 0.72)
                    ],
                    center: .center,
                    angle: .degrees(-36)
                ))
                Canvas { context, size in
                    for ring in 0..<96 {
                        let fraction = 0.19 + Double(ring) * 0.00318
                        let radius = size.width * fraction
                        let rect = CGRect(x: size.width / 2 - radius, y: size.height / 2 - radius,
                                          width: 2 * radius, height: 2 * radius)
                        let color: Color = ring.isMultiple(of: 4) ? .black.opacity(0.22) : .white.opacity(0.19)
                        context.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: 0.55)
                    }
                }
                if let artwork {
                    Image(nsImage: artwork)
                        .resizable()
                        .scaledToFill()
                        .frame(width: side, height: side)
                        .clipShape(.circle)
                        .overlay { Circle().strokeBorder(.white.opacity(0.24), lineWidth: 1) }
                } else {
                    Circle().fill(.white.opacity(0.08))
                        .frame(width: side * 0.43)
                        .overlay { Circle().strokeBorder(.white.opacity(0.31), lineWidth: 1) }
                }
                Circle().fill(LinearGradient(colors: [Color(white: 0.68), Color(white: 0.41)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: side * 0.23)
                    .overlay { Circle().strokeBorder(.white.opacity(0.55), lineWidth: 1) }
                Circle().strokeBorder(.black.opacity(0.28), lineWidth: 2)
                    .frame(width: side * 0.103)
                Circle().strokeBorder(.white.opacity(0.58), lineWidth: 1.5)
            }
            .mask(DiscSurface().fill(style: FillStyle(eoFill: true)))
        }
    }
}

@available(macOS 26.0, *)
private struct OpticalHead: View {
    let progress: Double

    var body: some View {
        GeometryReader { proxy in
            let side = proxy.size.width
            let travel = sqrt(25 * 25 + progress * (58 * 58 - 25 * 25)) / 120 * side
            let steel = LinearGradient(colors: [Color(white: 0.70), Color(white: 0.26)],
                                       startPoint: .top, endPoint: .bottom)
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.018)
                    .fill(Color(white: 0.11).opacity(0.62))
                    .frame(width: side * 0.36, height: side * 0.143)
                    .offset(x: side * 0.32)
                // The objective lens faces the underside of the disc between the guide rails.
                VStack(spacing: side * 0.098) {
                    ForEach(0..<2) { _ in
                        Capsule().fill(steel).frame(width: side * 0.355, height: side * 0.011)
                    }
                }
                .offset(x: side * 0.329)
                RoundedRectangle(cornerRadius: side * 0.009)
                    .fill(Color(white: 0.12))
                    .overlay { RoundedRectangle(cornerRadius: side * 0.009).strokeBorder(Color(white: 0.50)) }
                    .frame(width: side * 0.105, height: side * 0.125)
                    .overlay {
                        Circle()
                            .fill(Color(white: 0.07))
                            .overlay {
                                Circle().fill(RadialGradient(colors: [Color(white: 0.60), Color(white: 0.12)],
                                                              center: .topLeading, startRadius: 0, endRadius: side * 0.028))
                                    .padding(side * 0.006)
                            }
                            .frame(width: side * 0.046)
                    }
                    .offset(x: travel)
            }
            .frame(width: side, height: side)
            .rotationEffect(.degrees(90))
            .opacity(0.52)
        }
    }
}

@available(macOS 26.0, *)
private struct DiscSurface: Shape {
    func path(in rect: CGRect) -> Path {
        let hole = rect.width * 0.097
        var path = Path(ellipseIn: rect)
        path.addEllipse(in: CGRect(x: rect.midX - hole / 2, y: rect.midY - hole / 2, width: hole, height: hole))
        return path
    }
}

@available(macOS 26.0, *)
private struct SpectrumView: View {
    let levels: [Float]

    var body: some View {
        Canvas { context, size in
            let count = 26
            let inset = size.width * 0.095
            let area = size.width - 2 * inset
            let step = area / Double(count)
            let baseline = size.height * 0.80
            let height = size.height * 0.59
            for line in 0...5 {
                let y = baseline - height * Double(line) / 5
                var path = Path()
                path.move(to: CGPoint(x: inset, y: y))
                path.addLine(to: CGPoint(x: size.width - inset, y: y))
                context.stroke(path, with: .color(.white.opacity(line == 0 ? 0.24 : 0.09)), lineWidth: 1)
            }
            for index in 0..<count {
                let level = levels.indices.contains(index) ? Double(levels[index]) : 0
                let lit = max(2, level * height)
                let x = inset + Double(index) * step + step * 0.13
                let rect = CGRect(x: x, y: baseline - lit, width: step * 0.74, height: lit)
                let tint = Color(hue: 0.48 + Double(index) * 0.012, saturation: 0.63, brightness: 0.99)
                let fill = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [tint.opacity(0.35), tint, .white.opacity(0.9)]),
                    startPoint: CGPoint(x: x, y: baseline),
                    endPoint: CGPoint(x: x, y: baseline - height)
                )
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: fill)
            }
        }
        .background(.black.opacity(0.36), in: .rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.12)) }
    }
}
