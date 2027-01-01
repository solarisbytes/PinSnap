import Cocoa
import UniformTypeIdentifiers

@MainActor
extension SettingsShortcutsTabView {
    private func addIgnoredBundleIdentifiers(_ identifiers: [String]) {
        let merged = ShortcutStore.normalizeBundleIdentifiers(ignoredApps + identifiers)
        guard merged != ignoredApps else { return }
        ignoredApps = merged
        renderIgnoredApps()
        onIgnoredBundleIDsChanged?(ignoredApps)
    }

    func buildIgnoredAppsSection() -> NSStackView {
        let section = NSStackView()
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 7
        section.translatesAutoresizingMaskIntoConstraints = false
        SettingsFormSupport.addFullWidth(
            SettingsFormSupport.sectionHeader(L10n.tr("settings.section.ignoredApps")),
            to: section
        )
        let description = SettingsFormSupport.makeSectionDescription(L10n.tr("settings.capturePin.ignoredBundleIDs"))
        SettingsFormSupport.addFullWidth(description, to: section)
        SettingsFormSupport.addFullWidth(ignoredAppsCard, to: section)
        renderIgnoredApps()
        return section
    }

    func renderIgnoredApps() {
        ignoredAppsCard.resetRows()
        if ignoredApps.isEmpty {
            let empty = NSTextField(labelWithString: L10n.tr("settings.shortcuts.noApps"))
            empty.font = .systemFont(ofSize: 12)
            empty.textColor = SettingsPalette.secondary
            ignoredAppsCard.addRow(empty, insetVertical: 14, minimumHeight: nil)
        } else {
            for bundleID in ignoredApps {
                ignoredAppsCard.addRow(
                    makeIgnoredAppRow(bundleID: bundleID),
                    insetLeading: 14,
                    insetTrailing: 12,
                    insetVertical: 8
                )
            }
        }
        let addButton = makeAddAppButton()
        ignoredAppsCard.addRow(
            addButton,
            insetLeading: 14,
            insetTrailing: 14,
            insetVertical: 0,
            minimumHeight: nil
        )
    }

    private func makeIgnoredAppRow(bundleID: String) -> NSView {
        let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        let bundle = appURL.flatMap { Bundle(url: $0) }
        let displayName = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? bundleID
        let displayID = bundle?.bundleIdentifier ?? bundleID
        let lead = UIComponentFactory.row(
            [
                makeAppIcon(appURL: appURL, displayName: displayName, bundleID: displayID),
                makeAppInfo(name: displayName, id: displayID)
            ],
            spacing: 10
        )
        lead.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let removeButton = makeRemoveAppButton(bundleID: bundleID, displayName: displayName)
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        lead.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(lead)
        row.addSubview(removeButton)
        NSLayoutConstraint.activate([
            lead.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            lead.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            lead.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor),
            lead.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor),
            lead.trailingAnchor.constraint(lessThanOrEqualTo: removeButton.leadingAnchor, constant: -10),
            removeButton.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            removeButton.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 28)
        ])
        return row
    }

    private func makeAppIcon(appURL: URL?, displayName: String, bundleID: String) -> NSImageView {
        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 7
        iconView.layer?.masksToBounds = true
        if let appURL {
            iconView.image = NSWorkspace.shared.icon(forFile: appURL.path)
        } else {
            let base = bundleID.split(separator: ".").last.map(String.init) ?? displayName
            let letter = base.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "A"
            iconView.image = Self.makeAppPlaceholderIcon(letter: letter, bundleID: bundleID)
        }
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 28),
            iconView.heightAnchor.constraint(equalToConstant: 28)
        ])
        return iconView
    }

    private func makeAppInfo(name: String, id: String) -> NSStackView {
        let nameLabel = NSTextField(labelWithString: name)
        nameLabel.font = .systemFont(ofSize: 13)
        nameLabel.textColor = SettingsPalette.label
        nameLabel.lineBreakMode = .byTruncatingTail
        let idLabel = NSTextField(labelWithString: id)
        idLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        idLabel.textColor = SettingsPalette.secondary
        idLabel.lineBreakMode = .byTruncatingTail
        let info = NSStackView(views: [nameLabel, idLabel])
        info.orientation = .vertical
        info.alignment = .leading
        info.spacing = 1
        return info
    }

    private func makeRemoveAppButton(bundleID: String, displayName: String) -> NSButton {
        let label = L10n.format("settings.shortcuts.removeApp", displayName)
        let button = SettingsIconButton(
            symbolName: "minus",
            pointSize: 11,
            weight: .medium,
            size: 24,
            accessibilityLabel: label,
            target: self,
            action: #selector(removeIgnoredAppClicked(_:))
        )
        button.identifier = NSUserInterfaceItemIdentifier(bundleID)
        return button
    }

    private func makeAddAppButton() -> NSButton {
        let title = L10n.tr("settings.shortcuts.addApp")
        return SettingsAddAppButton(title: title, target: self, action: #selector(addIgnoredAppClicked))
    }

    @objc
    func addIgnoredAppClicked() {
        let urls: [URL]
        if let appPicker {
            urls = appPicker()
        } else {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.applicationBundle]
            panel.allowsMultipleSelection = true
            panel.canChooseDirectories = false
            panel.canChooseFiles = true
            panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
            panel.prompt = L10n.tr("settings.shortcuts.chooseAppPrompt")
            panel.title = L10n.tr("settings.shortcuts.chooseAppTitle")
            urls = panel.runModal() == .OK ? panel.urls : []
        }
        let identifiers = urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
        addIgnoredBundleIdentifiers(identifiers)
    }

    private static func makeAppPlaceholderIcon(letter: String, bundleID: String) -> NSImage {
        let palette: [NSColor] = [.systemBlue, .systemPurple, .systemOrange, .systemYellow, .systemGreen, .systemGray]
        let hash = bundleID.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF }
        let color = palette[hash % palette.count]
        return NSImage(size: NSSize(width: 28, height: 28), flipped: true) { _ in
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 28, height: 28), xRadius: 7, yRadius: 7).fill()
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
            let size = (letter as NSString).size(withAttributes: attributes)
            (letter as NSString).draw(
                at: NSPoint(x: (28 - size.width) / 2, y: (28 - size.height) / 2),
                withAttributes: attributes
            )
            return true
        }
    }

    @objc
    func removeIgnoredAppClicked(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue else { return }
        let normalized = raw.lowercased()
        ignoredApps.removeAll { $0 == normalized }
        renderIgnoredApps()
        onIgnoredBundleIDsChanged?(ignoredApps)
    }
}
