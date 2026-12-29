import AppKit
import CoreGraphics
import Foundation
import ImageIO
import os
@testable import PinSnap
import UniformTypeIdentifiers

let testMCPToken = "TEST_ONLY_PINNAP_MCP_TOKEN_0123456789abcdef" // fake test value only

func makeTestImage(width: Int, height: Int, colors: [CGColor]? = nil) -> CGImage {
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { preconditionFailure("Failed to create test context") }
    if let colors, colors.count >= 4 {
        let hw = CGFloat(width) / 2
        let hh = CGFloat(height) / 2
        context.setFillColor(colors[0])
        context.fill(CGRect(x: 0, y: hh, width: hw, height: hh))
        context.setFillColor(colors[1])
        context.fill(CGRect(x: hw, y: hh, width: hw, height: hh))
        context.setFillColor(colors[2])
        context.fill(CGRect(x: 0, y: 0, width: hw, height: hh))
        context.setFillColor(colors[3])
        context.fill(CGRect(x: hw, y: 0, width: hw, height: hh))
    } else {
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }
    guard let image = context.makeImage() else { preconditionFailure("Failed to make test image") }
    return image
}

func decodePNG(_ data: Data) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

final class FakeTokenStore: MCPTokenStoring {
    private struct State {
        var token: String?
        var loadCallCount = 0
        var saveCallCount = 0
        var deleteCallCount = 0
        var loadErrorStatus: OSStatus?
        var saveErrorStatus: OSStatus?
    }

    private let storage = OSAllocatedUnfairLock(initialState: State())

    init(initialToken: String? = nil) {
        storage.withLock { $0.token = initialToken }
    }

    var loadCallCount: Int { storage.withLock { $0.loadCallCount } }
    var saveCallCount: Int { storage.withLock { $0.saveCallCount } }
    var savedToken: String? { storage.withLock { $0.token } }

    func setLoadError(_ status: OSStatus?) { storage.withLock { $0.loadErrorStatus = status } }
    func setSaveError(_ status: OSStatus?) { storage.withLock { $0.saveErrorStatus = status } }

    func load() throws -> String? {
        let state = storage.withLock { current -> State in
            current.loadCallCount += 1
            return current
        }
        if let status = state.loadErrorStatus { throw MCPTokenStoreError.keychain(status) }
        return state.token
    }

    func save(token: String) throws {
        let status = storage.withLock { current -> OSStatus? in
            current.saveCallCount += 1
            return current.saveErrorStatus
        }
        if let status { throw MCPTokenStoreError.keychain(status) }
        storage.withLock { $0.token = token }
    }

    func delete() throws {
        storage.withLock { $0.deleteCallCount += 1; $0.token = nil }
    }
}

struct CaptureInvocation: Sendable {
    let displayID: CGDirectDisplayID
    let isRegion: Bool
    let localRect: CGRect
    let screenSize: CGSize
    let pixelSize: CGSize
    let exclusions: [Int]
}

final class FakeScreenCapturer: ScreenCapturing {
    typealias Handler = @Sendable (CaptureInvocation) async throws -> CGImage

    private struct State {
        var calls: [CaptureInvocation] = []
        var handler: Handler?
        var defaultImage: CGImage?
    }

    private let storage = OSAllocatedUnfairLock(initialState: State())

    init(defaultImage: CGImage? = nil) {
        storage.withLock { $0.defaultImage = defaultImage }
    }

    var callCount: Int { storage.withLock { $0.calls.count } }
    var calls: [CaptureInvocation] { storage.withLock { $0.calls } }

    func setHandler(_ handler: @escaping Handler) { storage.withLock { $0.handler = handler } }
    func setDefaultImage(_ image: CGImage) { storage.withLock { $0.defaultImage = image } }

    func captureFullScreen(
        displayID: CGDirectDisplayID,
        pixelSize: CGSize,
        excludingWindowNumbers: [Int]
    ) async throws -> CGImage {
        try await run(CaptureInvocation(
            displayID: displayID,
            isRegion: false,
            localRect: .zero,
            screenSize: .zero,
            pixelSize: pixelSize,
            exclusions: excludingWindowNumbers
        ))
    }

    func captureRegion(
        displayID: CGDirectDisplayID,
        localSelectionRect: CGRect,
        screenSize: CGSize,
        screenPixelSize: CGSize,
        excludingWindowNumbers: [Int]
    ) async throws -> CGImage {
        try await run(CaptureInvocation(
            displayID: displayID,
            isRegion: true,
            localRect: localSelectionRect,
            screenSize: screenSize,
            pixelSize: screenPixelSize,
            exclusions: excludingWindowNumbers
        ))
    }

    private func run(_ invocation: CaptureInvocation) async throws -> CGImage {
        let state = storage.withLock { current -> (Handler?, CGImage?) in
            current.calls.append(invocation)
            return (current.handler, current.defaultImage)
        }
        if let handler = state.0 { return try await handler(invocation) }
        if let image = state.1 { return image }
        return makeTestImage(width: 64, height: 64)
    }
}

