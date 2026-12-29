import Foundation
@testable import PinSnap
import Testing

struct MCPValidationOrderTests {
    @Test("Stage 3 Host allowlist runs before Bearer; invalid host returns exact 400 without auth")
    func hostBeforeBearer() async throws {
        let box = MCPTokenBox()
        box.update(testMCPToken)
        let registry = MCPSessionRegistry()
        let tool = FakeMCPToolExecutor()
        let processor = MCPRequestProcessor(tokenBox: box, sessionRegistry: registry, toolExecutor: tool)

        let badHostNoAuth = try #require(await sendThroughParser(
            mcpHTTPRequestData(host: "evil.com", token: nil, bodyObject: mcpInitBody()),
            processor: processor
        ))
        #expect(badHostNoAuth.status == 400)

        for host in [
            "evil.com", "127.0.0.1.evil.com", "user@127.0.0.1", "localhost.evil.com",
            "127.0.0.1:9999", "localhost:9999", "[::1]:43789", "localhost."
        ] {
            let result = try #require(await sendThroughParser(
                mcpHTTPRequestData(host: host, token: testMCPToken, bodyObject: mcpInitBody()),
                processor: processor
            ))
            #expect(result.status == 400, "Host \(host) expected 400 got \(result.status)")
            #expect(result.headers.allSatisfy { $0.name.lowercased() != "www-authenticate" })
        }
        for validHost in ["127.0.0.1", "localhost", "LOCALHOST", "127.0.0.1:43789", "localhost:43789"] {
            let result = try #require(await sendThroughParser(
                mcpHTTPRequestData(host: validHost, token: nil, bodyObject: mcpInitBody()),
                processor: processor
            ))
            #expect(result.status == 401, "Valid host \(validHost) should pass Stage 3 to Bearer 401")
        }
        let mcpCheck1 = await registry.sessionCount() == 0
        #expect(mcpCheck1)
        #expect(tool.callCount == 0)
    }

    @Test("Stage 4 Bearer precedes Origin/path/session/JSON; WWW-Authenticate only on 401")
    func bearerPrecedenceAndHeaderRules() async throws {
        let box = MCPTokenBox()
        box.update(testMCPToken)
        let registry = MCPSessionRegistry()
        let tool = FakeMCPToolExecutor()
        let processor = MCPRequestProcessor(tokenBox: box, sessionRegistry: registry, toolExecutor: tool)

        let missingOnInitialize = try #require(await sendThroughParser(
            mcpHTTPRequestData(token: nil, bodyObject: mcpInitBody()),
            processor: processor
        ))
        #expect(missingOnInitialize.status == 401)
        #expect(missingOnInitialize.headers.contains(MCPHTTPHeader(name: "WWW-Authenticate", value: "Bearer")))
        #expect(!missingOnInitialize.headers.contains { $0.name.lowercased() == "mcp-session-id" })
        let mcpCheck2 = await registry.sessionCount() == 0
        #expect(mcpCheck2)

        for (target, session) in [("/mcp?token=x", nil), ("/mcp", "nonexistent"), ("/mcp", nil)] {
            let result = try #require(await sendThroughParser(
                mcpHTTPRequestData(
                    target: target,
                    token: "wrong-token-of-completely-different-length-123",
                    sessionID: session,
                    origin: "https://evil.example",
                    bodyObject: ["jsonrpc": "2.0", "id": 1, "method": "ping"]
                ),
                processor: processor
            ))
            #expect(result.status == 401)
            #expect(result.headers.contains(MCPHTTPHeader(name: "WWW-Authenticate", value: "Bearer")))
        }

        await assertBadBearerHeadersRejected(processor: processor)

        // Constant-time helper equal/unequal length and case-insensitive scheme acceptance
        #expect(MCPAuth.constantTimeEquals("abcd", "abcd"))
        #expect(!MCPAuth.constantTimeEquals("abcd", "abce"))
        #expect(!MCPAuth.constantTimeEquals("abcd", "abc"))
        #expect(!MCPAuth.constantTimeEquals("abcd", "abcde"))
        let schemeBody = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\","
            + "\"params\":{\"protocolVersion\":\"2025-06-18\"}}"
        let schemeRaw = "POST /mcp HTTP/1.1\r\nHost: localhost\r\nAuthorization: bEaReR \(testMCPToken)\r\n"
            + "Content-Type: application/json\r\nContent-Length: \(schemeBody.utf8.count)\r\n\r\n\(schemeBody)"
        var schemeParser = MCPHTTPParser()
        guard case let .complete(schemeRequest) = schemeParser.feed(Data(schemeRaw.utf8)) else {
            Issue.record("Expected scheme request parse")
            return
        }
        let mcpCheck3 = await processor.handle(request: schemeRequest, boundPort: 43789).status == 200
        #expect(mcpCheck3)
        let mcpCheck4 = await registry.sessionCount() == 1
        #expect(mcpCheck4)
        #expect(tool.callCount == 0)
    }

    private func assertBadBearerHeadersRejected(processor: MCPRequestProcessor) async {
        for badAuthHeader in [
            "Basic \(testMCPToken)", "Bearer", "Bearer ", "Bearer  \(testMCPToken)",
            "Bearer \(testMCPToken) extra", "bearer wrong"
        ] {
            var parser = MCPHTTPParser()
            let raw = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:43789\r\nAuthorization: \(badAuthHeader)\r\n"
                + "Content-Type: application/json\r\nContent-Length: 2\r\n\r\n{}"
            guard case let .complete(request) = parser.feed(Data(raw.utf8)) else {
                Issue.record("Parser should accept structurally valid header")
                return
            }
            let response = await processor.handle(request: request, boundPort: 43789)
            #expect(response.status == 401, "Auth header \(badAuthHeader) should get 401")
        }
    }
}

