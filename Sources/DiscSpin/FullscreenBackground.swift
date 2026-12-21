import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct FullscreenBackgroundStore: Sendable {
    let location: URL

    static let application = Self(location: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("DiscSpin", isDirectory: true)
        .appendingPathComponent("FullscreenBackground.jpg"))

    func load() throws -> CGImage? {
        guard FileManager.default.fileExists(atPath: location.path) else { return nil }
        return try Self.read(location)
    }

    func replace(with url: URL) throws -> CGImage {
        let image = try Self.read(url)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else {
            throw ImageError.cannotSave
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImageError.cannotSave }
        try FileManager.default.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (data as Data).write(to: location, options: .atomic)
        return image
    }

    func remove() throws {
        do { try FileManager.default.removeItem(at: location) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { return }
    }

    private static func read(_ url: URL) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ImageError.invalidImage
        }
        return image
    }

    private enum ImageError: LocalizedError {
        case invalidImage, cannotSave

        var errorDescription: String? {
            switch self {
            case .invalidImage: "DiscSpin couldn’t read this image."
            case .cannotSave: "DiscSpin couldn’t save this image."
            }
        }
    }
}

@MainActor
final class FullscreenBackground: ObservableObject {
    @Published private(set) var image: CGImage?
    @Published private(set) var isBusy = false
    @Published private(set) var errorMessage: String?
    @Published var showsInWindowedMode: Bool {
        didSet { defaults.set(showsInWindowedMode, forKey: Self.windowedModeKey) }
    }

    private static let windowedModeKey = "showsBackgroundInWindowedMode"
    private let store: FullscreenBackgroundStore
    private let defaults: UserDefaults

    init(store: FullscreenBackgroundStore = .application, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        showsInWindowedMode = defaults.bool(forKey: Self.windowedModeKey)
        update { try $0.load() }
    }

    func chooseImage() {
        let panel = NSOpenPanel()
        panel.title = "Choose Background Image"
        panel.prompt = "Choose"
        panel.canChooseDirectories = false
        if #available(macOS 11.0, *) { panel.allowedContentTypes = [.image] }
        else { panel.allowedFileTypes = NSImage.imageTypes }
        let completed: (NSApplication.ModalResponse) -> Void = { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            self?.update { try $0.replace(with: url) }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: completed) }
        else { panel.begin(completionHandler: completed) }
    }

    func removeImage() {
        update {
            try $0.remove()
            return nil
        }
    }

    private func update(_ operation: @escaping @Sendable (FullscreenBackgroundStore) throws -> CGImage?) {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        let store = store
        let work = Task.detached(priority: .userInitiated) { try operation(store) }
        Task { [weak self] in
            guard let self else { return }
            defer { isBusy = false }
            do { image = try await work.value }
            catch { errorMessage = error.localizedDescription }
        }
    }
}

struct FullscreenBackgroundSettings: View {
    @ObservedObject var background: FullscreenBackground

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if let image = background.image {
                    Image(decorative: image, scale: 1)
                        .resizable().scaledToFill()
                        .frame(width: 56, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                Button(background.image == nil ? "Choose Image…" : "Change Image…", action: background.chooseImage)
                if background.image != nil { Button("Remove", action: background.removeImage) }
            }
            .disabled(background.isBusy)
            Toggle("Also show in windowed mode", isOn: $background.showsInWindowedMode)
                .disabled(background.image == nil)
            if let error = background.errorMessage {
                Text(error).font(.caption).foregroundColor(.secondary)
            }
        }
    }
}

struct FullscreenBackdrop<Fallback: View>: View {
    @ObservedObject var background: FullscreenBackground
    let isFullscreen: Bool
    let opacity: Double
    @ViewBuilder let fallback: () -> Fallback

    var body: some View {
        Group {
            if isFullscreen || background.showsInWindowedMode, let image = background.image {
                GeometryReader { proxy in
                    Image(decorative: image, scale: 1)
                        .resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .overlay(LinearGradient(
                            gradient: Gradient(colors: [tint.opacity(0.23 + 0.32 * opacity), tint.opacity(0.68 + 0.22 * opacity)]),
                            startPoint: .leading, endPoint: .trailing
                        ))
                }
                .edgesIgnoringSafeArea(.all)
            } else {
                fallback()
            }
        }
        .allowsHitTesting(false)
        .accessibility(hidden: true)
    }

    private var tint: Color { Color(NSColor.windowBackgroundColor) }
}

struct FullscreenWindowObserver: NSViewRepresentable {
    let changed: (Bool) -> Void

    func makeNSView(context: Context) -> ObservationView { ObservationView() }
    func updateNSView(_ view: ObservationView, context: Context) { view.changed = changed }

    final class ObservationView: NSView {
        var changed: ((Bool) -> Void)?

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            let notifications = NotificationCenter.default
            if let window {
                notifications.removeObserver(self, name: NSWindow.didEnterFullScreenNotification, object: window)
                notifications.removeObserver(self, name: NSWindow.didExitFullScreenNotification, object: window)
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            let notifications = NotificationCenter.default
            notifications.addObserver(self, selector: #selector(entered), name: NSWindow.didEnterFullScreenNotification, object: window)
            notifications.addObserver(self, selector: #selector(exited), name: NSWindow.didExitFullScreenNotification, object: window)
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                changed?(window.styleMask.contains(.fullScreen))
            }
        }

        @objc private func entered() { changed?(true) }
        @objc private func exited() { changed?(false) }
    }
}
