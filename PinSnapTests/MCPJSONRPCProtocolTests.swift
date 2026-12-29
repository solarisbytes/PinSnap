import CoreFoundation
import Foundation
@testable import PinSnap
import Testing

private func makeSessionProcessor(
    version: String = "2025-06-18",
    tool: FakeMCPToolExecutor = FakeMCPToolExecutor()
) async -> (MCPRequestProcessor, String) {
    let box = MCPTokenBox()
    box.update(testMCPToken)
    let registry = MCPSessionRegistry()
    let processor = MCPRequestProcessor(tokenBox: box, sessionRegistry: registry, toolExecutor: tool)
    let initResult = await sendThroughParser(
        mcpHTTPRequestData(bodyObject: mcpInitBody(protocolVersion: version)),
        processor: processor
    )
    let sid = headerValue("Mcp-Session-Id", in: initResult?.headers ?? []) ?? ""
    return (processor, sid)
}

private func post(
    _ processor: MCPRequestProcessor,
    session: String?,
    rawBody: String? = nil,
    object: [String: Any]? = nil,
    extra: [(String, String)] = []
) async throws -> MCPTestResponse {
    try #require(await sendThroughParser(
        mcpHTTPRequestData(
            sessionID: session,
            extraHeaders: extra,
            bodyObject: object,
            rawBody: rawBody.map { Data($0.utf8) }
        ),
        processor: processor
    ))
}

private func errorCode(_ response: MCPTestResponse) -> Int? {
    let root = jsonRPCObject(from: response.body)
    return (root?["error"] as? [String: Any])?["code"] as? Int
}

struct MCPJSONRPCEnvelopeTests {
    @Test("Parse and envelope errors return -32700/-32600 with id:null over HTTP 200")
    func parseAndEnvelopeErrors() async throws {
        let (processor, sid) = await makeSessionProcessor()
        let malformed = try await post(processor, session: sid, rawBody: "{not valid json")
        #expect(malformed.status == 200)
        #expect(errorCode(malformed) == -32700)
        #expect(jsonRPCObject(from: malformed.body)?["id"] is NSNull)

        for raw in ["[{\"jsonrpc\":\"2.0\"}]", "123", "\"string\"", "true"] {
            let response = try await post(processor, session: sid, rawBody: raw)
            #expect(response.status == 200, "Non-object \(raw) must be HTTP 200")
            #expect(errorCode(response) == -32600, "Non-object \(raw) must be -32600")
            #expect(jsonRPCObject(from: response.body)?["id"] is NSNull)
        }

        for raw in [
            "{\"jsonrpc\":\"1.0\",\"id\":7,\"method\":\"ping\"}",
            "{\"id\":7,\"method\":\"ping\"}",
            "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":42}",
            "{\"jsonrpc\":\"2.0\",\"method\":\"ping\",\"id\":null,\"extra\":1}"
        ] {
            let response = try await post(processor, session: sid, rawBody: raw)
            #expect(errorCode(response) == -32600, "Envelope \(raw) expected -32600")
            #expect(jsonRPCObject(from: response.body)?["id"] is NSNull)
        }
    }

    @Test("id key presence and strict id types distinguish notifications from id:null/bool/float/overflow")
    func idMatrixAndNotifications() async throws {
        let (processor, sid) = await makeSessionProcessor()

        try await assertNotificationsReturn202(processor: processor, sid: sid)

        let explicitNull = try await post(
            processor,
            session: sid,
            rawBody: "{\"jsonrpc\":\"2.0\",\"id\":null,\"method\":\"ping\"}"
        )
        #expect(explicitNull.status == 200)
        #expect(errorCode(explicitNull) == -32600)
        let nullDict = try #require(jsonRPCObject(from: explicitNull.body))
        #expect(nullDict.keys.contains("id"))
        #expect(nullDict["id"] is NSNull)

        for badID in ["true", "false", "7.0", "1e3", "9223372036854775808", "{}", "[]"] {
            let response = try await post(
                processor,
                session: sid,
                rawBody: "{\"jsonrpc\":\"2.0\",\"id\":\(badID),\"method\":\"ping\"}"
            )
            #expect(errorCode(response) == -32600, "id \(badID) expected -32600")
            #expect(jsonRPCObject(from: response.body)?["id"] is NSNull, "id \(badID) must return id:null")
        }

        let precise = try await post(
            processor,
            session: sid,
            rawBody: "{\"jsonrpc\":\"2.0\",\"id\":9007199254740993,\"method\":\"ping\"}"
        )
        #expect(precise.status == 200)
        let rawText = String(bytes: precise.body, encoding: .utf8) ?? ""
        #expect(rawText.contains("9007199254740993"))
        #expect(!rawText.contains("9.007") && !rawText.contains("e+"))
        let preciseRoot = try #require(jsonRPCObject(from: precise.body))
        let echoedNumber = try #require(preciseRoot["id"] as? NSNumber)
        #expect(echoedNumber.int64Value == 9_007_199_254_740_993)

        let stringSeven = try await post(
            processor,
            session: sid,
            object: ["jsonrpc": "2.0", "id": "7", "method": "ping"]
        )
        let intSeven = try await post(processor, session: sid, object: ["jsonrpc": "2.0", "id": 7, "method": "ping"])
        #expect(stringSeven.status == 200 && intSeven.status == 200)
        #expect(jsonRPCObject(from: stringSeven.body)?["id"] as? String == "7")
        #expect((jsonRPCObject(from: intSeven.body)?["id"] as? NSNumber)?.int64Value == 7)
        #expect(SessionRequestKey(sessionID: sid, requestID: .string("7")) != SessionRequestKey(
            sessionID: sid,
            requestID: .int(7)
        ))
    }

    @Test("Responses-only objects return 202; unknown methods -32601; ping returns empty object")
    func responsesOnlyAndMethods() async throws {
        let (processor, sid) = await makeSessionProcessor()
        for raw in [
            "{\"jsonrpc\":\"2.0\",\"id\":99,\"result\":{\"x\":1}}",
            "{\"jsonrpc\":\"2.0\",\"id\":\"abc\",\"error\":{\"code\":1,\"message\":\"m\"}}"
        ] {
            let response = try await post(processor, session: sid, rawBody: raw)
            #expect(response.status == 202)
            #expect(response.body.isEmpty)
        }

        for method in ["resources/list", "prompts/list", "unknown/method"] {
            let response = try await post(processor, session: sid, object: [
                "jsonrpc": "2.0", "id": "req-42", "method": method
            ])
            #expect(response.status == 200)
            #expect(errorCode(response) == -32601)
            #expect(jsonRPCObject(from: response.body)?["id"] as? String == "req-42")
        }

        let ping = try await post(processor, session: sid, object: ["jsonrpc": "2.0", "id": 5, "method": "ping"])
        #expect(ping.status == 200)
        let result = try #require(jsonRPCObject(from: ping.body)?["result"] as? [String: Any])
        #expect(result.isEmpty)
    }

    private func assertNotificationsReturn202(processor: MCPRequestProcessor, sid: String) async throws {
        let notification = try await post(processor, session: sid, rawBody: "{\"jsonrpc\":\"2.0\",\"method\":\"ping\"}")
        #expect(notification.status == 202)
        #expect(notification.body.isEmpty)
        #expect(!notification.body.contains(Data("\"id\"".utf8)))

        for method in ["notifications/initialized", "notifications/unknown", "progress"] {
            let note = try await post(processor, session: sid, object: [
                "jsonrpc": "2.0", "method": method, "params": [:]
            ])
            #expect(note.status == 202)
            #expect(note.body.isEmpty)
        }
    }
}

