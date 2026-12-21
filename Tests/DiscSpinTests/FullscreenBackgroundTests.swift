import Foundation
import ImageIO
import Testing
@testable import DiscSpin

@MainActor
@Test func windowedBackgroundDefaultsOffAndPersistsWhenEnabled() throws {
    let suite = "com.discspin.tests.background." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = FullscreenBackgroundStore(location: FileManager.default.temporaryDirectory.appendingPathComponent(suite))
    let background = FullscreenBackground(store: store, defaults: defaults)
    #expect(!background.showsInWindowedMode)
    background.showsInWindowedMode = true
    #expect(FullscreenBackground(store: store, defaults: defaults).showsInWindowedMode)
    background.showsInWindowedMode = false
    #expect(!FullscreenBackground(store: store, defaults: defaults).showsInWindowedMode)
}

@Test func importedBackgroundSurvivesSourceRemovalAndInvalidReplacement() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let source = directory.appendingPathComponent("Landscape.png")
    let context = try #require(CGContext(data: nil, width: 4_320, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 4_320, height: 24))
    let image = try #require(context.makeImage())
    let destination = try #require(CGImageDestinationCreateWithURL(source as CFURL, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))

    let store = FullscreenBackgroundStore(location: directory.appendingPathComponent("Settings/Background.jpg"))
    #expect(try store.load() == nil)
    let imported = try store.replace(with: source)
    #expect(imported.width == 4_096)

    try FileManager.default.removeItem(at: source)
    try Data("not an image".utf8).write(to: source)
    #expect(throws: (any Error).self) { try store.replace(with: source) }
    let reloaded = try store.load()
    let saved = try #require(reloaded)
    #expect(saved.width == imported.width)

    try store.remove()
    try store.remove()
    #expect(try store.load() == nil)
}
