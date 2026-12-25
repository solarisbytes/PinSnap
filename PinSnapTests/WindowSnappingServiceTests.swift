import CoreGraphics
@testable import PinSnap
import Testing

struct WindowSnappingServiceTests {
    @Test(
        "Filters own PID, non-layer-0, transparent, too-small, and system windows and converts Quartz to local AppKit"
    )
    func filtersAndConvertsSnapshots() {
        let screenFrame = CGRect(x: -1000, y: 0, width: 1000, height: 800)
        let primaryMaxY: CGFloat = 1080
        let ownPID: pid_t = 4242
        let baseBounds = CGRect(x: -900, y: 380, width: 400, height: 300)

        let snapshots: [WindowSnapshot] = [
            .init(boundsQuartz: baseBounds, layer: 0, alpha: 1.0, ownerPID: ownPID, ownerName: "PinSnap"),
            .init(boundsQuartz: baseBounds, layer: 0, alpha: 1.0, ownerPID: 101, ownerName: "Dock"),
            .init(boundsQuartz: baseBounds, layer: 0, alpha: 0, ownerPID: 102, ownerName: "Finder"),
            .init(boundsQuartz: baseBounds, layer: 25, alpha: 1.0, ownerPID: 103, ownerName: "MenuBar"),
            .init(
                boundsQuartz: CGRect(x: -900, y: 380, width: 10, height: 10),
                layer: 0,
                alpha: 1.0,
                ownerPID: 104,
                ownerName: "Helper"
            ),
            .init(boundsQuartz: baseBounds, layer: 0, alpha: 1.0, ownerPID: 100, ownerName: "Safari")
        ]

        let candidates = WindowSnappingService.snapCandidates(
            from: snapshots,
            screenFrame: screenFrame,
            primaryMaxY: primaryMaxY,
            excludedPID: ownPID
        )

        #expect(candidates.count == 1)
        // Quartz origin y=380, h=300 => appKit maxY=700, minY=400.
        #expect(candidates[0] == CGRect(x: 100, y: 400, width: 400, height: 300))
    }
}
