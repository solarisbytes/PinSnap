import AppKit
import CoreGraphics
import OSLog

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

extension Logger {
    static func pinSnap(category: String) -> Logger {
        Logger(
            subsystem: Bundle.main.bundleIdentifier ?? "io.github.solarisbytes.PinSnap",
            category: category
        )
    }
}

extension CGColorSpace {
    static let pinSnapSRGB: CGColorSpace = .init(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
}
