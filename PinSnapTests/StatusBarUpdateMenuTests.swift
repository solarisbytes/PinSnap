import AppKit
@testable import PinSnap
import Testing

@MainActor
struct StatusBarUpdateMenuTests {
    @Test("Version label normalization strips extra v prefixes and whitespace and falls back to v0.0.0 for empty input")
    func normalizedVersionLabelHandlesPrefixesAndEmptyInput() {
        #expect(StatusBarController.normalizedVersionLabel("0.1.1") == "v0.1.1")
        #expect(StatusBarController.normalizedVersionLabel("v0.2.0") == "v0.2.0")
        #expect(StatusBarController.normalizedVersionLabel(" VV1.0.0-beta.1 ") == "v1.0.0-beta.1")
        #expect(StatusBarController.normalizedVersionLabel("   ") == "v0.0.0")
    }

    @Test("Menu version and update titles and tray tooltip format without update tooltip state")
    func menuTitlesAndTooltipFormat() {
        #expect(
            StatusBarController.versionMenuTitle(currentVersion: "0.1.1", availableUpdateVersion: nil)
                == L10n.format("status.version.current", "v0.1.1")
        )
        #expect(
            StatusBarController.versionMenuTitle(currentVersion: "0.1.1", availableUpdateVersion: "v0.2.0")
                == L10n.format("status.version.currentWithUpdate", "v0.1.1", "v0.2.0")
        )
        #expect(
            StatusBarController.updateAvailableMenuTitle(version: "0.2.0")
                == L10n.format("status.updateAvailableTitle", "v0.2.0")
        )
        #expect(
            StatusBarController.statusToolTip(currentVersion: "0.1.1")
                == L10n.format("app.tooltip.base", "v0.1.1")
        )
    }

    @Test("Update availability and appearance changes never replace the tray icon or tooltip with update text")
    func updateAvailabilityKeepsTrayIconStaticAndUpdatesMenu() async throws {
        let controller = StatusBarController()
        var availableVersion: String?
        controller.stateProvider = {
            StatusMenuState(
                shortcuts: [:],
                permissionGranted: true,
                hasActiveSession: false,
                currentVersion: "0.1.1",
                availableUpdateVersion: availableVersion
            )
        }

        controller.refreshMenu()
        let menuItems = try #require(controller.statusItem.menu?.items)
        let aboutItem = try #require(
            menuItems.first { $0.title == StatusBarController.aboutMenuTitle(currentVersion: "0.1.1") }
        )
        let aboutSubmenu = try #require(aboutItem.submenu)
        let originalIcon = try #require(controller.statusItem.button?.image)
        expectStaticTrayIcon(controller, icon: originalIcon)
        let baseVersionTitle = L10n.format("status.version.current", "v0.1.1")
        #expect(aboutSubmenu.items.contains { $0.title == baseVersionTitle })
        let updateTitle = StatusBarController.updateAvailableMenuTitle(version: "0.2.0")
        #expect(!menuItems.contains { !$0.isHidden && $0.title == updateTitle })

        availableVersion = "0.2.0"
        for _ in 0 ..< 3 {
            controller.refreshMenu()
        }
        if let button = controller.statusItem.button {
            let originalAppearance = button.appearance
            defer { button.appearance = originalAppearance }
            button.appearance = NSAppearance(named: .darkAqua)
            controller.refreshMenu()
            button.appearance = NSAppearance(named: .aqua)
            controller.refreshMenu()
        }
        await Task.yield()

        expectStaticTrayIcon(controller, icon: originalIcon)
        #expect(controller.baseToolTip == L10n.format("app.tooltip.base", "v0.1.1"))
        let updatedVersionTitle = L10n.format("status.version.currentWithUpdate", "v0.1.1", "v0.2.0")
        #expect(aboutSubmenu.items.contains { $0.title == updatedVersionTitle })
        let updateItem = try #require(menuItems.first { $0.title == updateTitle })
        #expect(!updateItem.isHidden)
        #expect(updateItem.attributedTitle?.attribute(NSAttributedString.Key.font, at: 0, effectiveRange: nil) != nil)

        availableVersion = nil
        controller.refreshMenu()
        #expect(updateItem.isHidden)

        availableVersion = "0.3.0"
        controller.refreshMenu()
        let nextUpdateTitle = StatusBarController.updateAvailableMenuTitle(version: "0.3.0")
        #expect(menuItems.contains { !$0.isHidden && $0.title == nextUpdateTitle })
        expectStaticTrayIcon(controller, icon: originalIcon)
    }

    @Test("Pin and permission actions stay reachable through grouped submenus")
    func groupedSubmenusDispatch() throws {
        let controller = StatusBarController()
        defer { NSStatusBar.system.removeStatusItem(controller.statusItem) }
        var permissionGranted = false
        controller.stateProvider = {
            StatusMenuState(
                shortcuts: [:],
                permissionGranted: permissionGranted,
                hasActiveSession: false,
                pinCount: 2,
                currentVersion: "0.7.0"
            )
        }
        controller.refreshMenu()
        let menu = try #require(controller.statusItem.menu)

        let pinsItem = try #require(menu.items.first { $0.title == L10n.format("menu.pins.count", 2) })
        let pinsSubmenu = try #require(pinsItem.submenu)
        let closeAll = try #require(
            pinsSubmenu.items.first { $0.title == L10n.format("menu.pins.closeAll.count", 2) }
        )
        var closeCalls = 0
        controller.onCloseAllPins = { closeCalls += 1 }
        if let action = closeAll.action {
            #expect(NSApp.sendAction(action, to: closeAll.target, from: closeAll))
        }
        #expect(closeCalls == 1)

        let warningItem = try #require(
            menu.items.first { !$0.isHidden && $0.title == L10n.tr("menu.permission.denied") }
        )
        let warningSubmenu = try #require(warningItem.submenu)
        let warningOpenSettings = try #require(
            warningSubmenu.items.first { $0.title == L10n.tr("menu.permission.openSettings") }
        )
        let warningRecheck = try #require(
            warningSubmenu.items.first { $0.title == L10n.tr("menu.permission.recheck") }
        )

        let aboutItem = try #require(
            menu.items.first { $0.title == StatusBarController.aboutMenuTitle(currentVersion: "0.7.0") }
        )
        let aboutSubmenu = try #require(aboutItem.submenu)
        let aboutOpenSettings = try #require(
            aboutSubmenu.items.first { $0.title == L10n.tr("menu.permission.openSettings") }
        )
        let aboutRecheck = try #require(
            aboutSubmenu.items.first { $0.title == L10n.tr("menu.permission.recheck") }
        )
        #expect(warningOpenSettings !== aboutOpenSettings)
        #expect(warningRecheck !== aboutRecheck)

        var openCalls = 0
        var recheckCalls = 0
        controller.onOpenPermissionSettings = { openCalls += 1 }
        controller.onCheckPermission = { recheckCalls += 1 }
        for item in [warningOpenSettings, aboutOpenSettings] {
            let action = try #require(item.action)
            #expect(NSApp.sendAction(action, to: item.target, from: item))
        }
        for item in [warningRecheck, aboutRecheck] {
            let action = try #require(item.action)
            #expect(NSApp.sendAction(action, to: item.target, from: item))
        }
        #expect(openCalls == 2 && recheckCalls == 2)

        permissionGranted = true
        controller.refreshMenu()
        #expect(warningItem.isHidden)
        #expect(aboutSubmenu.items.contains { $0.title == L10n.tr("menu.permission.granted") })
    }

    private func expectStaticTrayIcon(_ controller: StatusBarController, icon: NSImage) {
        #expect(controller.statusItem.button?.image === icon)
        #expect(controller.statusItem.button?.image?.isTemplate == true)
        #expect(controller.statusItem.button?.image?.accessibilityDescription == "PinSnap")
        #expect(controller.statusItem.button?.toolTip == controller.baseToolTip)
    }
}