struct MCPInitializeAndToolsListTests {
    @Test("initialize negotiation, capabilities shape, failed params allocate zero sessions, stale header ignored")
    func initializeRules() async throws {
        let box = MCPTokenBox()
        box.update(testMCPToken)
        let registry = MCPSessionRegistry()
        let processor = MCPRequestProcessor(
            tokenBox: box,
            sessionRegistry: registry,
            toolExecutor: FakeMCPToolExecutor()
        )

        let march = try await post(processor, session: nil, object: mcpInitBody(protocolVersion: "2025-03-26"))
        #expect(march.status == 200)
        let marchRoot = try #require(jsonRPCObject(from: march.body))
        let marchResult = try #require(marchRoot["result"] as? [String: Any])
        #expect(marchResult["protocolVersion"] as? String == "2025-03-26")
        let capabilities = try #require(marchResult["capabilities"] as? [String: Any])
        #expect(Set(capabilities.keys) == Set(["tools"]))
        let toolsCap = try #require(capabilities["tools"] as? [String: Any])
        let listChanged = try #require(toolsCap["listChanged"] as? NSNumber)
        #expect(CFGetTypeID(listChanged as CFTypeRef) == CFBooleanGetTypeID())
        #expect(listChanged.boolValue == false)
        let serverInfo = try #require(marchResult["serverInfo"] as? [String: Any])
        #expect(serverInfo["name"] as? String == "PinSnap")
        #expect((serverInfo["version"] as? String)?.isEmpty == false)
        let instructions = try #require(marchResult["instructions"] as? String)
        #expect(instructions.contains("top-left") && instructions.lowercased().contains("clipboard"))
        #expect(headerValue("Mcp-Session-Id", in: march.headers) != nil)

        let unsupported = try await post(processor, session: nil, object: mcpInitBody(protocolVersion: "2024-11-05"))
        #expect((jsonRPCObject(from: unsupported.body)?["result"] as? [String: Any])?["protocolVersion"] as? String ==
            "2025-06-18")

