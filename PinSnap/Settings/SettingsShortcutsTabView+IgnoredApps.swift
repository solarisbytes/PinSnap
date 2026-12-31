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
            empty.textColor = .secondaryLabelColor
            ignoredAppsCard.addRow(empty, insetVertical: 12)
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
        ignoredAppsCard.addRow(addButton, insetLeading: 14, insetTrailing: 12, insetVertical: 0)
    }

    private func makeIgnoredAppRow(bundleID: String) -> NSView {
        let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        let bundle = appURL.flatMap { Bundle(url: $0) }
        let displayName = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? bundleID
        let displayID = bundle?.bundleIdentifier ?? bundleID
        let lead = UIComponentFactory.row(
            [makeAppIcon(appURL: appURL, displayName: displayName), makeAppInfo(name: displayName, id: displayID)],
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
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 30)
        ])
        return row
    }

    private func makeAppIcon(appURL: URL?, displayName: String) -> NSImageView {
        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        if let appURL {
            iconView.image = NSWorkspace.shared.icon(forFile: appURL.path)
        } else {
            iconView.image = NSImage(systemSymbolName: "app.fill", accessibilityDescription: displayName)
            iconView.contentTintColor = .secondaryLabelColor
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
        nameLabel.textColor = .labelColor
        nameLabel.lineBreakMode = .byTruncatingTail
        let idLabel = NSTextField(labelWithString: id)
        idLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        idLabel.textColor = .secondaryLabelColor
        idLabel.lineBreakMode = .byTruncatingTail
        let info = NSStackView(views: [nameLabel, idLabel])
        info.orientation = .vertical
        info.alignment = .leading
        info.spacing = 1
        return info
    }

    private func makeRemoveAppButton(bundleID: String, displayName: String) -> NSButton {
        let button = NSButton(frame: .zero)
        button.isBordered = false
        button.setButtonType(.momentaryChange)
        button.imagePosition = .imageOnly
        button.image = NSImage(systemSymbolName: "minus", accessibilityDescription: nil)
        button.symbolConfiguration = .init(pointSize: 11, weight: .medium)
        button.contentTintColor = .tertiaryLabelColor
        button.target = self
        button.action = #selector(removeIgnoredAppClicked(_:))
        button.identifier = NSUserInterfaceItemIdentifier(bundleID)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 24),
            button.heightAnchor.constraint(equalToConstant: 24)
        ])
        let label = L10n.format("settings.shortcuts.removeApp", displayName)
        button.toolTip = label
        button.setAccessibilityLabel(label)
        return button
    }

    private func makeAddAppButton() -> NSButton {
        let title = L10n.tr("settings.shortcuts.addApp")
        let button = NSButton(title: title, target: self, action: #selector(addIgnoredAppClicked))
        button.isBordered = false
        button.setButtonType(.momentaryChange)
        button.alignment = .left
        button.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        button.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        button.imagePosition = .imageLeading
        button.contentTintColor = .linkColor
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.linkColor
            ]
        )
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(equalToConstant: 40).isActive = true
        button.setAccessibilityLabel(title)
        return button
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

    @objc
    func removeIgnoredAppClicked(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue else { return }
        let normalized = raw.lowercased()
        ignoredApps.removeAll { $0 == normalized }
        renderIgnoredApps()
        onIgnoredBundleIDsChanged?(ignoredApps)
    }
}
