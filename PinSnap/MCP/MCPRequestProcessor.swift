import Foundation

/// Implements deterministic validation Stages 3–10 (after socket-level Stage 1 and parser Stage 2).
/// Pure orchestration over injected session registry, token box, and tool executor; no sockets or AppKit.
struct MCPRequestProcessor: Sendable {
    let tokenBox: MCPTokenBox
    let sessionRegistry: MCPSessionRegistry
    let toolExecutor: any MCPToolExecuting
    var captureScreenEmitsStructured: Bool = MCPToolCatalog.captureScreenEmitsStructuredContent

    func handle(request: MCPHTTPRequest, boundPort: UInt16) async -> MCPHTTPResponse {
        // Stage 3: Host value allowlist before auth.
        let hostValues = request.headerValues("Host")
        guard hostValues.count == 1,
              MCPAuth.isAllowedHostHeader(hostValues[0], boundPort: boundPort)
        else {
            return MCPHTTPResponse.json(status: 400, bodyObject: ["code": "invalid_host"])
        }
        // Stage 4: Bearer token auth before Origin, path, session, or JSON checks.
        let presented = MCPAuth.parseBearerToken(request.headerValues("Authorization"))
        guard let presented, MCPAuth.constantTimeEquals(tokenBox.current(), presented) else {
            return MCPHTTPResponse.json(
                status: 401,
                bodyObject: ["error": "unauthorized"],
                extraHeaders: [MCPHTTPHeader(name: "WWW-Authenticate", value: "Bearer")]
            )
        }
        // Stage 5: Origin allowlist when present.
        guard MCPAuth.isAllowedOrigin(request.headerValues("Origin"), boundPort: boundPort) else {
            return MCPHTTPResponse.json(status: 403, bodyObject: ["code": "forbidden_origin"])
        }
        // Stage 6: exact path and method routing, never CORS.
        guard request.target == "/mcp" else {
            return MCPHTTPResponse.json(status: 404, bodyObject: ["code": "not_found"])
        }
        guard request.method == "POST" || request.method == "DELETE" else {
            if request.method == "HEAD" {
                return MCPHTTPResponse.empty(status: 405)
            }
            return MCPHTTPResponse.json(status: 405, bodyObject: ["code": "method_not_allowed"])
        }
        if request.method == "DELETE" {
            return await handleDelete(request)
        }
        return await handlePost(request)
    }

    /// Stage 7 rule: if Mcp-Session-Id is absent, lightweight JSON inspection (no side effects) permits the body
    /// to proceed only when its method is the string "initialize"; otherwise missing session returns HTTP 400
    /// (including malformed JSON without a session header). If Mcp-Session-Id is present on non-initialize, the
    /// session must exist (404) and MCP-Protocol-Version must match when present (400). initialize ignores stale
    /// session/version headers. Malformed JSON WITH a valid non-empty session header reaches Stage 8 -> -32700.
    private func handlePost(_ request: MCPHTTPRequest) async -> MCPHTTPResponse {
        let parsedObject: Any?
        do {
            parsedObject = try JSONSerialization.jsonObject(with: request.body, options: [])
        } catch {
            parsedObject = try? JSONSerialization.jsonObject(with: request.body, options: [.allowFragments])
        }
        let isInitializeCandidate = ((parsedObject as? [String: Any])?["method"] as? String) == "initialize"
        var sessionID: String?
        var negotiatedVersion = ""
        if !isInitializeCandidate {
            let validated = await validateSessionHeaders(request)
            guard let session = validated.session else {
                return validated.error ?? MCPHTTPResponse.json(status: 400, bodyObject: ["code": "missing_session_id"])
            }
            sessionID = session.id
            negotiatedVersion = session.negotiatedVersion
        }
        return await dispatchMessage(
            body: request.body,
            sessionID: sessionID,
            negotiatedVersion: negotiatedVersion
        )
    }

