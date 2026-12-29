import Foundation

/// Pure incremental HTTP/1.1 parser for bounded Streamable HTTP requests.
/// Non-origin-form targets and absolute-form URLs fail with 400 here; origin-form path routing
/// (including `/mcp?token=x` -> 404 after auth) is intentionally left to Stage 6 per the normative table.
struct MCPHTTPParser {
    enum ParseState: Equatable, Sendable {
        case incomplete
        case complete(MCPHTTPRequest)
        case failed(status: Int, code: String)
    }

    static let maxHeaderBytes = 16 * 1024
    static let maxHeaderCount = 64
    static let maxBodyBytes = 256 * 1024

    private struct ParsedHead {
        let method: String
        let target: String
        let headers: [MCPHTTPHeader]
        let bodyOffset: Int
        let contentLength: Int
    }

    private(set) var state: ParseState = .incomplete
    private var buffer: [UInt8] = []
    private var parsedHead: ParsedHead?
    private var earlyCheckedCount = 0

    mutating func feed(_ data: Data) -> ParseState {
        feedBytes(Array(data))
    }

    mutating func feedBytes(_ bytes: [UInt8]) -> ParseState {
        switch state {
        case .complete, .failed:
            return state
        case .incomplete:
            break
        }
        if !bytes.isEmpty {
            buffer.append(contentsOf: bytes)
        }
        return advance()
    }

    private mutating func advance() -> ParseState {
        if parsedHead == nil {
            if let terminator = findHeaderTerminator() {
                if hasInvalidEarlyBytes(limit: terminator + 4) { return state }
            } else if hasInvalidEarlyBytes(limit: buffer.count) {
                return state
            }
            guard let headEnd = findHeaderTerminator() else {
                if buffer.count > Self.maxHeaderBytes {
                    fail(400, "header_too_large")
                    return state
                }
                return .incomplete
            }
            if headEnd + 4 > Self.maxHeaderBytes {
                fail(400, "header_too_large")
                return state
            }
            guard let head = parseHead(headerBlockLength: headEnd + 4, bodyStart: headEnd + 4) else {
                return state
            }
            parsedHead = head
        }
        guard let head = parsedHead else { return state }
        let totalLength = head.bodyOffset + head.contentLength
        guard buffer.count >= totalLength else { return .incomplete }
        let body = Data(buffer[head.bodyOffset ..< totalLength])
        let request = MCPHTTPRequest(
            method: head.method,
            target: head.target,
            headers: head.headers,
            body: body
        )
        state = .complete(request)
        return state
    }

    private mutating func hasInvalidEarlyBytes(limit: Int) -> Bool {
        let start = min(earlyCheckedCount, limit)
        guard start < limit else { return false }
        defer { earlyCheckedCount = max(0, limit - 1) }
        for index in start ..< limit {
            let byte = buffer[index]
            if byte == 0 {
                fail(400, "nul_in_header")
                return true
            }
            if byte == 10, index == 0 || buffer[index - 1] != 13 {
                fail(400, "bare_lf")
                return true
            }
            if byte == 13, index + 1 < limit, buffer[index + 1] != 10 {
                fail(400, "bare_cr")
                return true
            }
        }
        return false
    }

    private mutating func fail(_ status: Int, _ code: String) {
        state = .failed(status: status, code: code)
    }

    private func isDoubleCRLF(at index: Int) -> Bool {
        buffer[index] == 13 && buffer[index + 1] == 10 && buffer[index + 2] == 13 && buffer[index + 3] == 10
    }

    private func findHeaderTerminator() -> Int? {
        guard buffer.count >= 4 else { return nil }
        let lastStart = buffer.count - 4
        for index in stride(from: 0, through: lastStart, by: 1) where isDoubleCRLF(at: index) {
            return index
        }
        return nil
    }

    private mutating func parseHead(headerBlockLength: Int, bodyStart: Int) -> ParsedHead? {
        let raw = Array(buffer[0 ..< headerBlockLength])
        guard !containsInvalidLineEndingsOrNUL(raw) else {
            fail(400, "invalid_header_bytes")
            return nil
        }
        let lines = splitCRLF(Array(raw[0 ..< (headerBlockLength - 4)]))
        guard let requestLine = lines.first, lines.count - 1 <= Self.maxHeaderCount else {
            fail(400, "too_many_headers")
            return nil
        }
        guard let (method, target) = parseRequestLine(requestLine) else {
            fail(400, "invalid_request_line")
            return nil
        }
        var headers: [MCPHTTPHeader] = []
        for line in lines.dropFirst() {
            guard let header = parseHeaderLine(line) else {
                fail(400, "invalid_header")
                return nil
            }
            headers.append(header)
        }
        guard validateHeaderSemantics(headers, method: method) else {
            return nil
        }
        return ParsedHead(
            method: method,
            target: target,
            headers: headers,
            bodyOffset: bodyStart,
            contentLength: parsedContentLength(headers)
        )
    }

    private func containsInvalidLineEndingsOrNUL(_ bytes: [UInt8]) -> Bool {
        for index in bytes.indices {
            let byte = bytes[index]
            if byte == 0 { return true }
            if byte == 10, index == 0 || bytes[index - 1] != 13 { return true }
            if byte == 13 {
                guard index + 1 < bytes.count, bytes[index + 1] == 10 else { return true }
            }
        }
        return false
    }

