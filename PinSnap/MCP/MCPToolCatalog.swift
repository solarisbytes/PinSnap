import Foundation

/// Static tool catalog and JSON Schema contracts for the three P1 tools.
enum MCPToolCatalog {
    static let toolNames = ["list_displays", "capture_screen", "ocr_screen"]

    /// M0-unverified conservative default: omit outputSchema/structuredContent for capture_screen on all sessions
    /// so clients preferring structuredContent never drop the image block.
    static let captureScreenEmitsStructuredContent = false

    static var regionSchema: [String: Any] { [
        "type": "object",
        "additionalProperties": false,
        "required": ["x", "y", "width", "height"],
        "properties": [
            "x": ["type": "number", "minimum": 0, "maximum": 32768],
            "y": ["type": "number", "minimum": 0, "maximum": 32768],
            "width": ["type": "number", "minimum": 1, "maximum": 32768],
            "height": ["type": "number", "minimum": 1, "maximum": 32768]
        ]
    ] }

    static var displayIDSchema: [String: Any] { [
        "type": "integer",
        "minimum": 1,
        "maximum": 4_294_967_295
    ] }

    static func toolsList(
        negotiatedVersion: String,
        captureEmitsStructured: Bool = captureScreenEmitsStructuredContent
    ) -> [[String: Any]] {
        let includeStructured = negotiatedVersion == "2025-06-18"
        return [
            listDisplaysTool(includeOutput: includeStructured),
            captureTool(includeOutput: includeStructured && captureEmitsStructured),
            ocrTool(includeOutput: includeStructured)
        ]
    }

    private static func captureTool(includeOutput: Bool) -> [String: Any] {
        var tool: [String: Any] = [
            "name": "capture_screen",
            "description": captureDescription,
            "inputSchema": [
                "type": "object",
                "additionalProperties": false,
                "required": ["displayID"],
                "properties": [
                    "displayID": displayIDSchema,
                    "rect": regionSchema,
                    "format": ["type": "string", "enum": ["png", "jpeg"]],
                    "maxLongEdge": ["type": "integer", "minimum": 256, "maximum": 4096, "default": 2048],
                    "jpegQuality": ["type": "number", "minimum": 0.3, "maximum": 1.0]
                ]
            ]
        ]
        if includeOutput { tool["outputSchema"] = captureOutputSchema }
        return tool
    }

    private static func listDisplaysTool(includeOutput: Bool) -> [String: Any] {
        var tool: [String: Any] = [
            "name": "list_displays",
            "description": listDisplaysDescription,
            "inputSchema": [
                "type": "object",
                "additionalProperties": false,
                "properties": [:]
            ]
        ]
        if includeOutput { tool["outputSchema"] = listDisplaysOutputSchema }
        return tool
    }

    private static func ocrTool(includeOutput: Bool) -> [String: Any] {
        var tool: [String: Any] = [
            "name": "ocr_screen",
            "description": ocrDescription,
            "inputSchema": [
                "type": "object",
                "additionalProperties": false,
                "required": ["displayID"],
                "properties": [
                    "displayID": displayIDSchema,
                    "rect": regionSchema
                ]
            ]
        ]
        if includeOutput { tool["outputSchema"] = ocrOutputSchema }
        return tool
    }

    private static let listDisplaysDescription = """
    List connected displays sorted by displayID. Read-only geometry, SDR metadata only (no pixel capture); \
    works without Screen Recording permission and while session is locked (sessionActive reports lock state). \
    Coordinate spaces: rect arguments use display-local top-left points; quartzGlobalFramePoints uses main-display \
    top-left origin. nominalPixel sizes are estimates. Never touches clipboard or disk.
    """

    private static let captureDescription = """
    Capture a full display or display-local top-left point rect (displayID required, rect optional) as SDR PNG/JPEG. \
    Requires Screen Recording permission and active unlocked session; PinSnap windows/pins are excluded. Never \
    writes clipboard or files. On success content has an image block plus a JSON metadata text block.
    """

    private static let ocrDescription = """
    Run local on-device OCR on a full display or display-local top-left point rect at full SDR resolution. \
    Requires Screen Recording permission and active unlocked session. Never writes clipboard or files. \
    On 2025-06-18 structuredContent and outputSchema describe success results only (including empty text).
    """

    private static var pointSizeSchema: [String: Any] { [
        "type": "object",
        "additionalProperties": false,
        "required": ["width", "height"],
        "properties": ["width": ["type": "number"], "height": ["type": "number"]]
    ] }

    private static var quartzRectSchema: [String: Any] { [
        "type": "object",
        "additionalProperties": false,
        "required": ["x", "y", "width", "height"],
        "properties": [
            "x": ["type": "number"], "y": ["type": "number"],
            "width": ["type": "number"], "height": ["type": "number"]
        ]
    ] }

    static var listDisplaysOutputSchema: [String: Any] { [
        "type": "object",
        "additionalProperties": false,
        "required": [
            "screenRecordingGranted", "sessionActive", "coordinateSpace", "note", "displays"
        ],
        "properties": [
            "screenRecordingGranted": ["type": "boolean"],
            "sessionActive": ["type": "boolean"],
            "coordinateSpace": ["type": "string"],
            "note": ["type": "string"],
            "displays": [
                "type": "array",
                "items": [
                    "type": "object",
                    "additionalProperties": false,
                    "required": [
                        "displayID", "localSizePoints", "quartzGlobalFramePoints",
                        "backingScaleFactor", "nominalPixelWidth", "nominalPixelHeight"
                    ],
                    "properties": [
                        "displayID": displayIDSchema,
                        "localSizePoints": pointSizeSchema,
                        "quartzGlobalFramePoints": quartzRectSchema,
                        "backingScaleFactor": ["type": "number"],
                        "nominalPixelWidth": ["type": "integer"],
                        "nominalPixelHeight": ["type": "integer"]
                    ] as [String: Any]
                ]
            ] as [String: Any]
        ]
    ] }

    static var captureOutputSchema: [String: Any] { [
        "type": "object",
        "additionalProperties": false,
        "required": [
            "displayID", "format", "mimeType", "sourcePixelWidth", "sourcePixelHeight",
            "pixelWidth", "pixelHeight", "byteCount", "regionPoints"
        ],
        "properties": [
            "displayID": displayIDSchema,
            "format": ["type": "string", "enum": ["png", "jpeg"]],
            "mimeType": ["type": "string"],
            "sourcePixelWidth": ["type": "integer"],
            "sourcePixelHeight": ["type": "integer"],
            "pixelWidth": ["type": "integer"],
            "pixelHeight": ["type": "integer"],
            "byteCount": ["type": "integer"],
            "regionPoints": regionSchema
        ]
    ] }

    static var ocrOutputSchema: [String: Any] { [
        "type": "object",
        "additionalProperties": false,
        "required": [
            "text", "isEmpty", "truncated", "characterCount",
            "displayID", "pixelWidth", "pixelHeight"
        ],
        "properties": [
            "text": ["type": "string"],
            "isEmpty": ["type": "boolean"],
            "truncated": ["type": "boolean"],
            "characterCount": ["type": "integer"],
            "displayID": ["type": "integer"],
            "pixelWidth": ["type": "integer"],
            "pixelHeight": ["type": "integer"]
        ]
    ] }
}
