import Foundation
@testable import PinSnap
import Testing

func eventually(_ condition: @escaping @Sendable () -> Bool, timeoutSeconds: TimeInterval = 3.0) async -> Bool {
    let deadline = ProcessInfo.processInfo.systemUptime + timeoutSeconds
    while ProcessInfo.processInfo.systemUptime < deadline {
        if condition() { return true }
        await Task.yield()
    }
    return condition()
}

private func makeRequestBytes(
    method: String = "POST",
    target: String = "/mcp",
    headers: [(String, String)]? = nil,
    body: String = "{}",
    omitContentType: Bool = false
) -> Data {
    let bodyData = Data(body.utf8)
    var lines = ["\(method) \(target) HTTP/1.1", "Host: 127.0.0.1:43789"]
    if let headers {
        lines.removeAll { line in
            let name = String(line.split(separator: ":").first ?? Substring(""))
            return headers.contains(where: { $0.0.caseInsensitiveCompare(name) == .orderedSame })
        }
        lines += headers.map { "\($0.0): \($0.1)" }
    } else {
        if method == "POST", !omitContentType { lines.append("Content-Type: application/json") }
        lines.append("Content-Length: \(bodyData.count)")
    }
    let head = lines.joined(separator: "\r\n") + "\r\n\r\n"
    return Data(head.utf8) + bodyData
}