    private func dispatchMessage(
        body: Data,
        sessionID: String?,
        negotiatedVersion: String
    ) async -> MCPHTTPResponse {
        // body is re-decoded locally so no non-Sendable Any crosses an actor/async boundary.
        // allowFragments lets valid JSON scalars reach envelope validation (-32600) rather than parse error (-32700).
        guard let object = try? JSONSerialization.jsonObject(with: body, options: [.allowFragments]) else {
            return jsonRPCError(nil, code: MCPJSONRPC.parseErrorCode, message: "Parse error")
        }
        switch MCPJSONRPC.classify(object: object) {
        case .parseError:
            return jsonRPCError(nil, code: MCPJSONRPC.parseErrorCode, message: "Parse error")
        case .invalidRequest:
            return jsonRPCError(nil, code: MCPJSONRPC.invalidRequestCode, message: "Invalid Request")
        case .responseOnly:
            return MCPHTTPResponse.empty(status: 202)
        case let .notification(method, params):
            if let sessionID, let cancelID = extractCancelID(method: method, params: params) {
                await sessionRegistry.cancelTask(for: SessionRequestKey(
                    sessionID: sessionID,
                    requestID: cancelID
                ))
            }
            return MCPHTTPResponse.empty(status: 202)
        case let .request(method, params, id):
            let paramsData = MCPJSONRPC.serializeJSONValue(params)
            return await dispatchMethod(
                method: method,
                paramsData: paramsData,
                id: id,
                sessionID: sessionID,
                negotiatedVersion: negotiatedVersion
            )
        }
    }

    private func extractCancelID(method: String, params: Any?) -> JSONRPCRequestID? {
        guard method == "notifications/cancelled",
              let paramsDict = params as? [String: Any]
        else { return nil }
        return JSONRPCRequestID(strict: paramsDict["requestId"])
    }

    private struct ValidatedSession {
        let id: String
        let negotiatedVersion: String
    }

    private func validateSessionHeaders(
        _ request: MCPHTTPRequest
    ) async -> (session: ValidatedSession?, error: MCPHTTPResponse?) {
        guard let sid = singleNonEmptyHeader(request, name: "Mcp-Session-Id") else {
            return (nil, MCPHTTPResponse.json(status: 400, bodyObject: ["code": "missing_session_id"]))
        }
        guard let info = await sessionRegistry.validateSession(sid) else {
            return (nil, MCPHTTPResponse.json(status: 404, bodyObject: ["code": "unknown_session"]))
        }
        let versionHeaders = request.headerValues("MCP-Protocol-Version")
        guard versionHeaders.count <= 1,
              versionHeaders.first.map({ $0 == info.negotiatedVersion }) ?? true
        else {
            return (
                nil,
                MCPHTTPResponse.json(status: 400, bodyObject: ["code": "protocol_version_mismatch"])
            )
        }
        return (ValidatedSession(id: sid, negotiatedVersion: info.negotiatedVersion), nil)
    }

    private func handleDelete(_ request: MCPHTTPRequest) async -> MCPHTTPResponse {
        let validated = await validateSessionHeaders(request)
        guard let session = validated.session else {
            return validated.error ?? MCPHTTPResponse.json(status: 400, bodyObject: ["code": "missing_session_id"])
        }
        _ = await sessionRegistry.terminateSession(session.id)
        return MCPHTTPResponse.empty(status: 204)
    }

    private func dispatchMethod(
        method: String,
        paramsData: Data,
        id: JSONRPCRequestID,
        sessionID: String?,
        negotiatedVersion: String
    ) async -> MCPHTTPResponse {
        switch method {
        case "initialize":
            guard let paramsDict = decodeParamsDict(paramsData),
                  let requested = paramsDict["protocolVersion"] as? String
            else {
                return jsonRPCError(id, code: MCPJSONRPC.invalidParamsCode, message: "Invalid params")
            }
            return await createInitializedSession(requestedVersion: requested, id: id)
        case "ping":
            return jsonRPCResult(id, result: [:], sessionID: sessionID)
        case "tools/list":
            let tools = MCPToolCatalog.toolsList(
                negotiatedVersion: negotiatedVersion,
                captureEmitsStructured: captureScreenEmitsStructured
            )
            return jsonRPCResult(id, result: ["tools": tools], sessionID: sessionID)
        case "tools/call":
            guard let sessionID else {
                return jsonRPCError(id, code: MCPJSONRPC.invalidParamsCode, message: "Invalid params")
            }
            return await handleToolsCall(
                paramsData: paramsData,
                id: id,
                sessionID: sessionID,
                negotiatedVersion: negotiatedVersion
            )
        default:
            return jsonRPCError(id, code: MCPJSONRPC.methodNotFoundCode, message: "Method not found")
        }
    }