        let countBeforeStale = await registry.sessionCount()
        let stale = try await post(
            processor,
            session: "stale-old-session-id",
            object: mcpInitBody(protocolVersion: "2025-06-18"),
            extra: [("MCP-Protocol-Version", "bogus-version")]
        )
        #expect(stale.status == 200)
        let freshSID = try #require(headerValue("Mcp-Session-Id", in: stale.headers))
        #expect(freshSID != "stale-old-session-id")
        let mcpCheck1 = await registry.containsSession("stale-old-session-id") == false
        #expect(mcpCheck1)
        let mcpCheck2 = await registry.sessionCount() == countBeforeStale + 1
        #expect(mcpCheck2)

        try await assertInvalidInitializeParamsRejected(processor: processor, registry: registry)
    }

    @Test("Stage 7 session/version header checks and missing-vs-malformed session ordering")
    func sessionHeaderChecks() async throws {
        let (processor, sid) = await makeSessionProcessor(version: "2025-06-18")

        #expect(try await post(processor, session: nil, object: ["jsonrpc": "2.0", "id": 1, "method": "ping"])
            .status == 400)
        #expect(try await post(processor, session: "", object: ["jsonrpc": "2.0", "id": 1, "method": "ping"])
            .status == 400)
        #expect(try await post(processor, session: "unknown-sid", object: ["jsonrpc": "2.0", "id": 1, "method": "ping"])
            .status == 404)
        #expect(try await post(
            processor,
            session: sid,
            object: ["jsonrpc": "2.0", "id": 1, "method": "ping"],
            extra: [("MCP-Protocol-Version", "2025-03-26")]
        ).status == 400)
        #expect(try await post(
            processor,
            session: sid,
            object: ["jsonrpc": "2.0", "id": 1, "method": "ping"],
            extra: [("MCP-Protocol-Version", "2025-06-18")]
        ).status == 200)
        #expect(try await post(processor, session: sid, object: ["jsonrpc": "2.0", "id": 1, "method": "ping"])
            .status == 200)

        // Malformed JSON with valid session -> -32700; malformed JSON without session header -> 400 missing session
        let badJSONWithSession = try await post(processor, session: sid, rawBody: "{broken")
        #expect(errorCode(badJSONWithSession) == -32700)
        #expect(badJSONWithSession.status == 200)
        #expect(try await post(processor, session: nil, rawBody: "{broken").status == 400)
    }

    @Test("DELETE removes session -> 204 empty, subsequent use -> 404, missing -> 400, unknown -> 404")
    func deleteSessionSemantics() async throws {
        let (processor, sid) = await makeSessionProcessor()
        let registry = processor.sessionRegistry
        let missing = await sendThroughParser(
            mcpHTTPRequestData(method: "DELETE", sessionID: nil),
            processor: processor
        )
        #expect(missing?.status == 400)
        let unknown = await sendThroughParser(
            mcpHTTPRequestData(method: "DELETE", sessionID: "nope"),
            processor: processor
        )
        #expect(unknown?.status == 404)

        let deleted = await sendThroughParser(
            mcpHTTPRequestData(method: "DELETE", sessionID: sid),
            processor: processor
        )
        #expect(deleted?.status == 204)
        #expect(deleted?.body.isEmpty == true)
        let mcpCheck4 = await registry.containsSession(sid) == false
        #expect(mcpCheck4)

        let after = try await post(processor, session: sid, object: ["jsonrpc": "2.0", "id": 1, "method": "ping"])
        #expect(after.status == 404)
    }

    @Test("tools/list outputSchema policy across versions and capture fallback flag")
    func toolsListSchemaPolicy() async throws {
        #expect(MCPToolCatalog.captureScreenEmitsStructuredContent == false)
        let (processor618, sid618) = await makeSessionProcessor(version: "2025-06-18", tool: FakeMCPToolExecutor())
        let tools618 = try await listTools(processor: processor618, session: sid618)
        #expect(tools618.count == 3)
        #expect(Set(tools618.compactMap { $0["name"] as? String }) == Set(MCPToolCatalog.toolNames))
        for item in tools618 {
            let schema = try #require(item["inputSchema"] as? [String: Any])
            #expect(schema["type"] as? String == "object")
            let additional = try #require(schema["additionalProperties"] as? NSNumber)
            #expect(CFGetTypeID(additional as CFTypeRef) == CFBooleanGetTypeID())
            #expect(additional.boolValue == false)
        }
        let byName = Dictionary(uniqueKeysWithValues: tools618.compactMap { pair -> (String, [String: Any])? in
            guard let name = pair["name"] as? String else { return nil }
            return (name, pair)
        })
        #expect(byName["capture_screen"]?["outputSchema"] == nil)
        #expect(byName["list_displays"]?["outputSchema"] != nil)
        #expect(byName["ocr_screen"]?["outputSchema"] != nil)
        let ocrOut = try #require(byName["ocr_screen"]?["outputSchema"] as? [String: Any])
        let ocrProps = try #require(ocrOut["properties"] as? [String: Any])
        #expect(Set(ocrProps.keys) == Set([
            "text", "isEmpty", "truncated", "characterCount", "displayID", "pixelWidth", "pixelHeight"
        ]))
        let flagTools = MCPToolCatalog.toolsList(negotiatedVersion: "2025-06-18", captureEmitsStructured: true)
        #expect(flagTools.first(where: { $0["name"] as? String == "capture_screen" })?["outputSchema"] != nil)
        let flagMarch = MCPToolCatalog.toolsList(negotiatedVersion: "2025-03-26", captureEmitsStructured: true)
        #expect(flagMarch.allSatisfy { $0["outputSchema"] == nil })
        let (processor326, sid326) = await makeSessionProcessor(version: "2025-03-26")
        let tools326 = try await listTools(processor: processor326, session: sid326)
        #expect(tools326.allSatisfy { $0["outputSchema"] == nil })
    }

    private func listTools(processor: MCPRequestProcessor, session: String) async throws -> [[String: Any]] {
        let response = try await post(processor, session: session, object: [
            "jsonrpc": "2.0", "id": 1, "method": "tools/list"
        ])
        return try #require(
            (jsonRPCObject(from: response.body)?["result"] as? [String: Any])?["tools"] as? [[String: Any]]
        )
    }

    @Test("tools/call static failures map to -32602 without execution; business errors use isError result")
    func toolsCallErrorShapes() async throws {
        let tool = FakeMCPToolExecutor()
        let (processor618, sid618) = await makeSessionProcessor(version: "2025-06-18", tool: tool)
        for params in [
            ["name": "no_such_tool"],
            ["name": "capture_screen", "arguments": []] as [String: Any],
            ["name": "capture_screen", "arguments": ["displayID": true]],
            ["name": "capture_screen", "arguments": ["displayID": 0]],
            ["name": "list_displays", "arguments": ["path": "/tmp"]]
        ] as [[String: Any]] {
            let response = try await post(processor618, session: sid618, object: [
                "jsonrpc": "2.0", "id": 77, "method": "tools/call", "params": params
            ])
            #expect(response.status == 200)
            #expect(errorCode(response) == -32602, "Params \(params) expected -32602")
            #expect(jsonRPCObject(from: response.body)?["id"] as? Int == 77)
        }
        let nonDictArgs = try await post(
            processor618,
            session: sid618,
            rawBody: "{\"jsonrpc\":\"2.0\",\"id\":78,\"method\":\"tools/call\",\"params\":[\"name\"]}"
        )
        #expect(errorCode(nonDictArgs) == -32602)
        #expect(tool.callCount == 0)

        let errorData = MCPToolResultFormatting.toolErrorData(code: "screen_busy_test", message: "busy")
        let fakeBusiness = FakeMCPToolExecutor { _, _ in errorData }
        let (processorBiz, sidBiz) = await makeSessionProcessor(tool: fakeBusiness)
        let bizResponse = try await post(processorBiz, session: sidBiz, object: [
            "jsonrpc": "2.0", "id": 8, "method": "tools/call", "params": ["name": "list_displays", "arguments": [:]]
        ])
        let bizResult = try #require(toolResultObject(from: bizResponse.body))
        #expect(jsonRPCObject(from: bizResponse.body)?["error"] == nil)
        let isErrorNumber = try #require(bizResult["isError"] as? NSNumber)
        #expect(CFGetTypeID(isErrorNumber as CFTypeRef) == CFBooleanGetTypeID())
        #expect(isErrorNumber.boolValue == true)
        #expect(bizResult["structuredContent"] == nil)
    }
}

private func assertInvalidInitializeParamsRejected(
    processor: MCPRequestProcessor,
    registry: MCPSessionRegistry
) async throws {
    let countBeforeInvalid = await registry.sessionCount()
    let badParams: [[String: Any]] = [
        ["jsonrpc": "2.0", "id": 1, "method": "initialize"],
        ["jsonrpc": "2.0", "id": 2, "method": "initialize", "params": []],
        ["jsonrpc": "2.0", "id": 3, "method": "initialize", "params": [:]],
        ["jsonrpc": "2.0", "id": 4, "method": "initialize", "params": ["protocolVersion": 123]]
    ]
    for payload in badParams {
        let response = try await post(processor, session: nil, object: payload)
        #expect(response.status == 200)
        #expect(errorCode(response) == -32602)
        #expect(response.headers.allSatisfy { $0.name.lowercased() != "mcp-session-id" })
    }
    #expect(await registry.sessionCount() == countBeforeInvalid)
}
