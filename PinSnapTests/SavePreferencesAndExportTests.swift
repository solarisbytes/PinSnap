import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct SavePreferencesAndExportTests {
    private struct TestRGBA {
        let red: UInt8
        let green: UInt8
        let blue: UInt8
        let alpha: UInt8
    }

    private func makeRGBAImage(
        width: Int = 16,
        height: Int = 16,
        rgba: TestRGBA = TestRGBA(red: 255, green: 0, blue: 0, alpha: 128)
    ) throws -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for idx in stride(from: 0, to: pixels.count, by: 4) {
            pixels[idx] = UInt8(Int(rgba.red) * Int(rgba.alpha) / 255)
            pixels[idx + 1] = UInt8(Int(rgba.green) * Int(rgba.alpha) / 255)
            pixels[idx + 2] = UInt8(Int(rgba.blue) * Int(rgba.alpha) / 255)
            pixels[idx + 3] = rgba.alpha
        }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        return try #require(ctx.makeImage())
    }

    @Test(
        "Naming template rendering, sanitization, traversal blocking, and empty-template fallback"
    )
    func fileNameTemplateSanitizationAndFallback() {
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let utc = TimeZone(secondsFromGMT: 0) ?? .gmt
        let name = SaveFileNameTemplate.fileName(
            template: "Shot_{yyyy}-{MM}-{dd}_{HH}{mm}{ss}_{counter}",
            date: fixedDate,
            format: .png,
            counter: 3,
            timeZone: utc
        )
        #expect(name == "Shot_2023-11-14_221320_3.png")

        let dirty = SaveFileNameTemplate.fileName(
            template: "../../etc/passwd:bad\\name\n\t",
            date: fixedDate,
            format: .jpeg,
            timeZone: utc
        )
        #expect(!dirty.contains("/"))
        #expect(!dirty.contains("\\"))
        #expect(!dirty.contains(".."))
        #expect(!dirty.contains(":"))
        #expect(!dirty.contains("\n"))
        #expect(dirty.hasSuffix(".jpg"))

        let emptyFallback = SaveFileNameTemplate.fileName(
            template: "   / .. : \\  ",
            date: fixedDate,
            format: .png,
            timeZone: utc
        )
        #expect(emptyFallback == "PinSnap_2023-11-14_22.13.20.png")
    }

    @Test("resolveUniqueURL increments duplicate names without going out of bounds")
    func resolveUniqueURLHandlesCollisions() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinsnap-unique-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let utc = TimeZone(secondsFromGMT: 0) ?? .gmt
        let occupied: Set = [
            "snap_1.png",
            "snap_2.png",
            "plain.png"
        ]
        let withCounter = try #require(SaveFileNameTemplate.resolveUniqueURL(
            in: dir,
            template: "snap_{counter}",
            date: fixedDate,
            format: .png,
            timeZone: utc,
            fileExists: { occupied.contains($0.lastPathComponent) }
        ))
        #expect(withCounter.lastPathComponent == "snap_3.png")

        let withoutCounter = try #require(SaveFileNameTemplate.resolveUniqueURL(
            in: dir,
            template: "plain",
            date: fixedDate,
            format: .png,
            timeZone: utc,
            fileExists: { occupied.contains($0.lastPathComponent) }
        ))
        #expect(withoutCounter.lastPathComponent == "plain-2.png")
    }

    @Test("Multi-format encoding supports PNG/JPEG and JPEG composites transparent pixels over white")
    func multiFormatEncodingAndJPEGFlatten() throws {
        let transparent = try makeRGBAImage(width: 8, height: 8, rgba: TestRGBA(red: 0, green: 0, blue: 0, alpha: 0))
        let pngData = try ImageExportEncoder.encode(transparent, format: .png, quality: 1.0)
        #expect(pngData.starts(with: [0x89, 0x50, 0x4E, 0x47]))

        let jpgData = try ImageExportEncoder.encode(transparent, format: .jpeg, quality: 0.95)
        #expect(jpgData.starts(with: [0xFF, 0xD8, 0xFF]))
        let decoded = try PasteboardService.decodeImage(pngData: jpgData, tiffData: nil)
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        ctx.draw(decoded, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        #expect(pixel[0] > 240 && pixel[1] > 240 && pixel[2] > 240)

        if ImageExportFormat.isSupported(.heic) {
            let heicData = try ImageExportEncoder.encode(transparent, format: .heic, quality: 0.8)
            #expect(!heicData.isEmpty)
        }
    }

    @Test("SavePreferencesStore handles stale refresh, symlink rejection, and quick/auto save")
    func bookmarkLifecycleAndQuickAutoSave() async throws {
        let suiteName = "PinSnapTests.SavePrefs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinsnap-authdir-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let symlink = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinsnap-symlink-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: dir)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: symlink)
            try? FileManager.default.removeItem(at: dir)
        }

        var stopCount = 0
        var creatorCalls = 0
        let store = SavePreferencesStore(
            defaults: defaults,
            bookmarkCreator: { url in creatorCalls += 1; return Data("bm:\(url.path)".utf8) },
            bookmarkResolver: { _ in (dir, true) },
            accessStarter: { _ in true },
            accessStopper: { _ in stopCount += 1 }
        )
        #expect(throws: SaveDirectoryError.self) { try store.saveDefaultDirectoryBookmark(for: symlink) }

        try store.saveDefaultDirectoryBookmark(for: dir)
        let service = ImageSaveService(defaults: defaults, savePreferencesStore: store)
        let image = try makeRGBAImage(width: 8, height: 8)
        #expect(await service.autoSaveIfEnabledAsync(image) == nil)

        var prefs = store.load()
        prefs.autoSaveEnabled = true
        prefs.defaultFormat = .jpeg
        prefs.fileNameTemplate = "auto_{counter}"
        store.save(prefs)
        #expect(await service.autoSaveIfEnabledAsync(image, skip: true) == nil)

        guard case let .saved(savedURL) = await service.autoSaveIfEnabledAsync(image) else {
            Issue.record("Expected auto-save to succeed"); return
        }
        #expect(savedURL.pathExtension == "jpg")
        #expect(FileManager.default.fileExists(atPath: savedURL.path))
        #expect(creatorCalls >= 2)
        #expect(stopCount == 1)
    }

    @Test("Stale bookmarks are cleared and return needsDirectorySelection")
    func brokenBookmarkClearsAndRequestsReselection() async throws {
        let suiteName = "PinSnapTests.BrokenBM.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinsnap-broken-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: dir)
        }

        let brokenStore = SavePreferencesStore(
            defaults: defaults,
            bookmarkCreator: { _ in Data("x".utf8) },
            bookmarkResolver: { _ in throw CocoaError(.fileNoSuchFile) },
            accessStarter: { _ in false },
            accessStopper: { _ in }
        )
        try brokenStore.saveDefaultDirectoryBookmark(for: dir)
        let brokenService = ImageSaveService(defaults: defaults, savePreferencesStore: brokenStore)
        let image = try makeRGBAImage(width: 8, height: 8)
        guard case .needsDirectorySelection = await brokenService.quickSaveAsync(image) else {
            Issue.record("Expected stale bookmark to return needsDirectorySelection"); return
        }
        #expect(!brokenStore.hasDefaultDirectoryBookmark)
    }

    @Test(
        "Failed stale bookmark refresh still uses current valid authorization and keeps original bookmark"
    )
    func staleBookmarkRefreshFailureKeepsWorkingAuthorization() async throws {
        let suiteName = "PinSnapTests.StaleRefresh.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinsnap-stale-ok-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: dir)
        }

        var createCalls = 0
        let store = SavePreferencesStore(
            defaults: defaults,
            bookmarkCreator: { _ in
                createCalls += 1
                if createCalls > 1 { throw CocoaError(.fileWriteNoPermission) }
                return Data("original-bookmark".utf8)
            },
            bookmarkResolver: { _ in (dir, true) },
            accessStarter: { _ in true },
            accessStopper: { _ in }
        )
        try store.saveDefaultDirectoryBookmark(for: dir)
        var prefs = store.load()
        prefs.autoSaveEnabled = true
        store.save(prefs)

        let service = ImageSaveService(defaults: defaults, savePreferencesStore: store)
        let image = try makeRGBAImage(width: 8, height: 8)
        guard case .saved = await service.autoSaveIfEnabledAsync(image) else {
            Issue.record("Stale refresh failure should not block saving with currently validated authorization")
            return
        }
        #expect(store.hasDefaultDirectoryBookmark)
    }

    @Test("Legacy save panel directory bookmarks are not treated as default save directory authorization")
    func legacyPanelBookmarkIsNotDefaultDirectoryAuthorization() throws {
        let suiteName = "PinSnapTests.LegacyBookmark.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(Data("legacy-panel-bookmark".utf8), forKey: "save.lastDirectoryBookmark")

        let store = SavePreferencesStore(defaults: defaults)
        #expect(!store.hasDefaultDirectoryBookmark)
        guard case .notConfigured = store.resolveAuthorizedDirectory() else {
            Issue.record("Legacy panel bookmarks should not be migrated as default directory authorization")
            return
        }
    }

    @Test(
        "Save panel result paths are not silently rewritten and a beforeCommit failure does not corrupt existing files"
    )
    func panelURLAndFailedCommitPreserveExistingData() async throws {
        let suiteName = "PinSnapTests.PanelExactURL.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pinsnap-panel-url-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: dir)
        }
        let confirmedURL = dir.appendingPathComponent("confirmed.png")
        let unrequestedSibling = dir.appendingPathComponent("confirmed.jpg")
        let service = ImageSaveService(defaults: defaults)
        service.panelRunner = { panel, completion in
            #expect(!panel.allowsOtherFileTypes)
            completion(confirmedURL)
        }
        let image = try makeRGBAImage(width: 8, height: 8)
        let result = await service.saveImageWithPanelAsync(image, preferredFormat: .jpeg)
        guard case let .saved(url) = result else {
            Issue.record("Expected save to succeed")
            return
        }
        #expect(url == confirmedURL)
        #expect(FileManager.default.fileExists(atPath: confirmedURL.path))
        #expect(!FileManager.default.fileExists(atPath: unrequestedSibling.path))

        let originalData = Data("irreplaceable-old-file".utf8)
        let protectedURL = dir.appendingPathComponent("protected.png")
        try originalData.write(to: protectedURL)
        struct CommitAbort: Error {}
        #expect(throws: CommitAbort.self) {
            try ImageExportEncoder.writeImage(image, to: protectedURL, format: .png) {
                throw CommitAbort()
            }
        }
        #expect((try? Data(contentsOf: protectedURL)) == originalData)
    }
}
