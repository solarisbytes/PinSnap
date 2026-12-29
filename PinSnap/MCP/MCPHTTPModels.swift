import Foundation

struct MCPHTTPHeader: Equatable, Sendable {
    let name: String
    let value: String
}

/// Parsed HTTP/1.1 request value. Header multiplicity and original names are preserved so duplicate
/// Content-Length, Host, or Authorization headers can be detected deterministically.
struct MCPHTTPRequest: Equatable, Sendable {
    let method: String
    let target: String
    let headers: [MCPHTTPHeader]
    let body: Data

    func headerValues(_ name: String) -> [String] {
        let lower = name.lowercased()
        return headers.compactMap { $0.name.lowercased() == lower ? $0.value : nil }
    }
}

struct MCPHTTPResponse: Equatable, Sendable {
    let status: Int
    var body: Data
    var extraHeaders: [MCPHTTPHeader]
    var contentType: String

    init(
        status: Int,
        body: Data = Data(),
        extraHeaders: [MCPHTTPHeader] = [],
        contentType: String = "application/json"
    ) {
        self.status = status
        self.body = body
        self.extraHeaders = extraHeaders
        self.contentType = contentType
    }

    static func json(
        status: Int,
        bodyObject: [String: Any],
        extraHeaders: [MCPHTTPHeader] = []
    ) -> MCPHTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: bodyObject, options: [])) ?? Data("{}".utf8)
        return MCPHTTPResponse(status: status, body: data, extraHeaders: extraHeaders)
    }

    static func errorStatus(_ status: Int) -> MCPHTTPResponse {
        json(status: status, bodyObject: ["error": reasonPhrase(for: status)])
    }

    static func empty(status: Int, extraHeaders: [MCPHTTPHeader] = []) -> MCPHTTPResponse {
        MCPHTTPResponse(status: status, body: Data(), extraHeaders: extraHeaders)
    }

    func serializedData() -> Data {
        var head = "HTTP/1.1 \(status) \(Self.reasonPhrase(for: status))\r\n"
        if !body.isEmpty {
            head += "Content-Type: \(contentType)\r\n"
        }
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n"
        for header in extraHeaders {
            head += "\(header.name): \(header.value)\r\n"
        }
        head += "\r\n"
        var data = Data(head.utf8)
        data.append(body)
        return data
    }

    private static let reasonPhrases: [Int: String] = [
        200: "OK", 202: "Accepted", 204: "No Content",
        400: "Bad Request", 401: "Unauthorized", 403: "Forbidden",
        404: "Not Found", 405: "Method Not Allowed", 409: "Conflict",
        411: "Length Required", 413: "Content Too Large", 415: "Unsupported Media Type",
        503: "Service Unavailable"
    ]

    static func reasonPhrase(for status: Int) -> String {
        reasonPhrases[status] ?? "Error"
    }
}
