import Foundation

/// Explicit user-click-only Copy MCP Client Config action. Keeps the clipboard writer as an injected seam
/// so unit tests never touch the system pasteboard and prove tools never invoke it.
struct MCPCopyConfigAction {
    let makeSnippet: () async throws -> String
    let writeClipboard: @MainActor (String) -> Void

    @MainActor
    func perform() async -> Bool {
        guard let snippet = try? await makeSnippet(), !snippet.isEmpty else { return false }
        writeClipboard(snippet)
        return true
    }
}