final class FakeOCRRecognizer: OCRRecognizing {
    private struct State {
        var callCount = 0
        var sizes: [CGSize] = []
        var handler: @Sendable () async throws -> String = { "OCR text" }
    }

    private let storage = OSAllocatedUnfairLock(initialState: State())

    var callCount: Int { storage.withLock { $0.callCount } }
    var sizes: [CGSize] { storage.withLock { $0.sizes } }

    func setHandler(_ handler: @escaping @Sendable () async throws -> String) {
        storage.withLock { $0.handler = handler }
    }

    func recognizeText(in image: CGImage, priority _: TaskPriority) async throws -> String {
        let handler = storage.withLock { current -> (@Sendable () async throws -> String) in
            current.callCount += 1
            current.sizes.append(CGSize(width: image.width, height: image.height))
            return current.handler
        }
        return try await handler()
    }
}

@MainActor
final class FakeMCPPermissionProvider: ScreenCapturePermissionProviding {
    var isGranted: Bool
    private(set) var requestCallCount = 0
    private(set) var openSettingsCount = 0

    init(granted: Bool = true) { isGranted = granted }

    func requestAccess() -> Bool { requestCallCount += 1; return isGranted }
    func openSystemSettings() -> Bool { openSettingsCount += 1; return true }
}

@MainActor
final class FakeMCPSnapshotProvider: ScreenSnapshotProviding {
    var context: MCPScreenContext
    init(context: MCPScreenContext) { self.context = context }
    func currentContext() -> MCPScreenContext { context }
}

@MainActor
final class FakeMCPSessionStateProvider: ScreenSessionStateProviding {
    var isSessionActive: Bool
    init(active: Bool = true) { isSessionActive = active }
}

final class ManualTimeoutScheduler: MCPTimeoutScheduling {
    private struct Entry {
        let id: UUID
        let delay: TimeInterval
        var cancelled = false
        var fired = false
        let operation: @Sendable () -> Void
    }

    private final class Handle: MCPTaskCancellable {
        let id: UUID
        let owner: ManualTimeoutScheduler
        init(id: UUID, owner: ManualTimeoutScheduler) { self.id = id; self.owner = owner }
        func cancel() { owner.markCancelled(id) }
    }

    private let storage = OSAllocatedUnfairLock(initialState: [UUID: Entry]())

    func schedule(after seconds: TimeInterval, operation: @escaping @Sendable () -> Void) -> any MCPTaskCancellable {
        let id = UUID()
        storage.withLock { $0[id] = Entry(id: id, delay: seconds, operation: operation) }
        return Handle(id: id, owner: self)
    }

    func activeDelays() -> [TimeInterval] {
        storage.withLock { state in state.values.filter { !$0.cancelled && !$0.fired }.map(\.delay) }.sorted()
    }

    func advance(by seconds: TimeInterval) {
        let due: [Entry] = storage.withLock { state in
            var due: [Entry] = []
            for id in state.keys {
                guard var entry = state[id], !entry.cancelled, !entry.fired else { continue }
                if entry.delay <= seconds {
                    entry.fired = true
                    state[id] = entry
                    due.append(entry)
                }
            }
            return due
        }
        for entry in due { entry.operation() }
    }

    func fireMatching(delay: TimeInterval) {
        let due: [Entry] = storage.withLock { state in
            var due: [Entry] = []
            for id in state.keys {
                guard var entry = state[id], !entry.cancelled, !entry.fired else { continue }
                if abs(entry.delay - delay) < 0.001 {
                    entry.fired = true
                    state[id] = entry
                    due.append(entry)
                }
            }
            return due
        }
        for entry in due { entry.operation() }
    }

    private func markCancelled(_ id: UUID) {
        storage.withLock { state in
            state[id]?.cancelled = true
        }
    }
}

final class FakeMCPToolExecutor: MCPToolExecuting {
    typealias Handler = @Sendable (MCPToolInput, String) async -> Data

    private struct State {
        var callCount = 0
        var cancelAllCount = 0
        var handler: Handler?
    }

    private let storage = OSAllocatedUnfairLock(initialState: State())

    init(handler: Handler? = nil) { storage.withLock { $0.handler = handler } }

    var callCount: Int { storage.withLock { $0.callCount } }
    var cancelAllCount: Int { storage.withLock { $0.cancelAllCount } }
    func setHandler(_ handler: @escaping Handler) { storage.withLock { $0.handler = handler } }

    func callTool(input: MCPToolInput, negotiatedVersion: String) async -> Data {
        let handler = storage.withLock { current -> Handler? in
            current.callCount += 1
            return current.handler
        }
        if let handler { return await handler(input, negotiatedVersion) }
        return MCPToolResultFormatting.callToolResultData(
            content: [["type": "text", "text": "ok"]],
            isError: false
        )
    }

    func cancelAllActive() async { storage.withLock { $0.cancelAllCount += 1 } }
}
