import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
@testable import PinSnap
import Testing

@MainActor
struct AuditSystemBoundaryTests {
    private func makeTestImage(width: Int = 80, height: Int = 80) throws -> CGImage {
        var pixels = [UInt8](repeating: 180, count: width * height * 4)
        for index in stride(from: 3, to: pixels.count, by: 4) { pixels[index] = 255 }
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )
        )
        return try #require(context.makeImage())
    }

    @Test("H2 & M10: 更新清单拦截路径穿越、自定义端口、超大体积与畸形系统版本")
    func updateManifestSecurityValidation() throws {
        let slug = "solarisbytes/PinSnap"
        let sha = String(repeating: "ab", count: 32)
        let badURLs = [
            "https://github.com/solarisbytes/PinSnap/releases/../../../attacker/evil/releases/download/v0.2.0/a.zip",
            "https://github.com/solarisbytes/PinSnap/releases/%2e%2e/%2e%2e/attacker/evil/releases/download/v0.2.0/a.zip",
            "https://github.com/solarisbytes/PinSnap/releases/%2E%2E/evil.zip",
            "https://github.com:8443/solarisbytes/PinSnap/releases/download/v0.2.0/a.zip",
            "https://github.com/solarisbytes/PinSnap/releases/",
            "https://github.com/solarisbytes/PinSnap/releases/download\\..\\evil.zip"
        ]
        for badURL in badURLs {
            let payload: [String: Any] = [
                "version": "0.2.0",
                "tag": "v0.2.0",
                "downloadURL": badURL,
                "releaseNotesURL": "https://github.com/solarisbytes/PinSnap/releases/tag/v0.2.0",
                "notes": "ok",
                "sha256": sha
            ]
            let data = try JSONSerialization.data(withJSONObject: payload)
            #expect(throws: UpdateValidationError.untrustedDownloadURL) {
                try UpdateManifestValidator.decodeAndValidate(data: data, repositorySlug: slug)
            }
        }

        let hugeData = Data(repeating: 0x20, count: UpdateManifestValidator.maxManifestByteCount + 1)
        #expect(throws: UpdateValidationError.manifestTooLarge) {
            try UpdateManifestValidator.decodeAndValidate(data: hugeData, repositorySlug: slug)
        }

        let osVersion = OperatingSystemVersion(majorVersion: 14, minorVersion: 5, patchVersion: 0)
        #expect(!ValidatedReleaseUpdate.isSystemVersion(osVersion, atLeastMinimum: "15.0-beta"))
        #expect(!ValidatedReleaseUpdate.isSystemVersion(osVersion, atLeastMinimum: "14.0.0.1"))
        #expect(!ValidatedReleaseUpdate.isSystemVersion(osVersion, atLeastMinimum: "abc"))
    }

    @Test("M10 & L2: UpdateService 拒绝非 HTTP 响应且已最新时不误报需升级系统")
    func updateServiceNonHTTPAndUpToDatePrecedence() async throws {
        let suite = "PinSnapTests.AuditUpdate.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let service = UpdateService(
            defaults: defaults,
            currentVersionProvider: { "0.2.0" },
            automaticChecksAllowed: false
        )
        let validPayload: [String: Any] = [
            "version": "0.2.0",
            "tag": "v0.2.0",
            "downloadURL": "https://github.com/solarisbytes/PinSnap/releases/download/v0.2.0/PinSnap-0.2.0.zip",
            "releaseNotesURL": "https://github.com/solarisbytes/PinSnap/releases/tag/v0.2.0",
            "notes": "ok",
            "sha256": String(repeating: "ab", count: 32),
            "minimumSystemVersion": "99.0"
        ]
        let validData = try JSONSerialization.data(withJSONObject: validPayload)
        let endpoint = try #require(URL(string: UpdateService.defaultManifestURLString))
        let nonHTTP = URLResponse(url: endpoint, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
        service.dataLoader = { _ in (validData, nonHTTP) }

        var results: [UpdateCheckResult] = []
        service.onManualResult = { results.append($0) }
        await service.checkForUpdatesManually()
        if case .failed = results.last {} else {
            Issue.record("非 HTTPURLResponse 应返回失败")
        }

        let okHTTP = try #require(HTTPURLResponse(url: endpoint, statusCode: 200, httpVersion: nil, headerFields: nil))
        service.dataLoader = { _ in (validData, okHTTP) }
        await service.checkForUpdatesManually()
        if case .upToDate = results.last {} else {
            Issue.record("当前版本已等于最新版本时应返回 upToDate")
        }
        service.stop()
    }

    @Test("H4: 深色模式下 TextCardPinView 保持高对比度深色正文")
    func textCardPinRemainsReadableInDarkMode() throws {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 80))
        host.appearance = NSAppearance(named: .darkAqua)
        let card = TextCardPinView(text: "MMMMMM DARK MODE")
        card.frame = host.bounds
        host.addSubview(card)
        host.layoutSubtreeIfNeeded()

        let rep = try #require(card.bitmapImageRepForCachingDisplay(in: card.bounds))
        card.cacheDisplay(in: card.bounds, to: rep)
        let cgImage = try #require(rep.cgImage)

        var bytes = [UInt8](repeating: 0, count: cgImage.width * cgImage.height * 4)
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let ctx = try #require(
            CGContext(
                data: &bytes,
                width: cgImage.width,
                height: cgImage.height,
                bitsPerComponent: 8,
                bytesPerRow: cgImage.width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )
        )
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))

        var darkPixelCount = 0
        for index in stride(from: 0, to: bytes.count, by: 4) {
            if bytes[index] < 100, bytes[index + 1] < 100, bytes[index + 2] < 100 {
                darkPixelCount += 1
            }
        }
        #expect(darkPixelCount > 50)
    }

    @Test("H5: 自定义取色面板层级高于 .screenSaver 遮罩，释放后恢复原层级")
    func colorPanelLevelRaisedAboveOverlayAndRestored() throws {
        let image = try makeTestImage(width: 200, height: 200)
        let view = SelectionView(image: image, screenSize: CGSize(width: 200, height: 200))
        let originalLevel = NSColorPanel.shared.level
        let originalBehavior = NSColorPanel.shared.collectionBehavior

        view.toolbarView.customColorClicked()
        #expect(NSColorPanel.shared.level.rawValue > NSWindow.Level.screenSaver.rawValue)
        #expect(NSColorPanel.shared.collectionBehavior.contains(.fullScreenAuxiliary))

        view.detachColorPanelIfOwned()
        #expect(NSColorPanel.shared.level == originalLevel)
        #expect(NSColorPanel.shared.collectionBehavior == originalBehavior)
    }

    @Test("M7: 内联确认栏打开期间屏蔽 C 取色键与放大镜")
    func inlineBarBlocksSessionKeysAndMagnifier() throws {
        let image = try makeTestImage(width: 300, height: 300)
        let view = SelectionView(image: image, screenSize: CGSize(width: 300, height: 300))
        view.selectionRect = CGRect(x: 40, y: 40, width: 120, height: 120)
        var pickedColor = false
        view.onPickColor = { _ in pickedColor = true }

        view.showInlineConfirmation(
            message: "确认继续",
            confirmTitle: "继续",
            cancelTitle: "取消",
            onConfirm: {},
            onCancel: {}
        )
        #expect(view.isInlineBarActive)
        #expect(view.magnifierView.isHidden)

        if let cEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "c",
            charactersIgnoringModifiers: "c",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_C)
        ) {
            view.keyDown(with: cEvent)
        }
        #expect(!pickedColor)
        view.cleanup()
    }

    @Test("L2: PasteboardService 可直接贴出本应用复制为文件模式生成的临时 PNG")
    func pasteboardReadsOwnTemporaryPNGFileURL() async throws {
        let pasteboard = NSPasteboard(name: .init("PinSnapTests.OwnFilePin.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapOwnFilePin-\(UUID().uuidString)", isDirectory: true)
        let store = TempScreenshotFileStore(directoryURL: tempDir, maxRetainedFiles: 3)
        defer { store.cleanupAll() }

        let service = PasteboardService(pasteboard: pasteboard, tempFileStore: store)
        let image = try makeTestImage(width: 32, height: 24)
        let url = try #require(await service.writeTemporaryPNGAsync(image))
        #expect(service.writeImageFileURLIfUnchanged(url, expectedChangeCount: service.changeCount) == .written)

        let payload = await service.readPinPayload()
        if case let .image(decoded) = payload {
            #expect(decoded.width == 32 && decoded.height == 24)
        } else {
            Issue.record("应能从本应用临时 PNG 文件 URL 解码出图像载荷")
        }
    }

    @Test("M8 & H6: 文件复制失败必须回调错误，保存中拦截 OCR/条码结束")
    func fileCopyFailureAndSaveInProgressBlock() async throws {
        let pasteboard = NSPasteboard(name: .init("PinSnapTests.FileCopyFail.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let pinManager = PinManager()
        pinManager.ordersWindowsFront = false
        let manager = CaptureManager(
            permissionService: AuditBoundaryMockPermission(isGranted: true),
            screenCaptureService: AuditBoundaryMockCapture(),
            pasteboardService: PasteboardService(pasteboard: pasteboard),
            pinManager: pinManager
        )
        manager.temporaryPNGWriter = { _ in nil }
        var errors: [String] = []
        manager.onCaptureError = { errors.append($0) }

        let image = try makeTestImage(width: 24, height: 24)
        manager.copyImageAsFileAsync(image, successMessage: "ok")
        for task in manager.fileCopyTasks.values {
            await task.value
        }
        #expect(errors.count == 1)

        let session = CaptureSession(screenFrame: CGRect(x: 0, y: 0, width: 100, height: 100), image: image)
        session.selectionView.selectionRect = CGRect(x: 10, y: 10, width: 40, height: 40)
        session.isSaveInProgress = true
        #expect(!session.finish(reason: .ocrCopy))
        #expect(!session.finish(reason: .barcodeCopy))
        #expect(session.finish(reason: .cancel))
    }

    @Test("M2: 滚动长截图 noOverlap 暂停后取消保存 PNG 不得静默 rebaseBaseline")
    func cancelledSaveAfterNoOverlapDoesNotAutoRebase() async throws {
        let base = try makeTestImage(width: 80, height: 80)
        let pasteboard = NSPasteboard(name: .init("PinSnapTests.ScrollNoRebase.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let pinManager = PinManager()
        pinManager.ordersWindowsFront = false
        let capture = AuditBoundaryMockCapture()
        let coordinator = ScrollCaptureCoordinator(
            screenCaptureService: capture,
            pasteboardService: PasteboardService(pasteboard: pasteboard),
            pinManager: pinManager,
            pollInterval: .milliseconds(50)
        )
        coordinator.showsCaptureUI = false
        coordinator.savePNGHandler = { _ in .cancelled }

        let request = ScrollCaptureRequest(
            displayID: CGMainDisplayID(),
            screenFrame: CGRect(x: 0, y: 0, width: 80, height: 80),
            visibleFrame: CGRect(x: 0, y: 0, width: 80, height: 80),
            screenScale: 1,
            localSelectionRect: CGRect(x: 0, y: 0, width: 80, height: 80),
            globalSelectionRect: CGRect(x: 0, y: 0, width: 80, height: 80),
            initialCroppedImage: base,
            exportStyle: .none
        )
        coordinator.start(request: request, copyAsFileEnabled: false)
        coordinator.stopSamplingTask()
        coordinator.isPaused = true
        coordinator.needsBaselineReset = true

        coordinator.performExport(.savePNG)
        await coordinator.exportTask?.value

        #expect(coordinator.isActive)
        #expect(coordinator.isPaused)
        #expect(coordinator.needsBaselineReset)
        #expect(await capture.regionCallCount == 0)
        coordinator.cancel()
    }
}

extension AuditSystemBoundaryTests {
    @Test("M13 & L3: install-latest.sh 拒绝空目录参数，update-homebrew-cask.sh 拒绝缺失 downloadURL")
    func scriptEmptyArgumentAndManifestFailClosed() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let installProc = Process()
        installProc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        installProc.arguments = ["bash", root.appendingPathComponent("Scripts/install-latest.sh").path, ""]
        installProc.standardOutput = Pipe()
        installProc.standardError = Pipe()
        try installProc.run()
        installProc.waitUntilExit()
        #expect(installProc.terminationStatus != 0)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PinSnapCaskTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manifestURL = tempDir.appendingPathComponent("update.json")
        let caskURL = tempDir.appendingPathComponent("pinsnap.rb")
        let manifest: [String: Any] = [
            "version": "0.2.0",
            "sha256": String(repeating: "a", count: 64),
            "minimumSystemVersion": "14.0"
        ]
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)

        let caskProc = Process()
        caskProc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        caskProc.arguments = [
            "bash",
            root.appendingPathComponent("Scripts/update-homebrew-cask.sh").path,
            manifestURL.path,
            caskURL.path
        ]
        caskProc.standardOutput = Pipe()
        caskProc.standardError = Pipe()
        try caskProc.run()
        caskProc.waitUntilExit()
        #expect(caskProc.terminationStatus != 0)
    }
}

@MainActor
private final class AuditBoundaryMockPermission: ScreenCapturePermissionProviding {
    let isGranted: Bool
    init(isGranted: Bool) { self.isGranted = isGranted }
    func requestAccess() -> Bool { isGranted }
    func openSystemSettings() -> Bool { true }
}

private actor AuditBoundaryMockCapture: ScreenCapturing {
    private(set) var regionCallCount = 0

    func captureFullScreen(
        displayID _: CGDirectDisplayID,
        pixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        throw ScreenCaptureError.displayNotFound
    }

    func captureRegion(
        displayID _: CGDirectDisplayID,
        localSelectionRect _: CGRect,
        screenSize _: CGSize,
        screenPixelSize _: CGSize,
        excludingWindowNumbers _: [Int]
    ) async throws -> CGImage {
        regionCallCount += 1
        throw ScreenCaptureError.displayNotFound
    }
}
