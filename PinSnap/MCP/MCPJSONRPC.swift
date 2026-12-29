import CoreFoundation
import Foundation

enum JSONRPCRequestID: Hashable, Sendable {
    case string(String)
    case int(Int64)

    static let maxStringLength = 128

    var jsonValue: Any {
        switch self {
        case let .string(value): value
        case let .int(value): NSNumber(value: value)
        }
    }

    init?(strict value: Any?) {
        guard let value else { return nil }
        if let string = value as? String {
            guard string.count <= Self.maxStringLength else { return nil }
            self = .string(string)
            return
        }
        guard let number = value as? NSNumber, Self.isStrictInteger(number) else { return nil }
        self = .int(number.int64Value)
    }

    static func isStrictInteger(_ number: NSNumber) -> Bool {
        guard CFGetTypeID(number as CFTypeRef) != CFBooleanGetTypeID() else { return false }
        let type = String(cString: number.objCType)
        return ["q", "i", "l", "s"].contains(type)
    }

    static func isBool(_ number: NSNumber) -> Bool {
        CFGetTypeID(number as CFTypeRef) == CFBooleanGetTypeID()
    }

    static func isNonBoolNumber(_ value: Any?) -> NSNumber? {
        guard let number = value as? NSNumber, !isBool(number) else { return nil }
        return number
    }
}

enum MCPJSONRPCMessage {
    case request(method: String, params: Any?, id: JSONRPCRequestID)
    case notification(method: String, params: Any?)
    case responseOnly
    case parseError
    case invalidRequest
}

enum MCPJSONRPC {
    static let supportedVersions = ["2025-06-18", "2025-03-26"]
    static let preferredVersion = "2025-06-18"

    static let parseErrorCode = -32700
    static let invalidRequestCode = -32600
    static let methodNotFoundCode = -32601
    static let invalidParamsCode = -32602
    static let internalErrorCode = -32603

    static func parse(data: Data) -> MCPJSONRPCMessage {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: []) else {
            return .parseError
        }
        return classify(object: object)
    }

    static func classify(object: Any) -> MCPJSONRPCMessage {
        guard let dict = object as? [String: Any], let jsonrpc = dict["jsonrpc"] as? String, jsonrpc == "2.0" else {
            return .invalidRequest
        }
        let hasID = dict.keys.contains("id")
        let parsedID = hasID ? JSONRPCRequestID(strict: dict["id"]) : nil
        let hasMethod = dict.keys.contains("method")
        let method = dict["method"] as? String

        if !hasMethod {
            let hasResult = dict.keys.contains("result")
            let hasError = dict.keys.contains("error")
            if hasID, parsedID != nil, hasResult != hasError {
                return .responseOnly
            }
            return .invalidRequest
        }
        guard let method else { return .invalidRequest }
        if !hasID {
            return .notification(method: method, params: dict["params"])
        }
        guard let validID = parsedID else { return .invalidRequest }
        return .request(method: method, params: dict["params"], id: validID)
    }

    static func negotiateVersion(_ requested: String) -> String {
        supportedVersions.contains(requested) ? requested : preferredVersion
    }

    static func successData(id: JSONRPCRequestID, result: Any) -> Data {
        serialize(["jsonrpc": "2.0", "id": id.jsonValue, "result": result])
    }

    static func errorData(id: JSONRPCRequestID?, code: Int, message: String) -> Data {
        serialize([
            "jsonrpc": "2.0",
            "id": id?.jsonValue ?? NSNull(),
            "error": ["code": code, "message": message] as [String: Any]
        ])
    }

    static func responseData(fromResultData data: Data, id: JSONRPCRequestID) -> Data {
        let resultObject = (try? JSONSerialization.jsonObject(with: data, options: [])) ?? [:]
        return successData(id: id, result: resultObject)
    }

    static func compactJSONString(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: []),
              let string = String(data: data, encoding: .utf8)
        else { return "{}" }
        return string
    }

    static func serializeJSONValue(_ value: Any?) -> Data {
        let object: Any = value ?? NSNull()
        return (try? JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed])) ?? Data("null".utf8)
    }

    static func serialize(_ object: Any) -> Data {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [])
        else {
            return Data(
                "{\"jsonrpc\":\"2.0\",\"id\":null,\"error\":{\"code\":-32603,\"message\":\"Internal error\"}}"
                    .utf8
            )
        }
        return data
    }

    static func serverVersion() -> String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0"
    }
}