    private func createInitializedSession(requestedVersion: String, id: JSONRPCRequestID) async -> MCPHTTPResponse {
        let negotiated = MCPJSONRPC.negotiateVersion(requestedVersion)
        guard let info = await sessionRegistry.createSession(negotiatedVersion: negotiated) else {
            return MCPHTTPResponse.json(
                status: 503,
                bodyObject: [
                    "code": "too_many_sessions",
                    "message": "Maximum of 64 sessions reached. Terminate unused sessions."
                ]
            )
        }
        let result: [String: Any] = [
            "protocolVersion": negotiated,
            "capabilities": ["tools": ["listChanged": NSNumber(value: false)]],
            "serverInfo": ["name": "PinSnap", "version": MCPJSONRPC.serverVersion()],
            "instructions": "Region rect coordinates use display-local top-left points on a single display. "
                + "Tools require Screen Recording permission, never read or write the clipboard, and never write files."
        ]
        let headers = [MCPHTTPHeader(name: "Mcp-Session-Id", value: info.id)]
        return MCPHTTPResponse(
            status: 200,
            body: MCPJSONRPC.successData(id: id, result: result),
            extraHeaders: headers
        )
    }

    private func handleToolsCall(
        paramsData: Data,
        id: JSONRPCRequestID,
        sessionID: String,
        negotiatedVersion: String
    ) async -> MCPHTTPResponse {
        guard let paramsDict = decodeParamsDict(paramsData),
              let name = paramsDict["name"] as? String
        else {
            return jsonRPCError(id, code: MCPJSONRPC.invalidParamsCode, message: "Invalid params")
        }
        var arguments: [String: Any] = [:]
        if let argumentsValue = paramsDict["arguments"] {
            guard let dict = argumentsValue as? [String: Any] else {
                return jsonRPCError(id, code: MCPJSONRPC.invalidParamsCode, message: "Invalid params")
            }
            arguments = dict
        }
        guard let input = try? MCPToolInputValidator.validate(toolName: name, arguments: arguments) else {
            return jsonRPCError(id, code: MCPJSONRPC.invalidParamsCode, message: "Invalid params")
        }
        let key = SessionRequestKey(sessionID: sessionID, requestID: id)
        let executor = toolExecutor
        let start = await sessionRegistry.startRegistered(key: key) {
            let resultData = await executor.callTool(input: input, negotiatedVersion: negotiatedVersion)
            return MCPHTTPResponse(
                status: 200,
                body: MCPJSONRPC.responseData(fromResultData: resultData, id: id)
            )
        }
        switch start {
        case let .started(task):
            return await task.value
        case .duplicate:
            return MCPHTTPResponse.json(
                status: 409,
                bodyObject: ["code": "duplicate_request_id"]
            )
        }
    }

    private func decodeParamsDict(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data, options: [.allowFragments])) as? [String: Any]
    }

    private func singleNonEmptyHeader(_ request: MCPHTTPRequest, name: String) -> String? {
        let values = request.headerValues(name)
        guard values.count == 1, let value = values.first, !value.isEmpty else { return nil }
        return value
    }

    private func jsonRPCResult(
        _ id: JSONRPCRequestID,
        result: Any,
        sessionID: String?
    ) -> MCPHTTPResponse {
        let headers = sessionID.map { [MCPHTTPHeader(name: "Mcp-Session-Id", value: $0)] } ?? []
        return MCPHTTPResponse(
            status: 200,
            body: MCPJSONRPC.successData(id: id, result: result),
            extraHeaders: headers
        )
    }

    private func jsonRPCError(
        _ id: JSONRPCRequestID?,
        code: Int,
        message: String
    ) -> MCPHTTPResponse {
        MCPHTTPResponse(
            status: 200,
            body: MCPJSONRPC.errorData(id: id, code: code, message: message)
        )
    }
}