struct MCPOriginPathCORSAndURLCommandTests {
    @Test("Stage 5 Origin exact 403 allowlist with valid Bearer, and valid Origin passes stage 5")
    func originRules() async throws {
        let box = MCPTokenBox()
        box.update(testMCPToken)
        let registry = MCPSessionRegistry()
        let tool = FakeMCPToolExecutor()
        let processor = MCPRequestProcessor(tokenBox: box, sessionRegistry: registry, toolExecutor: tool)

        for origin in [
            "https://evil.example", "http://evil.example", "null", "https://localhost",
            "http://127.0.0.1:9999", "http://user@127.0.0.1:43789", "https://127.0.0.1:43789",
            "http://127.0.0.1:43789/?x=1#f"
        ] {
            let result = try #require(await sendThroughParser(
                mcpHTTPRequestData(origin: origin, bodyObject: mcpInitBody()),
                processor: processor
            ))
            #expect(result.status == 403, "Origin \(origin) expected 403 got \(result.status)")
            #expect(result.headers.allSatisfy { $0.name.lowercased() != "www-authenticate" })
        }

        let allowedOrigins: [String?] = [
            nil,
            "http://localhost:43789",
            "http://127.0.0.1:43789",
            "http://localhost",
            "http://LOCALHOST:43789"
        ]
        for origin in allowedOrigins {
            let result = try #require(await sendThroughParser(
                mcpHTTPRequestData(origin: origin, bodyObject: mcpInitBody()),
                processor: processor
            ))
            #expect(result.status == 200, "Origin \(String(describing: origin)) should pass stage 5")
        }

        let dupOriginRaw = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:43789\r\nAuthorization: Bearer \(testMCPToken)\r\n"
            + "Origin: http://localhost\r\nOrigin: http://localhost\r\nContent-Type: application/json\r\n"
            + "Content-Length: 2\r\n\r\n{}"
        var dupParser = MCPHTTPParser()
        guard case let .complete(request) = dupParser.feed(Data(dupOriginRaw.utf8)) else {
            Issue.record("Expected duplicate Origin request to parse")
            return
        }
        let mcpCheck5 = await processor.handle(request: request, boundPort: 43789).status == 403
        #expect(mcpCheck5)
    }

    @Test("Stage 6 path 404 and OPTIONS/PUT/HEAD/GET/PATCH 405 without CORS headers")
    func pathAndMethodRouting() async throws {
        let box = MCPTokenBox()
        box.update(testMCPToken)
        let registry = MCPSessionRegistry()
        let tool = FakeMCPToolExecutor()
        let processor = MCPRequestProcessor(tokenBox: box, sessionRegistry: registry, toolExecutor: tool)

        for target in ["/mcp?token=x", "/", "/mcp/", "/other"] {
            let result = try #require(await sendThroughParser(
                mcpHTTPRequestData(target: target, bodyObject: mcpInitBody()),
                processor: processor
            ))
            #expect(result.status == 404, "Target \(target) expected 404 got \(result.status)")
        }
        for method in ["OPTIONS", "PUT", "HEAD", "PATCH", "GET"] {
            let result = try #require(await sendThroughParser(
                mcpHTTPRequestData(method: method, bodyObject: nil),
                processor: processor
            ))
            #expect(result.status == 405, "Method \(method) expected 405 got \(result.status)")
            #expect(result.headers.allSatisfy { !$0.name.lowercased().hasPrefix("access-control-allow") })
            #expect(result.headers.allSatisfy { $0.name.lowercased() != "www-authenticate" })
        }
    }

    @Test("URLCommandRouter rejects all MCP enable/disable/token/port URL commands")
    func urlRouterRejectsMCPCommands() throws {
        let urls = [
            "pinsnap://mcp", "pinsnap://mcp/enable", "pinsnap://mcp/disable", "pinsnap://mcp/token",
            "pinsnap://mcp/rotate-token", "pinsnap://mcp/enable?token=TEST_ONLY_ABC", "pinsnap://mcp?port=43789",
            "pinsnap://enable-mcp", "pinsnap://mcp-server?enabled=true"
        ]
        for raw in urls {
            let url = try #require(URL(string: raw))
            do {
                _ = try URLCommandRouter.parse(url)
                Issue.record("Unexpectedly accepted URL: \(raw)")
            } catch let error as URLCommandError {
                #expect(error == .unknownCommand || error == .forbiddenParameter("token")
                    || error == .forbiddenParameter("port") || error == .forbiddenParameter("enabled"))
            }
        }
        let pathURL = try #require(URL(string: "pinsnap://capture?path=/tmp/mcp"))
        #expect(throws: URLCommandError.self) { _ = try URLCommandRouter.parse(pathURL) }
    }
}
