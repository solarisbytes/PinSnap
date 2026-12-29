import Darwin
import Foundation
import Network
import os
@testable import PinSnap
import Testing

private enum LoopbackTestError: Error {
    case timeout
    case connectionFailed
    case invalidResponse
}

/// Raw HTTP client over NWConnection to 127.0.0.1; creates a fresh box per request so runs never share state.
private enum RawLoopbackClient {
    static func send(
        port: UInt16,
        request: Data,
        halfCloseWrite: Bool = false,
        timeoutSeconds: TimeInterval = 10
    ) async throws -> Data {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { throw LoopbackTestError.connectionFailed }
        let connection = NWConnection(host: NWEndpoint.Host("127.0.0.1"), port: nwPort, using: .tcp)
        let box = LoopbackClientBox(connection: connection)
        return try await box.start(request: request, halfCloseWrite: halfCloseWrite, timeoutSeconds: timeoutSeconds)
    }
}

private final class LoopbackClientBox: Sendable {
    private struct State {
        var received = Data()
        var continuation: CheckedContinuation<Data, Error>?
        var finished = false
        var timerTask: Task<Void, Never>?
    }

    let connection: NWConnection
    private let storage = OSAllocatedUnfairLock(initialState: State())

    init(connection: NWConnection) { self.connection = connection }

    func start(request: Data, halfCloseWrite: Bool, timeoutSeconds: TimeInterval) async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            storage.withLock { $0.continuation = cont }
            let queue = DispatchQueue(label: "io.github.solarisbytes.PinSnap.mcp.client-box")
            connection.stateUpdateHandler = { [self] state in
                switch state {
                case .ready:
                    connection.send(
                        content: request,
                        contentContext: .defaultMessage,
                        isComplete: halfCloseWrite,
                        completion: .contentProcessed { [weak self] error in
                            if error != nil {
                                self?.finish(.failure(LoopbackTestError.connectionFailed), cancel: true)
                            }
                        }
                    )
                case .failed:
                    finish(.failure(LoopbackTestError.connectionFailed), cancel: false)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            receiveNext()

            let timer = Task.detached { [self] in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                guard !Task.isCancelled else { return }
                finish(.failure(LoopbackTestError.timeout), cancel: true)
            }
            let shouldCancelTimer = storage.withLock { state -> Bool in
                if state.finished { return true }
                state.timerTask = timer
                return false
            }
            if shouldCancelTimer { timer.cancel() }
        }
    }

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] data, _, isComplete, error in
            if let data, !data.isEmpty {
                storage.withLock { $0.received.append(data) }
            }
            if isComplete {
                let all = storage.withLock { $0.received }
                finish(.success(all), cancel: true)
                return
            }
            if error != nil {
                let all = storage.withLock { $0.received }
                if all.isEmpty {
                    finish(.failure(LoopbackTestError.connectionFailed), cancel: true)
                } else {
                    finish(.success(all), cancel: true)
                }
                return
            }
            receiveNext()
        }
    }

    private func finish(_ result: Result<Data, Error>, cancel: Bool) {
        let resolved = storage.withLock { state -> (CheckedContinuation<Data, Error>, Result<Data, Error>)? in
            guard !state.finished, let cont = state.continuation else { return nil }
            state.finished = true
            state.continuation = nil
            state.timerTask?.cancel()
            state.timerTask = nil
            let finalResult: Result<Data, Error> = switch result {
            case let .success(value): .success(value.isEmpty ? state.received : value)
            case let .failure(error): .failure(error)
            }
            return (cont, finalResult)
        }
        guard let (cont, finalResult) = resolved else { return }
        if cancel { connection.cancel() }
        connection.stateUpdateHandler = nil
        cont.resume(with: finalResult)
    }
}

private struct LoopbackHarness {
    let listener: NWMCPSocketListener
    let server: MCPSocketServer
    let port: UInt16

    func stop() {
        server.cancelAllConnectionsSync()
        listener.stop()
    }
}

private func startLoopbackServer(
    token: String,
    tool: any MCPToolExecuting,
    port: Int = 0
) async throws -> LoopbackHarness {
    let tokenBox = MCPTokenBox()
    tokenBox.update(token)
    let registry = MCPSessionRegistry(policy: .noIdleExpiry)
    let processor = MCPRequestProcessor(tokenBox: tokenBox, sessionRegistry: registry, toolExecutor: tool)
    let portBox = OSAllocatedUnfairLock(initialState: UInt16(0))
    let server = MCPSocketServer(
        processor: processor,
        boundPortProvider: { portBox.withLock { $0 } }
    )
    let listener = NWMCPSocketListener(port: port)
    let boundPort = try await listener.start(
        onConnection: { [weak server] connection in server?.admit(connection) },
        onEvent: { event in
            if case let .ready(readyPort) = event {
                portBox.withLock { $0 = readyPort }
            }
        }
    )
    return LoopbackHarness(listener: listener, server: server, port: boundPort)
}

