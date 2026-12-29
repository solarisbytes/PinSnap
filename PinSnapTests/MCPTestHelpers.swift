import Foundation
@testable import PinSnap

struct MCPTestResponse {
    let status: Int
    let headers: [MCPHTTPHeader]
    let body: Data
}

func mcpHTTPRequestData(
    method: String = "POST",
    target: String = "/mcp",
    host: String? = "127.0.0.1:43789",
    token: String? = testMCPToken,
    sessionID: String? = nil,
    protocolVersion: String? = nil,
    origin: String? = nil,
    extraHeaders: [(String, String)] = [],
    bodyObject: [String: Any]? = nil,
    rawBody: Data? = nil,
    includeContentType: Bool = true,
    contentLengthOverride: String? = nil
) -> Data {
    let body = rawBody ?? (bodyObject.flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data("{}".utf8))
    var lines = ["\(method) \(target) HTTP/1.1"]
    if let host { lines.append("Host: \(host)") }
    if let token { lines.append("Authorization: Bearer \(token)") }
    if let sessionID { lines.append("Mcp-Session-Id: \(sessionID)") }
    if let protocolVersion { lines.append("MCP-Protocol-Version: \(protocolVersion)") }
    if let origin { lines.append("Origin: \(origin)") }
    for (name, value) in extraHeaders { lines.append("\(name): \(value)") }
    if method == "POST", includeContentType { lines.append("Content-Type: application/json") }
    let cl = contentLengthOverride ?? (method == "POST" ? String(body.count) : nil)
    if let cl { lines.append("Content-Length: \(cl)") }
    let head = lines.joined(separator: "\r\n") + "\r\n\r\n"
    return Data(head.utf8) + body
}

func sendThroughParser(
    _ data: Data,
    boundPort: UInt16 = 43789,
    processor: MCPRequestProcessor
) async -> MCPTestResponse? {
    var parser = MCPHTTPParser()
    let state = parser.feed(data)
    guard case let .complete(request) = state else {
        if case let .failed(status, _) = state {
            return MCPTestResponse(status: status, headers: [], body: MCPHTTPResponse.errorStatus(status).body)
        }
        return nil
    }
    let response = await processor.handle(request: request, boundPort: boundPort)
    return MCPTestResponse(status: response.status, headers: response.extraHeaders, body: response.body)
}

func jsonRPCObject(from body: Data) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
}

func toolResultObject(from body: Data) -> [String: Any]? {
    let root = jsonRPCObject(from: body)
    return root?["result"] as? [String: Any]
}

func toolErrorCode(from body: Data) -> String? {
    guard let result = toolResultObject(from: body),
          let content = result["content"] as? [[String: Any]],
          let text = content.first?["text"] as? String,
          let data = text.data(using: .utf8),
          let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    return payload["code"] as? String
}

func mcpInitBody(protocolVersion: String = "2025-06-18", id: Any = 1) -> [String: Any] {
    ["jsonrpc": "2.0", "id": id, "method": "initialize", "params": ["protocolVersion": protocolVersion]]
}

func headerValue(_ name: String, in headers: [MCPHTTPHeader]) -> String? {
    headers.first(where: { $0.name.lowercased() == name.lowercased() })?.value
}

func eventuallyAsync(
    _ condition: @escaping @Sendable () async -> Bool,
    timeoutSeconds: TimeInterval = 3.0
) async -> Bool {
    let deadline = ProcessInfo.processInfo.systemUptime + timeoutSeconds
    while ProcessInfo.processInfo.systemUptime < deadline {
        if await condition() { return true }
        await Task.yield()
    }
    return await condition()
}

func httpStatusAndBody(_ raw: Data) -> (status: Int, body: Data) {
    let statusText = String(bytes: raw.prefix(32), encoding: .utf8) ?? ""
    let parts = statusText.split(separator: " ")
    let status = parts.count >= 2 ? Int(parts[1]) ?? 0 : 0
    guard let range = raw.range(of: Data("\r\n\r\n".utf8)) else { return (status, Data()) }
    return (status, Data(raw[range.upperBound...]))
}

func sendOverListener(
    _ listener: FakeMCPSocketListener,
    _ request: Data
) async -> MCPTestResponse? {
    let connection = FakeMCPSocketConnection()
    listener.emitConnection(connection)
    _ = connection.feed(request)
    let arrived = await eventually { connection.sendCount == 1 }
    guard arrived else { return nil }
    let parsed = httpStatusAndBody(connection.sentData)
    var headers: [MCPHTTPHeader] = []
    if let headText = String(
        bytes: connection.sentData[0 ..< (connection.sentData.range(of: Data("\r\n\r\n".utf8))?.upperBound ?? 0)],
        encoding: .utf8
    ) {
        for line in headText.components(separatedBy: "\r\n").dropFirst() where line.contains(":") {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 {
                headers.append(MCPHTTPHeader(
                    name: String(parts[0]),
                    value: String(parts[1]).trimmingCharacters(in: .whitespaces)
                ))
            }
        }
    }
    return MCPTestResponse(status: parsed.status, headers: headers, body: parsed.body)
}
