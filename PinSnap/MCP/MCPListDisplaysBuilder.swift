import CoreGraphics
import Foundation

enum MCPListDisplaysBuilder {
    @MainActor
    static func build(
        dependencies: MCPToolWorkerDependencies,
        negotiatedVersion: String
    ) -> Data {
        let context = dependencies.snapshotProvider.currentContext()
        let permissionGranted = dependencies.permissionProvider.isGranted
        let sessionActive = dependencies.sessionStateProvider.isSessionActive
        let sorted = context.snapshots.sorted { $0.displayID < $1.displayID }
        var items: [[String: Any]] = []
        for snapshot in sorted {
            let quartz = CoordinateConverter.quartzRect(
                fromAppKit: snapshot.frame,
                primaryMaxY: context.primaryMaxY
            )
            let nominalWidth = Int((snapshot.frame.width * snapshot.scale).rounded(.toNearestOrAwayFromZero))
            let nominalHeight = Int((snapshot.frame.height * snapshot.scale).rounded(.toNearestOrAwayFromZero))
            items.append([
                "displayID": NSNumber(value: snapshot.displayID),
                "localSizePoints": [
                    "width": Double(snapshot.frame.width),
                    "height": Double(snapshot.frame.height)
                ],
                "quartzGlobalFramePoints": [
                    "x": Double(quartz.origin.x),
                    "y": Double(quartz.origin.y),
                    "width": Double(quartz.width),
                    "height": Double(quartz.height)
                ],
                "backingScaleFactor": Double(snapshot.scale),
                "nominalPixelWidth": nominalWidth,
                "nominalPixelHeight": nominalHeight
            ])
        }
        let structured: [String: Any] = [
            "screenRecordingGranted": NSNumber(value: permissionGranted),
            "sessionActive": NSNumber(value: sessionActive),
            "coordinateSpace": "display-local-top-left-points",
            "note": "rect uses target display top-left points; quartzGlobalFramePoints uses main-display top-left "
                + "origin; nominalPixel sizes are estimates and actual captured pixel sizes may differ.",
            "displays": items
        ]
        return MCPToolResultFormatting.callToolResultData(
            content: [["type": "text", "text": MCPJSONRPC.compactJSONString(structured)]],
            structuredContent: negotiatedVersion == "2025-06-18" ? structured : nil,
            isError: false
        )
    }
}