private func rawHTTPPOST(
    target: String = "/mcp",
    port: UInt16,
    token: String?,
    session: String? = nil,
    extraHeaders: String = "",
    bodyObject: [String: Any]? = nil
) -> Data {
    let body = bodyObject.flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data("{}".utf8)
    var lines = ["POST \(target) HTTP/1.1", "Host: 127.0.0.1:\(port)"]
    if let token { lines.append("Authorization: Bearer \(token)") }
    if let session { lines.append("Mcp-Session-Id: \(session)") }
    lines.append(extraHeaders) // caller passes extra header lines or empty
    lines = lines.filter { !$0.isEmpty }
    lines.append("Content-Type: application/json")
    lines.append("Content-Length: \(body.count)")
    return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + body
}

private func findClosedEphemeralPort() throws -> UInt16 {
    let fd = socket(AF_INET, Int32(SOCK_STREAM), 0)
    guard fd >= 0 else { throw LoopbackTestError.connectionFailed }
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = 0
    address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
    let bound = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
            Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    guard bound == 0 else { throw LoopbackTestError.connectionFailed }
    var result = sockaddr_in()
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let got = withUnsafeMutablePointer(to: &result) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
            getsockname(fd, sockPtr, &length)
        }
    }
    guard got == 0 else { throw LoopbackTestError.connectionFailed }
    return UInt16(bigEndian: result.sin_port)
}

struct MCPLoopbackIntegrationTests {
    private func initializeLoopbackSession(harness: LoopbackHarness, token: String) async throws -> String {
        let initData = try await RawLoopbackClient.send(
            port: harness.port,
            request: rawHTTPPOST(port: harness.port, token: token, bodyObject: mcpInitBody())
        )
        #expect(httpStatusAndBody(initData).status == 200)
        let initParsed = try #require(String(bytes: initData, encoding: .utf8))
        #expect(initParsed.lowercased().contains("connection: close"))
        let sessionID = try #require(extractHeader("Mcp-Session-Id", fromRaw: initData))
        #expect(!sessionID.isEmpty)

        let listData = try await RawLoopbackClient.send(
            port: harness.port,
            request: rawHTTPPOST(
                port: harness.port,
                token: token,
                session: sessionID,
                extraHeaders: "MCP-Protocol-Version: 2025-06-18",
                bodyObject: ["jsonrpc": "2.0", "id": 2, "method": "tools/list"]
            )
        )
        #expect(httpStatusAndBody(listData).status == 200)
        let listBody = httpStatusAndBody(listData).body
        let tools =
            try #require((jsonRPCObject(from: listBody)?["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(tools.count == 3)
        return sessionID
    }

    @Test("Loopback handshake, list, notification, wrong token and half-close all behave per contract")
    func realLoopbackHandshakeAndHalfClose() async throws {
        let token = "TEST_ONLY_LOOPBACK_TOKEN_1234567890abcdef"
        let harness = try await startLoopbackServer(token: token, tool: FakeMCPToolExecutor())
        defer { harness.stop() }
        #expect(harness.port > 0)

        let sessionID = try await initializeLoopbackSession(harness: harness, token: token)

        let noteData = try await RawLoopbackClient.send(
            port: harness.port,
            request: rawHTTPPOST(
                port: harness.port, token: token, session: sessionID,
                bodyObject: ["jsonrpc": "2.0", "method": "notifications/initialized"]
            )
        )
        #expect(httpStatusAndBody(noteData).status == 202)
        #expect(httpStatusAndBody(noteData).body.isEmpty)

        let wrongToken = try await RawLoopbackClient.send(
            port: harness.port,
            request: rawHTTPPOST(port: harness.port, token: "wrong", bodyObject: mcpInitBody())
        )
        #expect(httpStatusAndBody(wrongToken).status == 401)
        #expect(extractHeader("WWW-Authenticate", fromRaw: wrongToken) == "Bearer")

        // Half-closed write side (isComplete true on client send) still receives complete response
        let halfCloseData = try await RawLoopbackClient.send(
            port: harness.port,
            request: rawHTTPPOST(
                port: harness.port,
                token: token,
                session: sessionID,
                bodyObject: ["jsonrpc": "2.0", "id": 3, "method": "ping"]
            ),
            halfCloseWrite: true
        )
        #expect(httpStatusAndBody(halfCloseData).status == 200)
        #expect(jsonRPCObject(from: httpStatusAndBody(halfCloseData).body)?["result"] != nil)
    }

