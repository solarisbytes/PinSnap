import AppKit
@testable import PinSnap
import Testing

@MainActor
enum ToolbarTestSupport {
    static func makeImage(width: Int, height: Int) throws -> CGImage {
        var pixels = [UInt8](repeating: 180, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let image = context.makeImage() else {
            throw CocoaError(.fileWriteUnknown)
        }
        return image
    }

    static func isDescendant(_ view: NSView?, of ancestor: NSView) -> Bool {
        var current = view
        while let candidate = current {
            if candidate === ancestor { return true }
            current = candidate.superview
        }
        return false
    }

    static func postClick(on view: NSView, in window: NSWindow) throws {
        try postClick(at: NSPoint(x: view.bounds.midX, y: view.bounds.midY), in: view, window: window)
    }

    static func postClick(at localPoint: NSPoint, in view: NSView, window: NSWindow) throws {
        let location = view.convert(localPoint, to: nil)
        let timestamp = ProcessInfo.processInfo.systemUptime
        let down = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: location,
            modifierFlags: [],
            timestamp: timestamp,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ))
        let up = try #require(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: location,
            modifierFlags: [],
            timestamp: timestamp + 0.02,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 0
        ))
        NSApp.postEvent(down, atStart: false)
        NSApp.postEvent(up, atStart: false)
    }
}