    private func splitCRLF(_ bytes: [UInt8]) -> [[UInt8]] {
        var result: [[UInt8]] = []
        var current: [UInt8] = []
        var index = 0
        while index < bytes.count {
            if bytes[index] == 13, index + 1 < bytes.count, bytes[index + 1] == 10 {
                result.append(current)
                current = []
                index += 2
            } else {
                current.append(bytes[index])
                index += 1
            }
        }
        result.append(current)
        return result
    }

    private func parseRequestLine(_ line: [UInt8]) -> (String, String)? {
        guard let parts = splitSingleSpace(line), parts.count == 3,
              let version = String(bytes: parts[2], encoding: .utf8), version == "HTTP/1.1",
              parts[0].allSatisfy(isTokenByte), !parts[0].isEmpty,
              let method = String(bytes: parts[0], encoding: .utf8),
              let target = String(bytes: parts[1], encoding: .utf8),
              target.hasPrefix("/"), !target.contains("#") else { return nil }
        return (method, target)
    }

    private func splitSingleSpace(_ line: [UInt8]) -> [[UInt8]]? {
        var result: [[UInt8]] = []
        var current: [UInt8] = []
        for byte in line {
            if byte == 0x20 {
                if current.isEmpty { return nil }
                result.append(current)
                current = []
            } else {
                current.append(byte)
            }
        }
        if current.isEmpty { return nil }
        result.append(current)
        return result
    }

    private func parseHeaderLine(_ line: [UInt8]) -> MCPHTTPHeader? {
        guard !line.isEmpty, line[0] != 0x20, line[0] != 0x09,
              let colonIndex = line.firstIndex(of: 0x3A), colonIndex > 0
        else { return nil }
        let nameBytes = Array(line[0 ..< colonIndex])
        guard nameBytes.allSatisfy(isTokenByte) else { return nil }
        var valueSlice = line[(colonIndex + 1)...]
        while valueSlice.first == 0x20 || valueSlice.first == 0x09 {
            valueSlice = valueSlice.dropFirst()
        }
        while valueSlice.last == 0x20 || valueSlice.last == 0x09 {
            valueSlice = valueSlice.dropLast()
        }
        guard valueSlice.allSatisfy({ $0 >= 0x20 && $0 != 0x7F }),
              let name = String(bytes: nameBytes, encoding: .utf8),
              let value = String(bytes: valueSlice, encoding: .utf8)
        else { return nil }
        return MCPHTTPHeader(name: name, value: value)
    }

    private func parsedContentLength(_ headers: [MCPHTTPHeader]) -> Int {
        let values = valuesFor("content-length", in: headers)
        guard values.count == 1, let parsed = UInt64(values[0]) else { return 0 }
        return Int(parsed)
    }

    private func valuesFor(_ lowerName: String, in headers: [MCPHTTPHeader]) -> [String] {
        headers.compactMap { $0.name.lowercased() == lowerName ? $0.value : nil }
    }

    private mutating func validateHeaderSemantics(_ headers: [MCPHTTPHeader], method: String) -> Bool {
        guard valuesFor("host", in: headers).count == 1 else {
            return failBool(400, "invalid_host_count")
        }
        guard valuesFor("transfer-encoding", in: headers).isEmpty else {
            return failBool(400, "transfer_encoding_rejected")
        }
        guard validateContentLength(valuesFor("content-length", in: headers), method: method) else { return false }
        return validateEntityHeaders(headers, method: method)
    }

    private mutating func validateContentLength(_ lengths: [String], method: String) -> Bool {
        guard lengths.count <= 1 else { return failBool(400, "duplicate_content_length") }
        guard let value = lengths.first else {
            return method == "POST" ? failBool(411, "length_required") : true
        }
        guard !value.isEmpty,
              value.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }),
              let parsed = UInt64(value), parsed <= UInt64(Int.max)
        else { return failBool(400, "malformed_content_length") }
        if method != "POST", parsed != 0 {
            return failBool(400, "unexpected_body_length")
        }
        if parsed > UInt64(Self.maxBodyBytes) {
            return failBool(413, "body_too_large")
        }
        return true
    }

    private mutating func validateEntityHeaders(_ headers: [MCPHTTPHeader], method: String) -> Bool {
        let encodings = valuesFor("content-encoding", in: headers)
        let validEncoding = encodings.count == 1 && encodings[0].lowercased() == "identity"
        if !encodings.isEmpty, !validEncoding { return failBool(415, "unsupported_content_encoding") }
        if method == "POST" {
            let contentTypes = valuesFor("content-type", in: headers)
            guard contentTypes.count == 1,
                  let mediaType = contentTypes.first?.split(separator: ";").first?
                      .trimmingCharacters(in: .whitespaces),
                  mediaType.lowercased() == "application/json"
            else { return failBool(415, "unsupported_media_type") }
        }
        return true
    }

    private mutating func failBool(_ status: Int, _ code: String) -> Bool {
        fail(status, code)
        return false
    }

    private func isTokenByte(_ byte: UInt8) -> Bool {
        switch byte {
        case 0x30 ... 0x39, 0x41 ... 0x5A, 0x61 ... 0x7A:
            true
        case 0x21, 0x23 ... 0x27, 0x2A, 0x2B, 0x2D, 0x2E, 0x5E, 0x5F, 0x60, 0x7C, 0x7E:
            true
        default:
            false
        }
    }
}