    @Test("Real socket delivers 10 consecutive ~8 MiB base64 responses byte-perfectly under Connection close + cancel")
    func largeImageTransfersBytePerfect() async throws {
        // Build a ~6 MiB binary blob whose base64 payload produces an ~8 MiB JSON CallToolResult body.
        let blobSize = 6 * 1024 * 1024
        var blob = Data(count: blobSize)
        for index in 0 ..< blobSize { blob[index] = UInt8((index &* 31 &+ index >> 7) % 251) }
        let base64 = blob.base64EncodedString()
        let callResult = MCPToolResultFormatting.callToolResultData(
            content: [
                ["type": "image", "data": base64, "mimeType": "image/png"],
                ["type": "text", "text": "{\"ok\":true}"]
            ],
            isError: false
        )
        let fakeTool = FakeMCPToolExecutor { _, _ in callResult }
        let token = "TEST_ONLY_LOOPBACK_LARGE_TOKEN"
        let harness = try await startLoopbackServer(token: token, tool: fakeTool)
        defer { harness.stop() }

        // Initialize session first so tools/call passes Stage 7
        let initData = try await RawLoopbackClient.send(
            port: harness.port,
            request: rawHTTPPOST(port: harness.port, token: token, bodyObject: mcpInitBody())
        )
        let sessionID = try #require(extractHeader("Mcp-Session-Id", fromRaw: initData))

        for iteration in 0 ..< 10 {
            let raw = try await RawLoopbackClient.send(
                port: harness.port,
                request: rawHTTPPOST(
                    port: harness.port, token: token, session: sessionID,
                    bodyObject: [
                        "jsonrpc": "2.0", "id": 100 + iteration, "method": "tools/call",
                        "params": ["name": "capture_screen", "arguments": ["displayID": 1]]
                    ]
                )
            )
            let headerEnd = try #require(raw.range(of: Data("\r\n\r\n".utf8))?.upperBound)
            let headerText = String(bytes: raw[0 ..< headerEnd], encoding: .utf8) ?? ""
            #expect(
                raw.count - headerEnd == rawHTTPContentLength(from: headerText),
                "Iteration \(iteration) length mismatch"
            )
            let body = Data(raw[headerEnd...])
            let root = try #require(jsonRPCObject(from: body))
            let result = try #require(root["result"] as? [String: Any])
            let content = try #require(result["content"] as? [[String: Any]])
            let returnedB64 = try #require(content.first?["data"] as? String)
            #expect(returnedB64 == base64, "Base64 payload mismatch on iteration \(iteration)")
        }
    }

    @Test("Controller with real NWListener handles rapid stop/start on same port and clean port changes")
    func controllerRealLoopbackRestart() async throws {
        let token = "TEST_ONLY_CONTROLLER_REAL_LOOPBACK_TOKEN"
        let tokenStore = FakeTokenStore(initialToken: token)
        let portA = try findClosedEphemeralPort()
        let portB = try findClosedEphemeralPort()
        let controller = MCPServerController(
            tokenStore: tokenStore,
            configuredPort: Int(portA),
            toolExecutor: FakeMCPToolExecutor(),
            makeListener: { port in NWMCPSocketListener(port: port) }
        )
        defer { Task { await controller.stop() } }

        for cycle in 0 ..< 3 {
            await controller.start()
            let state = await controller.currentState()
            guard case let .running(port) = state else {
                Issue.record("Cycle \(cycle) expected running state, got \(state)")
                return
            }
            #expect(port == portA)
            let response = try await RawLoopbackClient.send(
                port: port,
                request: rawHTTPPOST(port: port, token: token, bodyObject: mcpInitBody())
            )
            #expect(httpStatusAndBody(response).status == 200)
            await controller.stop()
        }

        await controller.start()
        await controller.applyPort(Int(portB))
        guard case let .running(newPort) = await controller.currentState() else {
            Issue.record("Expected running after real port change")
            return
        }
        #expect(newPort == portB)
        let afterChange = try await RawLoopbackClient.send(
            port: portB,
            request: rawHTTPPOST(port: portB, token: token, bodyObject: mcpInitBody())
        )
        #expect(httpStatusAndBody(afterChange).status == 200)
        await controller.stop()
    }
}

private func extractHeader(_ name: String, fromRaw raw: Data) -> String? {
    guard let text = String(bytes: raw, encoding: .utf8) else { return nil }
    let head = text.components(separatedBy: "\r\n\r\n").first ?? ""
    for line in head.components(separatedBy: "\r\n") {
        let parts = line.split(separator: ":", maxSplits: 1)
        if parts.count == 2, parts[0].lowercased() == name.lowercased() {
            return parts[1].trimmingCharacters(in: .whitespaces)
        }
    }
    return nil
}

private func rawHTTPContentLength(from headerText: String) -> Int? {
    for line in headerText.components(separatedBy: "\r\n") where line.lowercased().hasPrefix("content-length:") {
        let value = line.split(separator: ":", maxSplits: 1)[1]
        return Int(value.trimmingCharacters(in: .whitespaces))
    }
    return nil
}