struct MCPHTTPParserTests {
    @Test("Valid POST with OWS splits identically at every byte boundary and random chunk sizes")
    func splitOffsetsAndChunks() {
        let body = "{\"jsonrpc\":\"2.0\",\"method\":\"ping\",\"id\":1,\"pad\":\"abcdefghijkl\"}"
        let expectedCount = body.utf8.count
        let bytes = makeRequestBytes(headers: [
            ("Host", "127.0.0.1:43789"),
            ("Content-Type", "application/json; charset=utf-8"),
            ("Content-Length", " \t\(expectedCount)  ")
        ], body: body)
        let parsedBody = Data(body.utf8)

        for split in 0 ... bytes.count {
            var parser = MCPHTTPParser()
            _ = parser.feedBytes(Array(bytes[0 ..< split]))
            let final = parser.feedBytes(Array(bytes[split...]))
            guard case let .complete(request) = final else {
                Issue.record("Expected complete at split \(split)")
                return
            }
            #expect(request.body == parsedBody)
            #expect(request.target == "/mcp")
        }
        var oneByte = MCPHTTPParser()
        for byte in bytes {
            _ = oneByte.feedBytes([byte])
        }
        #expect(oneByte.state == .complete(MCPHTTPRequest(
            method: "POST",
            target: "/mcp",
            headers: [
                MCPHTTPHeader(name: "Host", value: "127.0.0.1:43789"),
                MCPHTTPHeader(name: "Content-Type", value: "application/json; charset=utf-8"),
                MCPHTTPHeader(name: "Content-Length", value: "\(expectedCount)")
            ],
            body: parsedBody
        )))

        var randomChunk = MCPHTTPParser()
        let chunkSizes = [1, 3, 17, 2, 64, 5]
        var offset = 0
        var turn = 0
        while offset < bytes.count {
            let end = min(bytes.count, offset + chunkSizes[turn % chunkSizes.count])
            _ = randomChunk.feedBytes(Array(bytes[offset ..< end]))
            offset = end
            turn += 1
        }
        if case let .complete(request) = randomChunk.state {
            #expect(request.body == parsedBody)
        } else {
            Issue.record("Expected random chunk parse to complete")
        }
    }

    @Test("Extra pipelined bytes after declared body are ignored and never parsed as a second request")
    func pipelinedBytesIgnored() {
        var parser = MCPHTTPParser()
        let first = makeRequestBytes(body: "{\"a\":1}")
        let extra = makeRequestBytes(body: "{\"b\":2}")
        let state = parser.feed(first + extra)
        guard case let .complete(request) = state else {
            Issue.record("Expected complete state")
            return
        }
        #expect(request.body == Data("{\"a\":1}".utf8))
        #expect(parser.feed(extra) == state)
    }

    @Test("Malformed framing cases map to exact HTTP 400/411/413/415 statuses")
    func exactFramingStatuses() {
        func failedStatus(_ bytes: Data) -> Int? {
            var parser = MCPHTTPParser()
            let state = parser.feed(bytes)
            guard case let .failed(status, _) = state else { return nil }
            return status
        }
        let fullJSON = "{\"a\":1}"

        #expect(failedStatus(makeRequestBytes(headers: [
            ("Transfer-Encoding", "chunked"), ("Content-Length", "7")
        ])) == 400)
        #expect(failedStatus(makeRequestBytes(headers: [("Transfer-Encoding", "identity")])) == 400)
        #expect(failedStatus(makeRequestBytes(headers: [
            ("Content-Length", "7"), ("Content-Length", "7"), ("Content-Type", "application/json")
        ])) == 400)
        for badValue in ["-1", "+5", "5 0", "18446744073709551616", "", "0x10"] {
            #expect(
                failedStatus(makeRequestBytes(headers: [("Content-Length", badValue)])) == 400,
                "CL value \(badValue) must return 400"
            )
        }
        #expect(failedStatus(makeRequestBytes(headers: nil, omitContentType: false).removingHeader("Content-Length")) ==
            411)
        #expect(failedStatus(makeRequestBytes(headers: [
            ("Content-Length", "262145"), ("Content-Type", "application/json")
        ], body: fullJSON)) == 413)

        // 413 must trigger from header alone before any body bytes are fed
        var hugeParser = MCPHTTPParser()
        let hugeHeadersOnly = Data(
            "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\nContent-Length: 262145\r\n\r\n"
                .utf8
        )
        #expect(hugeParser.feed(hugeHeadersOnly) == .failed(status: 413, code: "body_too_large"))

        #expect(failedStatus(makeRequestBytes(headers: [
            ("Content-Length", "7"), ("Content-Type", "application/json"), ("Content-Encoding", "gzip")
        ])) == 415)
        #expect(failedStatus(makeRequestBytes(headers: nil, omitContentType: true)) == 415)
        #expect(failedStatus(makeRequestBytes(headers: [
            ("Content-Length", "7"), ("Content-Type", "text/plain")
        ])) == 415)

        #expect(failedStatus(makeRequestBytes(target: "http://127.0.0.1:43789/mcp")) == 400)
        #expect(failedStatus(makeRequestBytes(target: "/mcp#fragment")) == 400)
        #expect(failedStatus(makeRequestBytes(method: "GET", headers: [
            ("Host", "127.0.0.1"), ("Content-Length", "5")
        ], body: "12345")) == 400)
    }

    @Test("Header count, size, Host count, NUL, bare CR/LF, obs-fold and bad names return 400")
    func headerSyntaxBounds() {
        func failedStatus(_ data: Data) -> Int? {
            var parser = MCPHTTPParser()
            guard case let .failed(status, _) = parser.feed(data) else { return nil }
            return status
        }
        var exact65 = ["POST /mcp HTTP/1.1", "Host: 127.0.0.1", "Content-Type: application/json", "Content-Length: 2"]
        exact65 += (0 ..< 62).map { "X-H\($0): v" } // 3 + 62 = 65 headers
        #expect(exact65.count - 1 == 65)
        #expect(failedStatus(Data((exact65.joined(separator: "\r\n") + "\r\n\r\n{}").utf8)) == 400)

        var h64 = ["POST /mcp HTTP/1.1", "Host: 127.0.0.1", "Content-Type: application/json", "Content-Length: 2"]
        h64 += (0 ..< 61).map { "X-H\($0): v" } // 3 + 61 = 64 headers total
        #expect(h64.count - 1 == 64)
        var parser64 = MCPHTTPParser()
        guard case .complete = parser64.feed(Data((h64.joined(separator: "\r\n") + "\r\n\r\n{}").utf8)) else {
            Issue.record("Exactly 64 headers should be accepted")
            return
        }

        let oversizedHeader = Data(("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nX-Big: "
                + String(repeating: "a", count: 17000) +
                "\r\nContent-Length: 0\r\nContent-Type: application/json\r\n\r\n").utf8)
        #expect(failedStatus(oversizedHeader) == 400)
        #expect(failedStatus(Data("POST /mcp HTTP/1.1\r\nContent-Length: 0\r\n\r\n".utf8)) == 400) // missing Host
        let dupHostRaw = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nHost: localhost\r\n"
            + "Content-Length: 0\r\nContent-Type: application/json\r\n\r\n"
        #expect(failedStatus(Data(dupHostRaw.utf8)) == 400)
        #expect(failedStatus(Data("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nX-A: b\0c\r\n\r\n".utf8)) == 400)
        #expect(failedStatus(Data("POST /mcp HTTP/1.1\nHost: 127.0.0.1\n\n".utf8)) == 400)
        #expect(failedStatus(Data("POST /mcp HTTP/1.1\rHost: 127.0.0.1\r\r".utf8)) == 400)
        #expect(failedStatus(Data("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\n folded: x\r\n\r\n".utf8)) == 400)
        #expect(failedStatus(Data("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nBad Name: x\r\n\r\n".utf8)) == 400)
        #expect(failedStatus(Data("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nBad:val: ok\r\n\tTab: x\r\n\r\n".utf8)) ==
            400)
        #expect(failedStatus(Data("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nX-Tab: a\tb\r\n\r\n".utf8)) == 400)

        // Origin-form with query parses and is left to Stage 6 for 404
        var queryParser = MCPHTTPParser()
        if case let .complete(request) = queryParser.feed(makeRequestBytes(target: "/mcp?token=x", body: "{}")) {
            #expect(request.target == "/mcp?token=x")
        } else {
            Issue.record("Origin-form query target should parse at Stage 2")
        }
    }

    @Test("HTTP response serializer emits exact Content-Length, Connection close, no Server or CORS headers")
    func responseSerializerContract() throws {
        let payload = Data("{\"text\":\"\\u{1F600}\"}".utf8)
        let response = MCPHTTPResponse(
            status: 200,
            body: payload,
            extraHeaders: [
                MCPHTTPHeader(name: "Mcp-Session-Id", value: "sess-123"),
                MCPHTTPHeader(name: "WWW-Authenticate", value: "Bearer")
            ]
        )
        let bytes = response.serializedData()
        let headerEnd = try #require(bytes.range(of: Data("\r\n\r\n".utf8))?.upperBound)
        let headString = String(bytes: bytes[0 ..< headerEnd], encoding: .utf8)
        #expect(headString?.hasPrefix("HTTP/1.1 200 OK\r\n") == true)
        #expect(headString?.contains("Content-Length: \(payload.count)\r\n") == true)
        #expect(headString?.contains("Connection: close\r\n") == true)
        #expect(headString?.contains("Content-Type: application/json\r\n") == true)
        #expect(headString?.contains("Mcp-Session-Id: sess-123\r\n") == true)
        #expect(headString?.contains("WWW-Authenticate: Bearer\r\n") == true)
        #expect(headString?.contains("Server:") == false)
        #expect(headString?.contains("Access-Control-Allow") == false)
        #expect(Data(bytes[headerEnd...]) == payload)

        let empty202 = MCPHTTPResponse.empty(status: 202).serializedData()
        #expect(String(bytes: empty202, encoding: .utf8)?.contains("Content-Length: 0\r\n") == true)
        #expect(empty202.suffix(4) == Data("\r\n\r\n".utf8))
    }
}

private extension Data {
    func removingHeader(_ name: String) -> Data {
        guard let text = String(data: self, encoding: .utf8) else { return self }
        let filtered = text.components(separatedBy: "\r\n")
            .filter { !$0.lowercased().hasPrefix(name.lowercased() + ":") }
        return Data(filtered.joined(separator: "\r\n").utf8)
    }
}
