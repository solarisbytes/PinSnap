import Foundation

enum MCPCaptureFormat: String, Equatable, Sendable {
    case png
    case jpeg

    var mimeType: String {
        switch self {
        case .png: "image/png"
        case .jpeg: "image/jpeg"
        }
    }

    var exportFormat: ImageExportFormat {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        }
    }
}

struct MCPRegionInput: Equatable, Sendable {
    let originX: Double
    let originY: Double
    let width: Double
    let height: Double

    var cgRect: CGRect { CGRect(x: originX, y: originY, width: width, height: height) }

    func dictionary() -> [String: Any] {
        ["x": originX, "y": originY, "width": width, "height": height]
    }
}

struct MCPCaptureScreenInput: Equatable, Sendable {
    let displayID: UInt32
    let rect: MCPRegionInput?
    let format: MCPCaptureFormat
    let maxLongEdge: Int
    let jpegQuality: Double
}

struct MCPOCRScreenInput: Equatable, Sendable {
    let displayID: UInt32
    let rect: MCPRegionInput?
}

enum MCPToolInput: Equatable, Sendable {
    case listDisplays
    case captureScreen(MCPCaptureScreenInput)
    case ocrScreen(MCPOCRScreenInput)
}

enum MCPToolInputError: Error, Equatable, Sendable {
    case invalidArguments
}

/// Pure strict allowlist validator mirroring JSON Schema rules before any slot or capture work.
enum MCPToolInputValidator {
    static let defaultMaxLongEdge = 2048
    static let defaultJPEGQuality = 0.85
    static let maxAbsCoordinate = 32768.0

    static func validate(toolName: String, arguments: [String: Any]) throws -> MCPToolInput {
        switch toolName {
        case "list_displays":
            guard arguments.isEmpty else { throw MCPToolInputError.invalidArguments }
            return .listDisplays
        case "capture_screen":
            return try validateCapture(arguments)
        case "ocr_screen":
            return try validateOCR(arguments)
        default:
            throw MCPToolInputError.invalidArguments
        }
    }

    static func localAppKitRect(for rect: MCPRegionInput, screenPointHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.originX,
            y: screenPointHeight - CGFloat(rect.originY + rect.height),
            width: CGFloat(rect.width),
            height: CGFloat(rect.height)
        )
    }

    private static func validateCapture(_ args: [String: Any]) throws -> MCPToolInput {
        let allowed: Set = ["displayID", "rect", "format", "maxLongEdge", "jpegQuality"]
        guard Set(args.keys).isSubset(of: allowed), let displayID = displayIDValue(args["displayID"]) else {
            throw MCPToolInputError.invalidArguments
        }
        let rect = try rectValue(args)
        var format: MCPCaptureFormat = .png
        if let rawFormat = args["format"] {
            guard let string = rawFormat as? String, let parsed = MCPCaptureFormat(rawValue: string) else {
                throw MCPToolInputError.invalidArguments
            }
            format = parsed
        }
        var maxLongEdge = defaultMaxLongEdge
        if let rawMaxLongEdge = args["maxLongEdge"] {
            guard let number = JSONRPCRequestID.isNonBoolNumber(rawMaxLongEdge),
                  JSONRPCRequestID.isStrictInteger(number),
                  (256 ... 4096).contains(number.int64Value)
            else { throw MCPToolInputError.invalidArguments }
            maxLongEdge = Int(number.int64Value)
        }
        var jpegQuality = defaultJPEGQuality
        if let rawJPEGQuality = args["jpegQuality"] {
            guard format == .jpeg,
                  let number = JSONRPCRequestID.isNonBoolNumber(rawJPEGQuality),
                  number.doubleValue.isFinite,
                  (0.3 ... 1.0).contains(number.doubleValue)
            else { throw MCPToolInputError.invalidArguments }
            jpegQuality = number.doubleValue
        }
        return .captureScreen(MCPCaptureScreenInput(
            displayID: displayID,
            rect: rect,
            format: format,
            maxLongEdge: maxLongEdge,
            jpegQuality: jpegQuality
        ))
    }

    private static func validateOCR(_ args: [String: Any]) throws -> MCPToolInput {
        let allowed: Set = ["displayID", "rect"]
        guard Set(args.keys).isSubset(of: allowed),
              let displayID = displayIDValue(args["displayID"])
        else { throw MCPToolInputError.invalidArguments }
        let rect = try rectValue(args)
        return .ocrScreen(MCPOCRScreenInput(displayID: displayID, rect: rect))
    }

    private static func displayIDValue(_ raw: Any?) -> UInt32? {
        guard let number = JSONRPCRequestID.isNonBoolNumber(raw),
              JSONRPCRequestID.isStrictInteger(number)
        else { return nil }
        let value = number.int64Value
        guard (1 ... Int64(UInt32.max)).contains(value) else { return nil }
        return UInt32(value)
    }

    private static func rectValue(_ args: [String: Any]) throws -> MCPRegionInput? {
        guard let rawRect = args["rect"] else { return nil }
        guard let dict = rawRect as? [String: Any],
              Set(dict.keys) == Set(["x", "y", "width", "height"]),
              let originX = coordinate(dict["x"]), let originY = coordinate(dict["y"]),
              let width = coordinate(dict["width"]), let height = coordinate(dict["height"]),
              originX >= 0, originY >= 0, width >= 1, height >= 1
        else { throw MCPToolInputError.invalidArguments }
        return MCPRegionInput(originX: originX, originY: originY, width: width, height: height)
    }

    private static func coordinate(_ raw: Any?) -> Double? {
        guard let number = JSONRPCRequestID.isNonBoolNumber(raw) else { return nil }
        let value = number.doubleValue
        guard value.isFinite, abs(value) <= maxAbsCoordinate else { return nil }
        return value
    }
}
