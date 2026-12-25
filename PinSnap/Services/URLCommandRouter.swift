import Foundation

enum URLCommand: Equatable, Sendable {
    case capture
    case captureOCR
    case delayedCapture(seconds: Int?)
    case pinClipboard
    case togglePinsVisibility
    case showAllPins
    case hideAllPins
    case closeAllPins
    case reopenLastClosedPin
    case restoreAllMouseEvents
    case openWhiteboard(colorHex: String?, width: Int?, height: Int?)
    case openCodeCard

    var logName: String {
        switch self {
        case .capture: "capture"
        case .captureOCR: "capture-ocr"
        case .delayedCapture: "delay"
        case .pinClipboard: "pin"
        case .togglePinsVisibility: "pins/toggle"
        case .showAllPins: "pins/show"
        case .hideAllPins: "pins/hide"
        case .closeAllPins: "pins/close-all"
        case .reopenLastClosedPin: "pins/reopen"
        case .restoreAllMouseEvents: "pins/restore-mouse"
        case .openWhiteboard: "whiteboard"
        case .openCodeCard: "code-card"
        }
    }
}

enum URLCommandError: Error, Equatable, Sendable {
    case invalidScheme
    case urlTooLong
    case forbiddenURLComponent
    case unknownCommand
    case forbiddenParameter(String)
    case duplicateParameter(String)
    case invalidParameterValue(String)

    var errorCode: String {
        switch self {
        case .invalidScheme: "invalid_scheme"
        case .urlTooLong: "url_too_long"
        case .forbiddenURLComponent: "forbidden_component"
        case .unknownCommand: "unknown_command"
        case .forbiddenParameter: "forbidden_parameter"
        case .duplicateParameter: "duplicate_parameter"
        case .invalidParameterValue: "invalid_parameter_value"
        }
    }
}

/// R12 sandbox-safe custom URL scheme (`pinsnap://`) parser and strict allowlist validator.
/// Explicitly rejects arbitrary external write paths, unknown parameters, overly long URLs, and path traversal
/// segments.
enum URLCommandRouter {
    static let scheme = "pinsnap"
    static let maxURLLength = 512

    private static let forbiddenParameterNames: Set<String> = [
        "path", "output", "out", "file", "filename", "save", "dir", "directory", "url", "exec", "cmd", "script"
    ]

    static func parse(_ url: URL) throws -> URLCommand {
        let raw = url.absoluteString
        guard raw.count <= maxURLLength else { throw URLCommandError.urlTooLong }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw URLCommandError.unknownCommand
        }
        guard components.scheme?.lowercased() == scheme else {
            throw URLCommandError.invalidScheme
        }
        guard components.user == nil, components.password == nil,
              components.port == nil, components.fragment == nil
        else {
            throw URLCommandError.forbiddenURLComponent
        }
        let lowerRaw = raw.lowercased()
        guard !lowerRaw.contains(".."), !lowerRaw.contains("%2e%2e"),
              !lowerRaw.contains("\\"), !lowerRaw.contains("%5c")
        else {
            throw URLCommandError.forbiddenURLComponent
        }

        let route = buildRoute(host: components.host, path: components.path)
        let items = components.queryItems ?? []
        try rejectForbiddenParameters(items)
        return try dispatch(route: route, queryItems: items)
    }

    private static func buildRoute(host: String?, path: String) -> String {
        let normalizedHost = (host ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trimmedPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        if normalizedHost.isEmpty { return trimmedPath }
        if trimmedPath.isEmpty { return normalizedHost }
        return "\(normalizedHost)/\(trimmedPath)"
    }

    private static func rejectForbiddenParameters(_ items: [URLQueryItem]) throws {
        var seenKeys: Set<String> = []
        for item in items {
            let key = item.name.lowercased()
            if forbiddenParameterNames.contains(key) {
                throw URLCommandError.forbiddenParameter(key)
            }
            guard seenKeys.insert(key).inserted else {
                throw URLCommandError.duplicateParameter(key)
            }
        }
    }

    private static func dispatch(route: String, queryItems: [URLQueryItem]) throws -> URLCommand {
        if let noParam = noParameterCommand(for: route) {
            if let first = queryItems.first {
                throw URLCommandError.forbiddenParameter(first.name.lowercased())
            }
            return noParam
        }
        switch route {
        case "delay":
            return try parseDelay(queryItems)
        case "whiteboard":
            return try parseWhiteboard(queryItems)
        default:
            throw URLCommandError.unknownCommand
        }
    }

    private static let noParameterCommands: [String: URLCommand] = [
        "capture": .capture,
        "capture-ocr": .captureOCR,
        "pin": .pinClipboard,
        "pins/toggle": .togglePinsVisibility,
        "pins/show": .showAllPins,
        "pins/hide": .hideAllPins,
        "pins/close-all": .closeAllPins,
        "pins/reopen": .reopenLastClosedPin,
        "pins/restore-mouse": .restoreAllMouseEvents,
        "code-card": .openCodeCard
    ]

    private static func noParameterCommand(for route: String) -> URLCommand? {
        noParameterCommands[route]
    }

    private static func parseDelay(_ items: [URLQueryItem]) throws -> URLCommand {
        var seconds: Int?
        for item in items {
            let key = item.name.lowercased()
            guard key == "seconds" else { throw URLCommandError.forbiddenParameter(key) }
            guard let raw = item.value, let value = Int(raw), value >= 1, value <= 30 else {
                throw URLCommandError.invalidParameterValue(key)
            }
            seconds = value
        }
        return .delayedCapture(seconds: seconds)
    }

    private static func parseWhiteboard(_ items: [URLQueryItem]) throws -> URLCommand {
        var colorHex: String?
        var width: Int?
        var height: Int?
        for item in items {
            let key = item.name.lowercased()
            switch key {
            case "color":
                guard let raw = item.value?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !raw.isEmpty
                else {
                    throw URLCommandError.invalidParameterValue(key)
                }
                let normalized = raw.hasPrefix("#") ? raw : "#\(raw)"
                guard let parsed = ColorConversion.parseHex(normalized) else {
                    throw URLCommandError.invalidParameterValue(key)
                }
                colorHex = parsed.hex
            case "width":
                guard let raw = item.value, let value = Int(raw),
                      value >= WhiteboardPreferences.minWidth, value <= WhiteboardPreferences.maxWidth
                else {
                    throw URLCommandError.invalidParameterValue(key)
                }
                width = value
            case "height":
                guard let raw = item.value, let value = Int(raw),
                      value >= WhiteboardPreferences.minHeight, value <= WhiteboardPreferences.maxHeight
                else {
                    throw URLCommandError.invalidParameterValue(key)
                }
                height = value
            default:
                throw URLCommandError.forbiddenParameter(key)
            }
        }
        return .openWhiteboard(colorHex: colorHex, width: width, height: height)
    }
}
