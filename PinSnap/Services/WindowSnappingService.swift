import CoreGraphics
import Foundation

struct WindowSnapshot: Equatable, Sendable {
    let boundsQuartz: CGRect
    let layer: Int
    let alpha: CGFloat
    let ownerPID: pid_t
    let ownerName: String
}

/// 窗口级自动吸附服务：过滤系统/自身/不可见窗口，并将 Quartz 坐标转换为屏幕局部 AppKit point。
enum WindowSnappingService {
    private static let minWindowDimension: CGFloat = 20
    private static let excludedOwnerNames: Set<String> = [
        "Window Server",
        "Dock",
        "Control Center",
        "Notification Center",
        "SystemUIServer"
    ]

    /// 纯过滤与坐标转换函数，方便单元测试验证。
    static func snapCandidates(
        from snapshots: [WindowSnapshot],
        screenFrame: CGRect,
        primaryMaxY: CGFloat,
        excludedPID: pid_t
    ) -> [CGRect] {
        let localBounds = CGRect(origin: .zero, size: screenFrame.size)
        var results: [CGRect] = []

        for snapshot in snapshots {
            guard snapshot.layer == 0, snapshot.alpha > 0, snapshot.ownerPID != excludedPID,
                  !excludedOwnerNames.contains(snapshot.ownerName) else { continue }

            let globalAppKit = CoordinateConverter.appKitRect(
                fromQuartz: snapshot.boundsQuartz,
                primaryMaxY: primaryMaxY
            )
            guard globalAppKit.width >= minWindowDimension, globalAppKit.height >= minWindowDimension else {
                continue
            }
            let localRect = CoordinateConverter.localAppKitRect(fromGlobal: globalAppKit, screenFrame: screenFrame)
            let clipped = localRect.intersection(localBounds)
            guard !clipped.isNull, clipped.width >= minWindowDimension, clipped.height >= minWindowDimension else {
                continue
            }
            results.append(clipped)
        }
        return results
    }

    /// 返回包含鼠标点的最上层窗口候选（WindowServer 返回顺序即为前后顺序）。
    static func hitTestCandidate(at localPoint: CGPoint, in candidates: [CGRect]) -> CGRect? {
        candidates.first { $0.contains(localPoint) }
    }

    /// 采集当前屏幕上所有窗口并过滤出可吸附候选矩形（屏幕局部 AppKit point）。
    static func currentScreenCandidates(
        screenFrame: CGRect,
        primaryMaxY: CGFloat,
        excludedPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> [CGRect] {
        guard let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]
        else {
            return []
        }

        let snapshots: [WindowSnapshot] = infoList.compactMap { entry in
            guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  let ownerPID = entry[kCGWindowOwnerPID as String] as? Int32
            else {
                return nil
            }
            let alpha = (entry[kCGWindowAlpha as String] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 1.0
            let ownerName = (entry[kCGWindowOwnerName as String] as? String) ?? ""
            return WindowSnapshot(
                boundsQuartz: bounds,
                layer: layer,
                alpha: alpha,
                ownerPID: ownerPID,
                ownerName: ownerName
            )
        }

        return snapCandidates(
            from: snapshots,
            screenFrame: screenFrame,
            primaryMaxY: primaryMaxY,
            excludedPID: excludedPID
        )
    }
}
