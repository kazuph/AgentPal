import AppKit
import Foundation
import ServiceManagement
import SQLite3
import AgentPalCore
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var overlayController: OverlayController?
    private var appServerManager: AppServerManager?
    private var latestCodexUsageSnapshot: CodexUsageSnapshot?
    private var latestClaudeUsageSnapshot: ClaudeUsageSnapshot?
    private var latestAntigravityUsage: AntigravityUsageReader.Result = .notConfigured
    private var latestOpenCodeGoUsage: OpenCodeGoUsageReader.Result = .notConfigured

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard SingleInstanceGuard.shouldContinueLaunching() else {
            DebugLog.write("app exiting because another instance is already running")
            NSApp.terminate(nil)
            return
        }
        // Regular policy so AgentPal shows up in the Dock and the Cmd+Tab app
        // switcher; selecting it there raises the overlay.
        NSApp.setActivationPolicy(.regular)
        configureMainMenu()
        try? AppSupport.ensureSupportDirectory()
        DebugLog.write("app launched")

        let overlayController = OverlayController()
        self.overlayController = overlayController
        overlayController.onUsageChanged = { [weak self] codexSnapshot, claudeSnapshot, antigravity, openCodeGo in
            self?.latestCodexUsageSnapshot = codexSnapshot
            self?.latestClaudeUsageSnapshot = claudeSnapshot
            self?.latestAntigravityUsage = antigravity
            self?.latestOpenCodeGoUsage = openCodeGo
            self?.rebuildStatusMenu()
        }
        overlayController.show()

        if ProcessInfo.processInfo.environment["AGENTPAL_ENABLE_APP_SERVER"] == "1" {
            let appServerManager = AppServerManager()
            self.appServerManager = appServerManager
            appServerManager.startIfAvailable()
        }

        configureStatusItem()
        if ProcessInfo.processInfo.environment["AGENTPAL_AUTO_INSTALL_HOOKS"] == "1" {
            confirmAndInstallTmuxHooks(startup: true)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        DebugLog.write("app terminating")
        appServerManager?.stop()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        overlayController?.bringToFront()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        overlayController?.bringToFront()
        return false
    }

    private func configureMainMenu() {
        let strings = PalSettings.strings
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: strings.showOverlay, action: #selector(reloadOverlay), keyEquivalent: "r"))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: strings.quitAgentPal, action: #selector(quit), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)
        NSApp.mainMenu = mainMenu
    }

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        updateStatusButton()
        let strings = PalSettings.strings
        let menu = NSMenu()

        menu.addItem(NSMenuItem.sectionHeader(title: strings.sectionUsage))
        for item in StatusBarLimitImage.menuItems(
            codexSnapshot: latestCodexUsageSnapshot,
            claudeSnapshot: latestClaudeUsageSnapshot,
            antigravity: latestAntigravityUsage,
            openCodeGo: latestOpenCodeGoUsage,
            strings: strings,
            target: self,
            action: #selector(ignoreLimitMenuItem(_:))
        ) {
            menu.addItem(item)
        }

        menu.addItem(.separator())
        menu.addItem(NSMenuItem.sectionHeader(title: strings.sectionDesktop))
        let toggleTitle = overlayController?.isOverlayVisible == true ? strings.hidePal : strings.showPal
        menu.addItem(NSMenuItem(title: toggleTitle, action: #selector(toggleOverlay), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: strings.refreshNow, action: #selector(reloadOverlay), keyEquivalent: "r"))
        let alwaysOnTopItem = NSMenuItem(
            title: strings.alwaysOnTop,
            action: #selector(toggleAlwaysOnTop),
            keyEquivalent: ""
        )
        alwaysOnTopItem.state = overlayController?.isAlwaysOnTop == true ? .on : .off
        menu.addItem(alwaysOnTopItem)
        menu.addItem(usageRingModeMenuItem(strings: strings))

        menu.addItem(.separator())
        menu.addItem(NSMenuItem.sectionHeader(title: strings.sectionPal))
        menu.addItem(palSelectionMenuItem(strings: strings))
        menu.addItem(palSizeMenuItem(strings: strings))

        menu.addItem(.separator())
        menu.addItem(NSMenuItem.sectionHeader(title: strings.sectionPreferences))
        menu.addItem(languageMenuItem(strings: strings))
        let loginItem = NSMenuItem(title: strings.launchAtLogin, action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.state = LoginItemManager.isEnabled ? .on : .off
        menu.addItem(loginItem)
        menu.addItem(advancedToolsMenuItem(strings: strings))

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: strings.quitAgentPal, action: #selector(quit), keyEquivalent: "q"))
        statusItem?.menu = menu
    }

    private func updateStatusButton() {
        guard let button = statusItem?.button else { return }
        button.title = ""
        let image = PalSettings.statusBarImage(
            codexSnapshot: latestCodexUsageSnapshot,
            claudeSnapshot: latestClaudeUsageSnapshot,
            antigravity: latestAntigravityUsage,
            openCodeGo: latestOpenCodeGoUsage
        )
        statusItem?.length = (image?.size.width ?? StatusBarLimitImage.height) + 6
        button.image = image
        button.imagePosition = .imageOnly
        button.toolTip = StatusBarLimitImage.tooltip(
            codexSnapshot: latestCodexUsageSnapshot,
            claudeSnapshot: latestClaudeUsageSnapshot,
            antigravity: latestAntigravityUsage,
            openCodeGo: latestOpenCodeGoUsage,
            strings: PalSettings.strings
        )
    }

    private func palSelectionMenuItem(strings: AppStrings) -> NSMenuItem {
        let rootItem = NSMenuItem(title: strings.character, action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let palDirectories = PalSettings.discoveredPalDirectories()

        for directory in palDirectories {
            let item = NSMenuItem(
                title: PalSettings.displayName(forPalDirectory: directory),
                action: #selector(selectDiscoveredPal(_:)),
                keyEquivalent: ""
            )
            item.representedObject = directory
            item.state = PalSettings.selectedPalDirectory?.standardizedFileURL == directory.standardizedFileURL ? .on : .off
            item.image = PalSettings.previewImage(forPalDirectory: directory)
            submenu.addItem(item)
        }
        if !palDirectories.isEmpty {
            submenu.addItem(.separator())
        }
        let defaultItem = NSMenuItem(title: strings.useDefaultPal, action: #selector(useDefaultPal), keyEquivalent: "")
        defaultItem.state = PalSettings.selectedPalDirectory == nil ? .on : .off
        submenu.addItem(defaultItem)
        submenu.addItem(NSMenuItem(title: strings.chooseFromFile, action: #selector(selectPalFromFile), keyEquivalent: ""))
        submenu.addItem(.separator())
        submenu.addItem(NSMenuItem(title: strings.browsePetdex, action: #selector(openPetdex), keyEquivalent: ""))
        submenu.addItem(NSMenuItem(title: strings.browseAwesomeCodexPet, action: #selector(openAwesomeCodexPet), keyEquivalent: ""))

        rootItem.submenu = submenu
        return rootItem
    }

    private func palSizeMenuItem(strings: AppStrings) -> NSMenuItem {
        let rootItem = NSMenuItem(title: strings.size, action: nil, keyEquivalent: "")
        let submenu = NSMenu()

        for size in PalDisplaySize.allCases {
            let item = NSMenuItem(title: size.label(strings: strings), action: #selector(selectPalSize(_:)), keyEquivalent: "")
            item.representedObject = size.rawValue
            item.state = PalSettings.displaySize == size ? .on : .off
            submenu.addItem(item)
        }

        rootItem.submenu = submenu
        return rootItem
    }

    private func languageMenuItem(strings: AppStrings) -> NSMenuItem {
        let rootItem = NSMenuItem(title: strings.languageMenuTitle, action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let currentLanguage = PalSettings.appLanguage
        let resolved = currentLanguage.resolved()
        for language in AppLanguage.allCases {
            let item = NSMenuItem(
                title: language.menuTitle(in: resolved),
                action: #selector(selectAppLanguage(_:)),
                keyEquivalent: ""
            )
            item.representedObject = language.rawValue
            item.state = currentLanguage == language ? .on : .off
            submenu.addItem(item)
        }
        rootItem.submenu = submenu
        return rootItem
    }

    private func advancedToolsMenuItem(strings: AppStrings) -> NSMenuItem {
        let rootItem = NSMenuItem(title: strings.advancedAndTools, action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.addItem(NSMenuItem(title: strings.installTmuxHooks, action: #selector(reinstallTmuxHooks), keyEquivalent: ""))
        submenu.addItem(NSMenuItem(title: strings.removeTmuxHooks, action: #selector(uninstallTmuxHooks), keyEquivalent: ""))
        submenu.addItem(.separator())
        let modeItem = NSMenuItem(title: strings.screenshotMode, action: #selector(toggleScreenshotMode), keyEquivalent: "")
        modeItem.state = overlayController?.isScreenshotModeEnabled == true ? .on : .off
        submenu.addItem(modeItem)
        submenu.addItem(NSMenuItem(title: strings.exportPngSet, action: #selector(exportScreenshotSet), keyEquivalent: ""))
        rootItem.submenu = submenu
        return rootItem
    }

    private func usageRingModeMenuItem(strings: AppStrings) -> NSMenuItem {
        let rootItem = NSMenuItem(title: strings.usageDisplayStyle, action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let currentMode = overlayController?.usageRingMode ?? .rings
        for mode in UsageRingDisplayMode.allCases {
            let item = NSMenuItem(title: mode.menuTitle(strings: strings), action: #selector(selectUsageRingMode(_:)), keyEquivalent: "")
            item.representedObject = mode.rawValue
            item.state = currentMode == mode ? .on : .off
            submenu.addItem(item)
        }
        rootItem.submenu = submenu
        return rootItem
    }

    @objc private func toggleOverlay() {
        overlayController?.toggle()
        rebuildStatusMenu()
    }

    @objc private func ignoreLimitMenuItem(_ sender: NSMenuItem) {}

    @objc private func reloadOverlay() {
        overlayController?.reloadNow()
    }

    @objc private func selectAppLanguage(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let language = AppLanguage(rawValue: rawValue) else {
            return
        }
        PalSettings.appLanguage = language
        configureMainMenu()
        rebuildStatusMenu()
        overlayController?.refreshLocalization()
    }

    @objc private func selectDiscoveredPal(_ sender: NSMenuItem) {
        guard let directory = sender.representedObject as? URL else {
            return
        }
        PalSettings.selectedPalDirectory = directory
        overlayController?.reloadPalAssets()
        rebuildStatusMenu()
    }

    @objc private func selectPalFromFile() {
        let strings = PalSettings.strings
        let panel = NSOpenPanel()
        panel.title = strings.choosePalPanelTitle
        panel.message = strings.choosePalPanelMessage
        panel.directoryURL = PalSettings.defaultPalPickerDirectory()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]

        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        let directory = url.hasDirectoryPath ? url : url.deletingLastPathComponent()
        guard PalSettings.validatePalDirectory(directory) else {
            DebugLog.write("pal selection ignored: invalid pal package in \(directory.path)")
            return
        }
        PalSettings.selectedPalDirectory = directory
        overlayController?.reloadPalAssets()
        rebuildStatusMenu()
    }

    @objc private func useDefaultPal() {
        PalSettings.selectedPalDirectory = nil
        overlayController?.reloadPalAssets()
        rebuildStatusMenu()
    }

    @objc private func selectPalSize(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let size = PalDisplaySize(rawValue: rawValue) else {
            return
        }
        PalSettings.displaySize = size
        overlayController?.setPalDisplaySize(size)
        rebuildStatusMenu()
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            try LoginItemManager.setEnabled(!LoginItemManager.isEnabled)
            rebuildStatusMenu()
        } catch {
            DebugLog.write("login item toggle failed: \(error.localizedDescription)")
        }
    }

    @objc private func toggleScreenshotMode() {
        guard let overlayController else { return }
        overlayController.setScreenshotModeEnabled(!overlayController.isScreenshotModeEnabled)
        rebuildStatusMenu()
    }

    @objc private func toggleAlwaysOnTop() {
        guard let overlayController else { return }
        overlayController.setAlwaysOnTop(!overlayController.isAlwaysOnTop)
        rebuildStatusMenu()
    }

    @objc private func selectUsageRingMode(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String,
              let mode = UsageRingDisplayMode(rawValue: rawValue) else {
            return
        }
        overlayController?.setUsageRingMode(mode)
        rebuildStatusMenu()
    }

    @objc private func openPetdex() {
        NSWorkspace.shared.open(URL(string: "https://petdex.crafter.run")!)
    }

    @objc private func openAwesomeCodexPet() {
        NSWorkspace.shared.open(URL(string: "https://awesome-codex-pet.pages.dev")!)
    }

    @objc private func exportScreenshotSet() {
        guard let overlayController else { return }
        let strings = PalSettings.strings

        let panel = NSOpenPanel()
        panel.title = strings.screenshotFolderTitle
        panel.message = strings.screenshotFolderMessage
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let directory = panel.url else {
            return
        }

        let urls = overlayController.exportScreenshotSet(to: directory)
        rebuildStatusMenu()
        if !urls.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    @objc private func reinstallTmuxHooks() {
        confirmAndInstallTmuxHooks(startup: false)
    }

    @objc private func uninstallTmuxHooks() {
        guard confirmTmuxHookRemoval() else { return }
        TmuxHookInstaller.uninstallHooks()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func confirmAndInstallTmuxHooks(startup: Bool) {
        guard confirmTmuxHookInstall(startup: startup) else { return }
        TmuxHookInstaller.installHooks()
    }

    private func confirmTmuxHookInstall(startup: Bool) -> Bool {
        let strings = PalSettings.strings
        let alert = NSAlert()
        alert.messageText = strings.tmuxInstallTitle(startup: startup)
        alert.informativeText = strings.tmuxInstallMessage(explanation: TmuxHookInstaller.installExplanation)
        alert.alertStyle = .informational
        alert.addButton(withTitle: strings.tmuxInstallConfirm)
        alert.addButton(withTitle: strings.tmuxInstallCancel)
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func confirmTmuxHookRemoval() -> Bool {
        let strings = PalSettings.strings
        let alert = NSAlert()
        alert.messageText = strings.tmuxRemoveTitle
        alert.informativeText = strings.tmuxRemoveMessage(slot: String(TmuxHookInstaller.hookSlot))
        alert.alertStyle = .warning
        alert.addButton(withTitle: strings.tmuxRemoveConfirm)
        alert.addButton(withTitle: strings.tmuxRemoveCancel)
        return alert.runModal() == .alertFirstButtonReturn
    }
}

enum SingleInstanceGuard {
    static func shouldContinueLaunching() -> Bool {
        let currentPid = ProcessInfo.processInfo.processIdentifier
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? AppSupport.bundleIdentifier
        return !NSWorkspace.shared.runningApplications.contains { app in
            app.processIdentifier != currentPid
                && app.bundleIdentifier == bundleIdentifier
                && app.isTerminated == false
        }
    }
}

enum PalSettings {
    private static let selectedPalDirectoryKey = "selectedPalDirectory"
    private static let displaySizeKey = "palDisplaySize"
    private static let appLanguageKey = "appLanguage"
    private static let codexHome = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { value -> URL? in
        value.isEmpty ? nil : URL(fileURLWithPath: value)
    } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    private static let userCharacterRoot = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent(".codex/agentpal/characters")
    private static let legacyCharacterRoot = codexHome.appendingPathComponent(["pe", "ts"].joined())

    static var appLanguage: AppLanguage {
        get {
            guard let rawValue = UserDefaults.standard.string(forKey: appLanguageKey),
                  let language = AppLanguage(rawValue: rawValue) else {
                return .system
            }
            return language
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: appLanguageKey)
        }
    }

    static var strings: AppStrings {
        AppStrings(language: appLanguage.resolved())
    }

    static var selectedPalDirectory: URL? {
        get {
            guard let path = UserDefaults.standard.string(forKey: selectedPalDirectoryKey), !path.isEmpty else {
                return nil
            }
            return URL(fileURLWithPath: path)
        }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue.path, forKey: selectedPalDirectoryKey)
            } else {
                UserDefaults.standard.removeObject(forKey: selectedPalDirectoryKey)
            }
        }
    }

    static func assetConfig() -> PalAssetConfig {
        if let selected = selectedPalDirectory,
           let metadataURL = metadataURL(in: selected) {
            return PalAssetConfig(metadataURL: metadataURL)
        }
        if let bundled = bundledDokochanDirectory() {
            return PalAssetConfig(metadataURL: bundled.appendingPathComponent("pal.json"))
        }
        return PalAssetConfig()
    }

    static var displaySize: PalDisplaySize {
        get {
            guard let rawValue = UserDefaults.standard.string(forKey: displaySizeKey),
                  let size = PalDisplaySize(rawValue: rawValue) else {
                return .small
            }
            return size
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: displaySizeKey)
        }
    }

    static func discoveredPalDirectories() -> [URL] {
        let roots = [userCharacterRoot, legacyCharacterRoot]
        let children = roots.flatMap { root in
            (try? FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
        }

        var seen: Set<String> = []
        return children
            .filter { url in
                (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                    && metadataURL(in: url) != nil
                    && validatePalDirectory(url)
                    && seen.insert(url.standardizedFileURL.path).inserted
            }
            .sorted { displayName(forPalDirectory: $0).localizedCaseInsensitiveCompare(displayName(forPalDirectory: $1)) == .orderedAscending }
    }

    static func defaultPalPickerDirectory() -> URL {
        if FileManager.default.fileExists(atPath: userCharacterRoot.path) {
            return userCharacterRoot
        }
        if FileManager.default.fileExists(atPath: legacyCharacterRoot.path) {
            return legacyCharacterRoot
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    static func displayName(forPalDirectory directory: URL) -> String {
        if let metadataURL = metadataURL(in: directory),
           let data = try? Data(contentsOf: metadataURL),
           let request = try? JSONDecoder().decode(PalRequest.self, from: data) {
            return request.displayName
        }
        return directory.lastPathComponent
    }

    static func previewImage(forPalDirectory directory: URL) -> NSImage? {
        guard let metadataURL = metadataURL(in: directory) else { return nil }
        return firstFrameImage(for: PalAssetConfig(metadataURL: metadataURL), size: NSSize(width: 20, height: 22))
    }

    static func statusBarImage(
        codexSnapshot: CodexUsageSnapshot?,
        claudeSnapshot: ClaudeUsageSnapshot?,
        antigravity: AntigravityUsageReader.Result = .notConfigured,
        openCodeGo: OpenCodeGoUsageReader.Result = .notConfigured
    ) -> NSImage? {
        StatusBarLimitImage.make(
            palImage: firstFrameImage(for: assetConfig(), size: NSSize(width: 18, height: 20)),
            codexSnapshot: codexSnapshot,
            claudeSnapshot: claudeSnapshot,
            antigravity: antigravity,
            openCodeGo: openCodeGo,
            codexPalette: UsageRingPalette.derived(from: PalSpriteLoader(config: assetConfig()).dominantColor()),
            claudePalette: UsageRingPalette.derived(from: UsageRingPalette.claudeBase),
            geminiPalette: UsageRingPalette.derived(from: UsageRingPalette.geminiBase)
        )
    }

    private static func firstFrameImage(for config: PalAssetConfig, size: NSSize) -> NSImage? {
        guard validateSpritesheet(config.spritesheetURL),
              let sheet = NSImage(contentsOf: config.spritesheetURL),
              let cgImage = sheet.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let cropped = cgImage.cropping(to: CGRect(x: 0, y: 0, width: 192, height: 208)) else {
            return nil
        }
        let image = NSImage(cgImage: cropped, size: size)
        image.isTemplate = false
        return image
    }

    static func metadataURL(in directory: URL) -> URL? {
        for name in ["pal.json", ["pe", "t"].joined() + ".json"] {
            let url = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    static func validatePalDirectory(_ directory: URL) -> Bool {
        guard let metadataURL = metadataURL(in: directory),
              let data = try? Data(contentsOf: metadataURL),
              let request = try? JSONDecoder().decode(PalRequest.self, from: data),
              !request.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return validateSpritesheet(PalAssetConfig(metadataURL: metadataURL).spritesheetURL)
    }

    private static func validateSpritesheet(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path),
              ["webp", "png"].contains(url.pathExtension.lowercased()),
              let sheet = NSImage(contentsOf: url),
              let cgImage = sheet.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return false
        }
        return cgImage.width == 1536 && cgImage.height == 1872
    }

    private static func bundledDokochanDirectory() -> URL? {
        let subdirectory = "Characters/dokochan"
        if let url = Bundle.main.url(forResource: "pal", withExtension: "json", subdirectory: subdirectory) {
            return url.deletingLastPathComponent()
        }
        if let url = Bundle.module.url(forResource: "pal", withExtension: "json", subdirectory: subdirectory) {
            return url.deletingLastPathComponent()
        }
        return nil
    }
}

private enum StatusBarLimitImage {
    static let height: CGFloat = 22
    static let labelX: CGFloat = 20
    static let trackWidth: CGFloat = 22
    static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 4.4, weight: .semibold)

    private struct Row {
        let label: String
        let bucket: CodexUsageBucket?
        let labelColor: NSColor
        let color: NSColor
        let observedAt: Date?
    }

    static func make(
        palImage: NSImage?,
        codexSnapshot: CodexUsageSnapshot?,
        claudeSnapshot: ClaudeUsageSnapshot?,
        antigravity: AntigravityUsageReader.Result = .notConfigured,
        openCodeGo: OpenCodeGoUsageReader.Result = .notConfigured,
        codexPalette: UsageRingPalette,
        claudePalette: UsageRingPalette,
        geminiPalette: UsageRingPalette
    ) -> NSImage {
        let rows = rows(
            codexSnapshot: codexSnapshot,
            claudeSnapshot: claudeSnapshot,
            antigravity: antigravity,
            openCodeGo: openCodeGo,
            codexPalette: codexPalette,
            claudePalette: claudePalette,
            geminiPalette: geminiPalette
        )
        // ラベルの列は一番長い名前に合わせ、バーはその右に並べる。
        let labelAttrs = [NSAttributedString.Key.font: labelFont]
        let labelWidth = rows.map { ceil(NSString(string: $0.label).size(withAttributes: labelAttrs).width) }.max() ?? 0
        let trackX = labelX + labelWidth + 1.5
        let image = NSImage(size: NSSize(width: trackX + trackWidth + 1, height: height))
        image.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        palImage?.draw(in: NSRect(x: 0, y: 1, width: 18, height: 20))

        // 4行までは5pt間隔。5行（Claude 5h が戻ったとき）は高さに収まるよう詰める。
        let step = rows.count > 1 ? min(5.0, (height - 4.5 - 1.2) / CGFloat(rows.count - 1)) : 5.0
        for (index, row) in rows.enumerated() {
            draw(row: row, y: height - 4.5 - CGFloat(index) * step, trackX: trackX)
        }
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    static func tooltip(
        codexSnapshot: CodexUsageSnapshot?,
        claudeSnapshot: ClaudeUsageSnapshot?,
        antigravity: AntigravityUsageReader.Result = .notConfigured,
        openCodeGo: OpenCodeGoUsageReader.Result = .notConfigured,
        strings: AppStrings = PalSettings.strings
    ) -> String {
        usageRows(codexSnapshot: codexSnapshot, claudeSnapshot: claudeSnapshot, antigravity: antigravity, openCodeGo: openCodeGo)
            .map { row in
                "\(row.label): \(limitText(for: row.bucket, strings: strings))"
            }
            .joined(separator: "\n")
    }

    static func menuItems(
        codexSnapshot: CodexUsageSnapshot?,
        claudeSnapshot: ClaudeUsageSnapshot?,
        antigravity: AntigravityUsageReader.Result = .notConfigured,
        openCodeGo: OpenCodeGoUsageReader.Result = .notConfigured,
        strings: AppStrings = PalSettings.strings,
        target: AnyObject?,
        action: Selector?
    ) -> [NSMenuItem] {
        usageRows(codexSnapshot: codexSnapshot, claudeSnapshot: claudeSnapshot, antigravity: antigravity, openCodeGo: openCodeGo).map { row in
            let item = NSMenuItem(
                title: "\(row.label): \(limitText(for: row.bucket, strings: strings))",
                action: action,
                keyEquivalent: ""
            )
            item.target = target
            return item
        }
    }

    static let claudeLabelColor = NSColor(calibratedRed: 224 / 255, green: 160 / 255, blue: 139 / 255, alpha: 1)
    static let geminiLabelColor = NSColor(calibratedRed: 137 / 255, green: 180 / 255, blue: 250 / 255, alpha: 1)
    static let codexLabelColor = NSColor(calibratedRed: 203 / 255, green: 166 / 255, blue: 247 / 255, alpha: 1)
    static let openCodeGoLabelColor = NSColor(calibratedRed: 230 / 255, green: 234 / 255, blue: 245 / 255, alpha: 1)
    static let barBaseColor = NSColor(calibratedRed: 126 / 255, green: 136 / 255, blue: 168 / 255, alpha: 1)
    static let overuseColor = NSColor(calibratedRed: 247 / 255, green: 118 / 255, blue: 142 / 255, alpha: 1)
    static let surplusColor = NSColor(calibratedRed: 115 / 255, green: 218 / 255, blue: 202 / 255, alpha: 1)

    /// The same rows and names as `agentpal usage` (UsageTextRow.rows):
    /// Claude W, (Claude 5h if present), Gemini W, Codex W, and OpenCode Go W.
    private static func rows(
        codexSnapshot: CodexUsageSnapshot?,
        claudeSnapshot: ClaudeUsageSnapshot?,
        antigravity: AntigravityUsageReader.Result,
        openCodeGo: OpenCodeGoUsageReader.Result,
        codexPalette: UsageRingPalette,
        claudePalette: UsageRingPalette,
        geminiPalette: UsageRingPalette
    ) -> [Row] {
        let textRows = UsageTextRow.rows(
            codex: codexSnapshot,
            claude: claudeSnapshot,
            antigravity: antigravity,
            openCodeGo: openCodeGo
        )
        return textRows.map { row in
            let labelColor: NSColor
            switch row.kind {
            case .claude: labelColor = claudeLabelColor
            case .gemini: labelColor = geminiLabelColor
            case .codex: labelColor = codexLabelColor
            case .openCodeGo: labelColor = openCodeGoLabelColor
            }
            return Row(
                label: row.label,
                bucket: row.bucket,
                labelColor: labelColor,
                color: barBaseColor,
                observedAt: row.observedAt
            )
        }
    }

    private static func usageRows(
        codexSnapshot: CodexUsageSnapshot?,
        claudeSnapshot: ClaudeUsageSnapshot?,
        antigravity: AntigravityUsageReader.Result,
        openCodeGo: OpenCodeGoUsageReader.Result
    ) -> [(label: String, bucket: CodexUsageBucket?)] {
        var result: [(label: String, bucket: CodexUsageBucket?)] = []
        for row in UsageTextRow.rows(
            codex: codexSnapshot,
            claude: claudeSnapshot,
            antigravity: antigravity,
            openCodeGo: openCodeGo
        ) {
            switch row.label {
            case "Claude W":
                result.append(("Claude Code W", row.bucket))
            case "Claude 5h":
                result.append(("Claude Code 5h", row.bucket))
            case "Gemini W":
                result.append(("Gemini W", row.bucket))
                if case let .snapshot(gemini) = antigravity, let fiveHour = gemini.fiveHour {
                    result.append(("Gemini 5h", fiveHour))
                }
            case "Go W":
                result.append(("OpenCode Go W", row.bucket))
            default:
                result.append((row.label, row.bucket))
            }
        }
        return result
    }

    private static func limitText(for bucket: CodexUsageBucket?, strings: AppStrings) -> String {
        guard let bucket else {
            return strings.unavailableSummary
        }
        return strings.remainingSummary(
            percent: Int(round(bucket.remainingPercent)),
            reset: resetText(for: bucket)
        )
    }

    private static func resetText(for bucket: CodexUsageBucket) -> String {
        guard let resetAt = bucket.resetAt else {
            return "--"
        }
        let normalizedResetAt = resetAt > 10_000_000_000 ? resetAt / 1000.0 : resetAt
        return Self.resetDateFormatter.string(from: Date(timeIntervalSince1970: normalizedResetAt))
    }

    private static let resetDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale.autoupdatingCurrent
        formatter.timeZone = TimeZone.autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate("M/d HH:mm")
        return formatter
    }()

    private static func draw(row: Row, y: CGFloat, trackX: CGFloat) {
        let labelAttrs = textAttributes(labelFont, color: row.labelColor.withAlphaComponent(0.95))
        NSString(string: row.label).draw(at: CGPoint(x: labelX, y: y - 0.8), withAttributes: labelAttrs)

        let trackRect = NSRect(x: trackX, y: y, width: trackWidth, height: 2.5)
        NSColor.black.withAlphaComponent(0.22).setFill()
        NSBezierPath(roundedRect: trackRect.insetBy(dx: -0.5, dy: -0.5), xRadius: 1.7, yRadius: 1.7).fill()
        NSColor.white.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: trackRect, xRadius: 1.3, yRadius: 1.3).fill()

        guard let bucket = row.bucket else {
            drawUnavailableMarks(in: trackRect)
            return
        }

        let fillWidth = max(1.0, trackRect.width * CGFloat(bucket.remainingPercent / 100.0))
        let fillRect = NSRect(x: trackRect.minX, y: trackRect.minY, width: fillWidth, height: trackRect.height)
        row.color.withAlphaComponent(0.95).setFill()
        NSBezierPath(roundedRect: fillRect, xRadius: 1.3, yRadius: 1.3).fill()
        guard let observedAt = row.observedAt, let pace = bucket.paceRemainingPercent(at: observedAt) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: trackRect, xRadius: 1.3, yRadius: 1.3).addClip()
        if let difference = UsagePaceDifference.between(remaining: bucket.remainingPercent, pace: pace) {
            (difference.kind == .overuse ? overuseColor : surplusColor).setFill()
            NSRect(x: trackRect.minX + trackRect.width * difference.lower / 100, y: trackRect.minY,
                   width: trackRect.width * (difference.upper - difference.lower) / 100, height: trackRect.height).fill()
        }
        NSColor.black.setFill()
        let markerX = min(max(trackRect.minX + trackRect.width * pace / 100, trackRect.minX + 0.5), trackRect.maxX - 0.5)
        NSRect(x: markerX - 0.5, y: trackRect.minY, width: 1, height: trackRect.height).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func drawUnavailableMarks(in rect: NSRect) {
        let attrs = textAttributes(
            NSFont.monospacedDigitSystemFont(ofSize: 3.9, weight: .regular),
            color: NSColor.white.withAlphaComponent(0.52)
        )
        NSString(string: "----").draw(at: CGPoint(x: rect.midX - 6, y: rect.minY - 1.2), withAttributes: attrs)
    }

    private static func textAttributes(_ font: NSFont, color: NSColor) -> [NSAttributedString.Key: Any] {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.9)
        shadow.shadowOffset = NSSize(width: 0, height: -0.4)
        shadow.shadowBlurRadius = 0.8
        return [
            .font: font,
            .foregroundColor: color,
            .shadow: shadow
        ]
    }
}

@MainActor
struct UsageImageExportResult {
    let statusBarWritten: Bool
    let overlayWritten: Bool
    let overlayLabelBounds: [(label: String, rect: NSRect)]
    let overlaySize: NSSize?
}

@MainActor
enum UsageImageExporter {
    static func export(
        statusBarURL: URL?,
        overlayURL: URL?
    ) async -> UsageImageExportResult {
        let codex: CodexUsageSnapshot?
        let claude: ClaudeUsageSnapshot?
        var antigravity: AntigravityUsageReader.Result = .notConfigured
        var openCodeGo: OpenCodeGoUsageReader.Result = .notConfigured
        var ringMode: UsageRingDisplayMode = .labeled
        if let fixturePath = ProcessInfo.processInfo.environment["AGENTPAL_USAGE_FIXTURE"] {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: fixturePath)),
                  let fixture = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                fputs("Invalid AGENTPAL_USAGE_FIXTURE\n", stderr)
                return UsageImageExportResult(statusBarWritten: false, overlayWritten: false, overlayLabelBounds: [], overlaySize: nil)
            }
            func parseBucket(_ value: [String: Any], window: Double, key: String) -> (ClaudeUsageSnapshot, Date)? {
                guard let observed = value["observedAt"] as? Double, let remaining = value["remaining"] as? Double else { return nil }
                let date = Date(timeIntervalSince1970: observed)
                var bucket: [String: Any] = ["used_percent": 100 - remaining]
                if let pace = value["pace"] as? Double { bucket["reset_at"] = observed + window * pace / 100 }
                guard let snapshot = ClaudeUsageParser.snapshot(from: [key: bucket], observedAt: date, source: "fixture") else { return nil }
                return (snapshot, date)
            }
            let weekSeconds = 7.0 * 24 * 60 * 60
            let shortSeconds = 5.0 * 60 * 60
            let legacy = fixture["remaining"] != nil ? fixture : nil
            let weekInput = fixture["claudeWeekly"] as? [String: Any] ?? legacy
            let shortInput = fixture["claudeFiveHour"] as? [String: Any]
            let modelInput = fixture["claudeModelWeekly"] as? [String: Any]
            let codexInput = fixture["codexWeekly"] as? [String: Any]
            let week = weekInput.flatMap { parseBucket($0, window: weekSeconds, key: "seven_day") }
            let short = shortInput.flatMap { parseBucket($0, window: shortSeconds, key: "five_hour") }
            var model: ClaudeModelUsageLimit?
            if let value = modelInput, let observed = value["observedAt"] as? Double, let remaining = value["remaining"] as? Double {
                var item: [String: Any] = ["display_name": value["displayName"] as? String ?? "Model", "used_percentage": 100 - remaining]
                if let pace = value["pace"] as? Double { item["resets_at"] = observed + weekSeconds * pace / 100 }
                let date = Date(timeIntervalSince1970: observed)
                model = ClaudeModelLimitsParser.snapshot(from: ["fetched_at": observed, "model_limits": [item]], now: date)?.modelLimits.first
            }
            if let value = codexInput, let observed = value["observedAt"] as? Double, let remaining = value["remaining"] as? Double {
                var bucket: [String: Any] = ["used_percent": 100 - remaining, "limit_window_seconds": weekSeconds]
                if let pace = value["pace"] as? Double { bucket["reset_at"] = observed + weekSeconds * pace / 100 }
                codex = CodexUsageParser.snapshot(from: ["rate_limit": ["secondary": bucket]], observedAt: Date(timeIntervalSince1970: observed), source: "fixture")
            } else { codex = nil }
            var geminiQuota: [String: Any] = [:]
            var geminiObserved: Double?
            if let value = fixture["geminiWeekly"] as? [String: Any],
               let observed = value["observedAt"] as? Double, let remaining = value["remaining"] as? Double {
                var bucket: [String: Any] = ["remaining_fraction": remaining / 100.0]
                if let pace = value["pace"] as? Double {
                    bucket["reset_in_seconds"] = weekSeconds * pace / 100.0
                }
                geminiQuota["gemini-weekly"] = bucket
                geminiObserved = observed
            }
            if let value = fixture["geminiFiveHour"] as? [String: Any],
               let observed = value["observedAt"] as? Double, let remaining = value["remaining"] as? Double {
                var bucket: [String: Any] = ["remaining_fraction": remaining / 100.0]
                if let pace = value["pace"] as? Double {
                    bucket["reset_in_seconds"] = shortSeconds * pace / 100.0
                }
                geminiQuota["gemini-5h"] = bucket
                geminiObserved = geminiObserved ?? observed
            }
            if !geminiQuota.isEmpty, let observed = geminiObserved,
               let snapshot = AntigravityUsageParser.snapshot(
                   from: ["observed_at": observed, "quota": geminiQuota],
                   observedAt: Date(timeIntervalSince1970: observed),
                   source: "fixture"
               ) {
                antigravity = .snapshot(snapshot)
            }
            if weekInput != nil && week == nil || shortInput != nil && short == nil || modelInput != nil && model == nil || codexInput != nil && codex == nil || (week == nil && short == nil && model == nil && codex == nil && geminiQuota.isEmpty) {
                fputs("Invalid AGENTPAL_USAGE_FIXTURE bucket\n", stderr)
                return UsageImageExportResult(statusBarWritten: false, overlayWritten: false, overlayLabelBounds: [], overlaySize: nil)
            }
            let observed = week?.1 ?? short?.1 ?? model?.observedAt ?? codex?.observedAt ?? Date(timeIntervalSince1970: geminiObserved ?? 0)
            claude = ClaudeUsageSnapshot(fiveHour: short?.0.fiveHour, sevenDay: week?.0.sevenDay,
                                         modelLimits: model.map { [$0] } ?? [], fiveHourObservedAt: short?.1,
                                         sevenDayObservedAt: week?.1, observedAt: observed, source: "fixture")
            if let value = fixture["openCodeGoWeekly"] as? [String: Any],
               let observed = value["observedAt"] as? Double, let remaining = value["remaining"] as? Double {
                let pace = value["pace"] as? Double ?? 100
                let reset = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: observed + weekSeconds * pace / 100))
                let body = #"{"usage":{"weekly":{"status":"ok","percent":"# + "\(100 - remaining)" + #","resetsAt":""# + reset + #""}}}"#
                if let snapshot = OpenCodeGoUsageParser.snapshot(from: Data(body.utf8), observedAt: Date(timeIntervalSince1970: observed)) {
                    openCodeGo = .snapshot(snapshot)
                }
            }
            if let mode = fixture["mode"] as? String, let parsed = UsageRingDisplayMode(rawValue: mode), parsed != .off {
                ringMode = parsed
            }
        } else {
            let codexReader = CodexUsageReader()
            let claudeReader = ClaudeUsageReader()
            let antigravityReader = AntigravityUsageReader()
            async let codexSnapshot = codexReader.readLatest()
            async let claudeSnapshot = claudeReader.readLatest()
            async let goUsage = OpenCodeGoUsageReader().read()
            codex = await codexSnapshot
            claude = await claudeSnapshot
            antigravity = antigravityReader.read()
            openCodeGo = await goUsage
        }

        let statusBarWritten: Bool
        if let statusBarURL,
           let image = PalSettings.statusBarImage(
               codexSnapshot: codex,
               claudeSnapshot: claude,
               antigravity: antigravity,
               openCodeGo: openCodeGo
           ) {
            statusBarWritten = writePNG(image, to: statusBarURL)
        } else {
            statusBarWritten = statusBarURL == nil
        }

        guard let overlayURL else {
            return UsageImageExportResult(
                statusBarWritten: statusBarWritten,
                overlayWritten: true,
                overlayLabelBounds: [],
                overlaySize: nil
            )
        }
        let overlay = OverlayView(frame: .zero, palAssetConfig: PalSettings.assetConfig())
        overlay.setShowsBubbleUI(false)
        overlay.setUsageRingMode(ringMode, persist: false)
        overlay.setUsageSnapshot(codex)
        overlay.setClaudeUsageSnapshot(claude)
        if case let .snapshot(geminiSnapshot) = antigravity {
            overlay.setAntigravityUsageSnapshot(geminiSnapshot)
        } else {
            overlay.setAntigravityUsageSnapshot(nil)
        }
        overlay.setOpenCodeGoUsage(openCodeGo)
        let size = overlay.preferredSize()
        overlay.frame = NSRect(origin: .zero, size: size)
        overlay.displayIfNeeded()
        overlay.writeSnapshot(to: overlayURL)
        return UsageImageExportResult(
            statusBarWritten: statusBarWritten,
            overlayWritten: FileManager.default.fileExists(atPath: overlayURL.path),
            overlayLabelBounds: (ringMode == .labeled || ringMode == .bars) ? overlay.usageRingTagBounds() : [],
            overlaySize: size
        )
    }

    private static func writePNG(_ image: NSImage, to url: URL) -> Bool {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            return false
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try png.write(to: url)
            return true
        } catch {
            return false
        }
    }
}

enum PalDisplaySize: String, CaseIterable {
    case small
    case medium
    case large

    func label(strings: AppStrings) -> String {
        switch self {
        case .small: return strings.sizeSmall
        case .medium: return strings.sizeMedium
        case .large: return strings.sizeLarge
        }
    }

    var scale: CGFloat {
        switch self {
        case .small: return 1.2
        case .medium: return 2.4
        case .large: return 3.6
        }
    }
}

enum LoginItemManager {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

enum TmuxHookInstaller {
    private static let hookNames = [
        "after-new-window",
        "after-split-window",
        "after-select-window",
        "after-select-pane",
        "pane-exited",
        "pane-died"
    ]
    static var hookSlot: Int {
        Int(ProcessInfo.processInfo.environment["AGENTPAL_HOOK_SLOT"] ?? "") ?? 900
    }

    static var installExplanation: String {
        """
        It writes tmux global hooks in slot \(hookSlot): \(hookNames.joined(separator: ", ")).
        Each hook runs agentpal-hook.sh and appends a small event record under AgentPal's app support directory.
        """
    }

    static func installHooks() {
        guard let tmux = tmuxExecutable() else {
            DebugLog.write("tmux hook install skipped: tmux executable not found")
            return
        }
        guard let script = stableHookScriptURL() else {
            DebugLog.write("tmux hook install skipped: agentpal-hook.sh not found")
            return
        }

        let slot = hookSlot
        for hookName in hookNames {
            _ = run(tmux, arguments: ["set-hook", "-gu", "\(hookName)[\(slot)]"])
            let command = "run-shell -b '\"\(script.path)\" \"\(hookName)\" \"#{session_name}\" \"#{window_index}\" \"#{window_id}\" \"#{pane_index}\" \"#{pane_id}\" \"#{pane_current_command}\" \"#{pane_current_path}\" \"#{pane_title}\"'"
            let result = run(tmux, arguments: ["set-hook", "-g", "\(hookName)[\(slot)]", command])
            if result != 0 {
                DebugLog.write("tmux hook install failed: \(hookName) exit=\(result)")
            }
        }
        DebugLog.write("tmux hooks installed slot=\(slot) script=\(script.path)")
    }

    static func uninstallHooks() {
        guard let tmux = tmuxExecutable() else {
            DebugLog.write("tmux hook uninstall skipped: tmux executable not found")
            return
        }
        let slot = hookSlot
        for hookName in hookNames {
            _ = run(tmux, arguments: ["set-hook", "-gu", "\(hookName)[\(slot)]"])
        }
        DebugLog.write("tmux hooks removed slot=\(slot)")
    }

    private static func stableHookScriptURL() -> URL? {
        guard let source = hookScriptSourceURL() else {
            return nil
        }
        let destination = AppSupport.supportDirectory.appendingPathComponent("agentpal-hook.sh")
        do {
            try AppSupport.ensureSupportDirectory()
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: source, to: destination)
            makeExecutableIfNeeded(destination)
            return destination
        } catch {
            DebugLog.write("tmux hook script copy failed: \(error.localizedDescription)")
            return nil
        }
    }

    private static func hookScriptSourceURL() -> URL? {
        if let bundled = Bundle.main.url(forResource: "agentpal-hook", withExtension: "sh") {
            return bundled
        }
        if let module = Bundle.module.url(forResource: "agentpal-hook", withExtension: "sh") {
            return module
        }
        let currentDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let developmentScript = currentDirectory.appendingPathComponent("Scripts/agentpal-hook.sh")
        if FileManager.default.fileExists(atPath: developmentScript.path) {
            return developmentScript
        }
        return nil
    }

    private static func tmuxExecutable() -> URL? {
        if let configured = ProcessInfo.processInfo.environment["TMUX_BIN"], FileManager.default.isExecutableFile(atPath: configured) {
            return URL(fileURLWithPath: configured)
        }

        for path in ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"] {
            if FileManager.default.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }

        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["sh", "-lc", "command -v tmux"]
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }
        guard process.terminationStatus == 0 else {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let path = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !path.isEmpty, FileManager.default.isExecutableFile(atPath: path) else {
            return nil
        }
        return URL(fileURLWithPath: path)
    }

    private static func makeExecutableIfNeeded(_ url: URL) {
        guard !FileManager.default.isExecutableFile(atPath: url.path) else {
            return
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    @discardableResult
    private static func run(_ executable: URL, arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            DebugLog.write("tmux command failed: \(error.localizedDescription)")
            return -1
        }
    }
}

struct CodexUsageReader {
    private let codexHome = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    private let usageURL = URL(string: "https://chatgpt.com/backend-api/wham/usage")!

    func readLatest() async -> CodexUsageSnapshot? {
        if let live = await readLiveUsage() {
            return live
        }
        return readLatestLog()
    }

    private func readLiveUsage() async -> CodexUsageSnapshot? {
        guard let token = accessToken() else {
            DebugLog.write("codex usage: no auth token available; skipping live fetch")
            return nil
        }
        var request = URLRequest(url: usageURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 6
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("en-US", forHTTPHeaderField: "Accept-Language")
        request.setValue("Codex Desktop", forHTTPHeaderField: "originator")
        if let accountID = accountID(fromAccessToken: token) {
            request.setValue(accountID, forHTTPHeaderField: "chatgpt-account-id")
        }
        let result = try? await URLSession.shared.data(for: request)
        guard let (data, response) = result,
              let http = response as? HTTPURLResponse else {
            DebugLog.write("codex usage: live fetch failed (network)")
            return nil
        }
        guard (200..<300).contains(http.statusCode) else {
            DebugLog.write("codex usage: live fetch failed status=\(http.statusCode)")
            return nil
        }
        let snapshot = CodexUsageParser.snapshot(from: data, source: "live")
        DebugLog.write("codex usage: live fetch ok short=\(snapshot?.shortTerm != nil) weekly=\(snapshot?.weekly != nil)")
        return snapshot
    }

    private func accessToken() -> String? {
        let authURL = codexHome.appendingPathComponent("auth.json")
        guard let data = try? Data(contentsOf: authURL),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = object["tokens"] as? [String: Any],
              let token = tokens["access_token"] as? String,
              !token.isEmpty else {
            return nil
        }
        return token
    }

    private func accountID(fromAccessToken token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padding = payload.count % 4
        if padding > 0 {
            payload += String(repeating: "=", count: 4 - padding)
        }
        guard let data = Data(base64Encoded: payload),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let auth = object["https://api.openai.com/auth"] as? [String: Any] else {
            return nil
        }
        return auth["chatgpt_account_id"] as? String
    }

    private func readLatestLog() -> CodexUsageSnapshot? {
        let logsURL = codexHome.appendingPathComponent("logs_2.sqlite")
        guard FileManager.default.fileExists(atPath: logsURL.path) else { return nil }

        var db: OpaquePointer?
        guard sqlite3_open_v2(logsURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db else {
            return nil
        }
        defer { sqlite3_close(db) }

        let sql = """
        SELECT ts, feedback_log_body
        FROM logs
        WHERE feedback_log_body LIKE '%"type":"codex.rate_limits"%'
        ORDER BY ts DESC, ts_nanos DESC, id DESC
        LIMIT 1
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            return nil
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let text = sqlite3_column_text(statement, 1) else {
            return nil
        }
        let timestamp = sqlite3_column_double(statement, 0)
        let observedAt = Date(timeIntervalSince1970: timestamp)
        guard Date().timeIntervalSince(observedAt) <= 30 * 60 else {
            DebugLog.write("codex usage: latest local rate-limit log is stale observedAt=\(observedAt)")
            return nil
        }
        let body = String(cString: text)
        guard let json = extractRateLimitJSON(from: body),
              let data = json.data(using: .utf8) else {
            return nil
        }
        let snapshot = CodexUsageParser.snapshot(from: data, observedAt: observedAt, source: "log")
        DebugLog.write("codex usage: local log fallback ok short=\(snapshot?.shortTerm != nil) weekly=\(snapshot?.weekly != nil)")
        return snapshot
    }

    private func extractRateLimitJSON(from body: String) -> String? {
        guard let start = body.range(of: "{\"type\":\"codex.rate_limits\"")?.lowerBound else {
            return nil
        }
        var depth = 0
        var inString = false
        var escaping = false
        var index = start
        while index < body.endIndex {
            let character = body[index]
            if inString {
                if escaping {
                    escaping = false
                } else if character == "\\" {
                    escaping = true
                } else if character == "\"" {
                    inString = false
                }
            } else if character == "\"" {
                inString = true
            } else if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0 {
                    return String(body[start...index])
                }
            }
            index = body.index(after: index)
        }
        return nil
    }
}

/// Reads Claude Code rate limits from a statusline cache file. AgentPal does not
/// read Claude Code credentials or the macOS keychain for Claude usage rings.
actor ClaudeUsageReader {
    static let maxCacheAge: TimeInterval = 24 * 60 * 60

    private var claudeHome: URL {
        if let configDir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"],
           !configDir.isEmpty {
            return URL(fileURLWithPath: (configDir as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    }

    func readLatest() async -> ClaudeUsageSnapshot? {
        let statuslineSnapshot = readStatuslineCache()
        return ClaudeUsageSnapshot.merged(
            statuslineSnapshot: statuslineSnapshot,
            modelLimitsSnapshot: readModelLimitsCache()
        )
    }

    private var cacheURL: URL {
        if let override = ProcessInfo.processInfo.environment["AGENTPAL_CLAUDE_USAGE_CACHE"],
           !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath)
        }
        return claudeHome.appendingPathComponent("cache/statusline-rate-limits.json")
    }

    private var modelLimitsCacheURL: URL {
        claudeHome.appendingPathComponent("cache/claude-model-limits.json")
    }

    private func readStatuslineCache() -> ClaudeUsageSnapshot? {
        let url = cacheURL
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modifiedAt = attributes[.modificationDate] as? Date,
              Date().timeIntervalSince(modifiedAt) <= Self.maxCacheAge,
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return ClaudeUsageParser.snapshot(
            from: data,
            observedAt: modifiedAt,
            source: "statusline-cache"
        )
    }

    private func readModelLimitsCache() -> ClaudeUsageSnapshot? {
        guard let data = try? Data(contentsOf: modelLimitsCacheURL) else {
            return nil
        }
        return ClaudeModelLimitsParser.snapshot(from: data)
    }
}

@MainActor
final class OverlayController {
    private let window: OverlayPanel
    private let overlayView: OverlayView
    private let collector = TmuxCollector()
    private let eventStore = HookEventStore()
    private let summarizer = BubbleSummarizer()
    private var timer: Timer?
    private var lastLoggedBubbleCount: Int?
    private var isUpdating = false
    private var palAnchorScreenCenter: CGPoint?
    private var screenshotModeEnabled = false
    private var usageTimer: Timer?
    private let codexUsageReader = CodexUsageReader()
    private let claudeUsageReader = ClaudeUsageReader()
    private let antigravityUsageReader = AntigravityUsageReader()
    private let openCodeGoUsageReader = OpenCodeGoUsageReader()
    var onUsageChanged: ((CodexUsageSnapshot?, ClaudeUsageSnapshot?, AntigravityUsageReader.Result, OpenCodeGoUsageReader.Result) -> Void)?

    init() {
        overlayView = OverlayView(palAssetConfig: PalSettings.assetConfig())
        window = OverlayPanel(
            contentRect: OverlayController.savedFrame(),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.contentView = overlayView
        window.ignoresMouseEvents = false
        applyWindowLevel()
        DebugLog.write("overlay initialized frame=\(NSStringFromRect(window.frame))")

        overlayView.onDrag = { [weak self] screenPoint, palGrabOffset, horizontalDelta in
            self?.moveWindow(toScreenPoint: screenPoint, palGrabOffset: palGrabOffset, horizontalDelta: horizontalDelta)
        }
        overlayView.onClickPane = { [weak self] pane in
            guard self?.screenshotModeEnabled != true else {
                return
            }
            do {
                try self?.collector.focus(pane)
                self?.overlayView.setHighlightedPaneId(pane.paneId, manual: true)
                DebugLog.write("focused pane=\(pane.sessionName):\(pane.windowIndex).\(pane.paneIndex) \(pane.paneId)")
            } catch {
                DebugLog.write("focus failed pane=\(pane.paneId): \(error.localizedDescription)")
            }
            TerminalActivator.activatePreferredTerminal(for: pane)
        }
        overlayView.onCollapseChanged = { [weak self] in
            self?.fitWindow()
        }
        overlayView.onAttentionRaised = { [weak self] in
            guard let self, self.window.isVisible else { return }
            self.window.orderFrontRegardless()
            DebugLog.write("overlay raised to front after task completion")
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    func show() {
        clampToVisibleScreen()
        palAnchorScreenCenter = palScreenCenter()
        window.orderFrontRegardless()
        window.displayIfNeeded()
        DebugLog.write("overlay shown frame=\(NSStringFromRect(window.frame))")
        startTimer()
        startUsageTimer()
    }

    func toggle() {
        window.isVisible ? window.orderOut(nil) : show()
    }

    /// Raises the overlay, re-showing it first if it was hidden. Called when
    /// the user picks AgentPal in the Dock or the Cmd+Tab switcher.
    func bringToFront() {
        guard window.isVisible else {
            show()
            return
        }
        window.orderFrontRegardless()
    }

    func reloadNow() {
        if screenshotModeEnabled {
            applyScreenshotModeBubbles()
            reloadPalAssets()
            return
        }
        updatePanes()
        reloadPalAssets()
        Task { await reloadUsage() }
    }

    func reloadPalAssets() {
        overlayView.reloadPalAssets(config: PalSettings.assetConfig())
    }

    func setPalDisplaySize(_ size: PalDisplaySize) {
        let palCenter = palScreenCenter()
        overlayView.setPalScale(size.scale)
        fitWindow(keepingPalCenter: palCenter)
        saveFrame()
    }

    var isOverlayVisible: Bool {
        window.isVisible
    }

    func refreshLocalization() {
        overlayView.needsDisplay = true
    }

    var isScreenshotModeEnabled: Bool {
        screenshotModeEnabled
    }

    var usageRingMode: UsageRingDisplayMode {
        overlayView.usageRingMode
    }

    static let alwaysOnTopDefaultsKey = "overlayAlwaysOnTop"

    var isAlwaysOnTop: Bool {
        UserDefaults.standard.bool(forKey: Self.alwaysOnTopDefaultsKey)
    }

    func setAlwaysOnTop(_ alwaysOnTop: Bool) {
        UserDefaults.standard.set(alwaysOnTop, forKey: Self.alwaysOnTopDefaultsKey)
        applyWindowLevel()
        if alwaysOnTop, window.isVisible {
            window.orderFrontRegardless()
        }
    }

    /// The overlay lives at normal window level by default so other windows
    /// can cover it; it only jumps to the front when a task completes. The
    /// "Always on Top" menu toggle restores the legacy floating behavior.
    private func applyWindowLevel() {
        window.level = isAlwaysOnTop ? .statusBar : .normal
    }

    func setScreenshotModeEnabled(_ enabled: Bool) {
        screenshotModeEnabled = enabled
        if enabled {
            applyScreenshotModeBubbles()
        } else {
            overlayView.setShowsBubbleUI(true)
            overlayView.setCollapsed(false, persist: false)
            updatePanes()
        }
    }

    func setUsageRingMode(_ mode: UsageRingDisplayMode) {
        overlayView.setUsageRingMode(mode)
        fitWindow()
        Task { await reloadUsage() }
    }

    func exportScreenshotSet(to directory: URL) -> [URL] {
        let originalMode = screenshotModeEnabled
        let originalSize = PalSettings.displaySize
        let originalCollapsed = overlayView.collapsedState
        let originalShowsBubbleUI = overlayView.showsBubbleUI
        let originalPalCenter = palScreenCenter()
        let wasVisible = window.isVisible
        var createdURLs: [URL] = []

        if !wasVisible {
            show()
        }

        screenshotModeEnabled = true
        applyScreenshotModeBubbles()

        defer {
            overlayView.setShowsBubbleUI(originalShowsBubbleUI)
            overlayView.setCollapsed(originalCollapsed, persist: false)
            overlayView.setPalScale(originalSize.scale)
            fitWindow(keepingPalCenter: originalPalCenter)
            screenshotModeEnabled = originalMode
            if originalMode {
                applyScreenshotModeBubbles()
            } else {
                updatePanes()
            }
            if !wasVisible {
                window.orderOut(nil)
            }
        }

        let palName = sanitizedFileComponent(PalSettings.selectedPalDirectory?.lastPathComponent ?? "default")
        for size in PalDisplaySize.allCases {
            overlayView.setPalScale(size.scale)
            for variant in ScreenshotCaptureVariant.allCases {
                overlayView.setShowsBubbleUI(variant.showsBubbleUI)
                overlayView.setCollapsed(false, persist: false)
                fitWindow(keepingPalCenter: originalPalCenter)
                window.displayIfNeeded()
                let url = directory.appendingPathComponent("agentpal-\(palName)-\(size.rawValue)-\(variant.fileSuffix).png")
                overlayView.writeSnapshot(to: url)
                createdURLs.append(url)
            }
        }

        DebugLog.write("exported screenshot set count=\(createdURLs.count) dir=\(directory.path)")
        return createdURLs
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updatePanes()
            }
        }
        updatePanes()
    }

    private func startUsageTimer() {
        usageTimer?.invalidate()
        usageTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
            Task { [weak self] in
                await self?.reloadUsage()
            }
        }
        Task { await reloadUsage() }
    }

    private func updatePanes() {
        if screenshotModeEnabled {
            applyScreenshotModeBubbles()
            return
        }
        guard !isUpdating else { return }
        isUpdating = true
        let collector = collector
        let eventStore = eventStore
        let summarizer = summarizer

        Task {
            let result: (bubbles: [PaneBubble], paneCount: Int, error: String?) = await Task.detached(priority: .utility) {
                let panes: [TmuxPane]
                do {
                    panes = try collector.collect()
                } catch {
                    return (bubbles: [PaneBubble](), paneCount: 0, error: error.localizedDescription)
                }
                let events = eventStore.latestEventsByPane(maxAge: 30)
                let bubbles = panes.map { pane in
                    PaneBubble(
                        pane: pane,
                        summary: summarizer.summarize(pane, event: events[pane.paneId]),
                        lastEvent: events[pane.paneId]
                    )
                }
                return (bubbles: bubbles, paneCount: panes.count, error: nil)
            }.value

            isUpdating = false
            if screenshotModeEnabled {
                applyScreenshotModeBubbles()
                return
            }
            if let error = result.error {
                DebugLog.write("tmux collect failed: \(error)")
            }
            applyBubbles(result.bubbles, paneCount: result.paneCount)
        }
    }

    private func applyScreenshotModeBubbles() {
        let bubbles = Self.screenshotModeBubbles()
        overlayView.setShowsBubbleUI(true)
        applyBubbles(bubbles, paneCount: bubbles.count)
    }

    private func applyBubbles(_ bubbles: [PaneBubble], paneCount: Int) {
        overlayView.setBubbles(bubbles)
        fitWindow()
        if let snapshotPath = ProcessInfo.processInfo.environment["AGENTPAL_SNAPSHOT_PATH"] {
            overlayView.displayIfNeeded()
            overlayView.writeSnapshot(to: URL(fileURLWithPath: snapshotPath))
        }
        if lastLoggedBubbleCount != bubbles.count {
            DebugLog.write("updated panes=\(paneCount) bubbles=\(bubbles.count) frame=\(NSStringFromRect(window.frame))")
            lastLoggedBubbleCount = bubbles.count
        }
    }

    private func reloadUsage() async {
        let codexReader = codexUsageReader
        let claudeReader = claudeUsageReader
        async let codexSnapshot = Task.detached(priority: .utility) {
            await codexReader.readLatest()
        }.value
        async let claudeSnapshot = Task.detached(priority: .utility) {
            await claudeReader.readLatest()
        }.value
        let antigravityReader = antigravityUsageReader
        async let antigravityUsage = Task.detached(priority: .utility) {
            antigravityReader.read()
        }.value
        let goReader = openCodeGoUsageReader
        async let openCodeGo = Task.detached(priority: .utility) {
            await goReader.read()
        }.value
        let nextCodexSnapshot = await codexSnapshot
        let nextClaudeSnapshot = await claudeSnapshot
        let nextAntigravityUsage = await antigravityUsage
        let nextOpenCodeGoUsage = await openCodeGo
        onUsageChanged?(nextCodexSnapshot, nextClaudeSnapshot, nextAntigravityUsage, nextOpenCodeGoUsage)
        if overlayView.showsAnyUsage {
            overlayView.setUsageSnapshot(nextCodexSnapshot)
            overlayView.setClaudeUsageSnapshot(nextClaudeSnapshot)
            if case let .snapshot(geminiSnapshot) = nextAntigravityUsage {
                overlayView.setAntigravityUsageSnapshot(geminiSnapshot)
            } else {
                overlayView.setAntigravityUsageSnapshot(nil)
            }
            overlayView.setOpenCodeGoUsage(nextOpenCodeGoUsage)
        } else {
            overlayView.setUsageSnapshot(nil)
            overlayView.setClaudeUsageSnapshot(nil)
            overlayView.setAntigravityUsageSnapshot(nil)
            overlayView.setOpenCodeGoUsage(.notConfigured)
        }
        fitWindow()
        if let snapshotPath = ProcessInfo.processInfo.environment["AGENTPAL_SNAPSHOT_PATH"] {
            overlayView.writeSnapshot(to: URL(fileURLWithPath: snapshotPath))
        }
    }

    private func fitWindow() {
        fitWindow(keepingPalCenter: palAnchorScreenCenter ?? palScreenCenter())
    }

    private func fitWindow(keepingPalCenter palCenter: CGPoint) {
        updateBubbleLayout(forPalCenter: palCenter)
        applyPreferredFrame(keepingPalCenter: palCenter)
        palAnchorScreenCenter = clampToVisibleScreen()
        let visiblePalCenter = palScreenCenter()
        updateBubbleLayout(forPalCenter: visiblePalCenter)
        applyPreferredFrame(keepingPalCenter: visiblePalCenter)
        palAnchorScreenCenter = clampToVisibleScreen()
    }

    private func moveWindow(toScreenPoint screenPoint: CGPoint, palGrabOffset: CGPoint, horizontalDelta: CGFloat) {
        let pal = overlayView.palRectInBounds()
        let targetPalCenter = CGPoint(
            x: screenPoint.x - palGrabOffset.x + pal.width / 2,
            y: screenPoint.y - palGrabOffset.y + pal.height / 2
        )
        updateBubbleLayout(forPalCenter: targetPalCenter)
        applyPreferredFrame(keepingPalCenter: targetPalCenter)
        palAnchorScreenCenter = clampToVisibleScreen()
        overlayView.setDragging(horizontalDelta: horizontalDelta)
        saveFrame()
    }

    private func saveFrame() {
        UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: "overlayFrame")
    }

    @objc private func screenParametersDidChange() {
        palAnchorScreenCenter = clampToVisibleScreen()
        saveFrame()
    }

    @discardableResult
    private func clampToVisibleScreen() -> CGPoint {
        guard let screen = NSScreen.screens.first(where: { $0.visibleFrame.contains(palScreenCenter()) }) ?? NSScreen.main else {
            return palScreenCenter()
        }
        var frame = window.frame
        let visible = screen.visibleFrame
        let pal = overlayView.palRectInBounds()
        let palScreen = pal.offsetBy(dx: frame.minX, dy: frame.minY)
        if palScreen.minX < visible.minX {
            frame.origin.x += visible.minX - palScreen.minX
        }
        if palScreen.maxX > visible.maxX {
            frame.origin.x -= palScreen.maxX - visible.maxX
        }
        if palScreen.minY < visible.minY {
            frame.origin.y += visible.minY - palScreen.minY
        }
        if palScreen.maxY > visible.maxY {
            frame.origin.y -= palScreen.maxY - visible.maxY
        }
        window.setFrame(frame, display: true)
        return palScreenCenter()
    }

    private func applyPreferredFrame(keepingPalCenter palCenter: CGPoint) {
        let desired = overlayView.preferredSize()
        let palCenterInDesiredBounds = overlayView.palCenterInBounds(for: desired)
        var frame = window.frame
        frame.size = desired
        frame.origin.x = palCenter.x - palCenterInDesiredBounds.x
        frame.origin.y = palCenter.y - palCenterInDesiredBounds.y
        window.setFrame(frame, display: true)
    }

    private func updateBubbleLayout() {
        updateBubbleLayout(forPalCenter: palScreenCenter())
    }

    private func updateBubbleLayout(forPalCenter palCenter: CGPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.visibleFrame.contains(palCenter) }) ?? NSScreen.main else {
            return
        }
        overlayView.updateBubbleLayout(palCenter: palCenter, visibleFrame: screen.visibleFrame)
    }

    private func palScreenCenter() -> CGPoint {
        let pal = overlayView.palRectInBounds()
        return CGPoint(x: window.frame.minX + pal.midX, y: window.frame.minY + pal.midY)
    }

    private static func savedFrame() -> NSRect {
        if ProcessInfo.processInfo.environment["AGENTPAL_RESET_POSITION"] == "1" {
            return defaultFrame()
        }
        if let text = UserDefaults.standard.string(forKey: "overlayFrame") {
            let rect = NSRectFromString(text)
            if rect.width > 10, rect.height > 10 {
                return rect
            }
        }
        return defaultFrame()
    }

    private static func defaultFrame() -> NSRect {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSRect(x: screen.minX + 72, y: screen.maxY - 260, width: 408, height: 220)
    }

    private func sanitizedFileComponent(_ text: String) -> String {
        let lowered = text.lowercased()
        let scalars = lowered.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) {
                return Character(scalar)
            }
            return "-"
        }
        let joined = String(scalars)
        let collapsed = joined.replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
        let trimmed = collapsed.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? "default" : trimmed
    }

    private static func screenshotModeBubbles() -> [PaneBubble] {
        [
            screenshotBubble(
                paneId: "%s1",
                windowIndex: "1",
                paneIndex: "1",
                tool: .codex,
                active: true,
                title: "AgentPal",
                detail: "Track multiple coding AI panes",
                transcriptTail: "● Working (43s · esc to interrupt)"
            ),
            screenshotBubble(
                paneId: "%s2",
                windowIndex: "1",
                paneIndex: "2",
                tool: .claude,
                active: false,
                title: "Swift / AppKit",
                detail: "Menu bar overlay for tmux",
                transcriptTail: "Task complete"
            ),
            screenshotBubble(
                paneId: "%s3",
                windowIndex: "2",
                paneIndex: "1",
                tool: .copilot,
                active: false,
                title: "Screenshot mode",
                detail: "Safe demo bubbles for sharing",
                transcriptTail: "Task complete"
            ),
            screenshotBubble(
                paneId: "%s4",
                windowIndex: "2",
                paneIndex: "2",
                tool: .opencode,
                active: false,
                title: "Transparent PNG",
                detail: "Ready for blog posts and releases",
                transcriptTail: "Task complete"
            )
        ]
    }

    private static func screenshotBubble(
        paneId: String,
        windowIndex: String,
        paneIndex: String,
        tool: AiTool,
        active: Bool,
        title: String,
        detail: String,
        transcriptTail: String
    ) -> PaneBubble {
        let pane = TmuxPane(
            sessionName: "0",
            windowIndex: windowIndex,
            windowId: "@\(windowIndex)",
            windowName: "agentpal",
            paneIndex: paneIndex,
            paneId: paneId,
            panePid: "0",
            paneTty: "",
            currentCommand: tool.rawValue,
            currentPath: "/tmp/agentpal",
            active: active,
            title: title,
            commandLine: tool.rawValue,
            transcriptExcerpt: transcriptTail,
            transcriptTail: transcriptTail,
            tool: tool,
            status: active ? .selected : .idle
        )
        return PaneBubble(pane: pane, summary: "\(title)\n\(detail)")
    }
}

private enum ScreenshotCaptureVariant: CaseIterable {
    case bubbles
    case palOnly

    var fileSuffix: String {
        switch self {
        case .bubbles:
            return "bubbles"
        case .palOnly:
            return "pal-only"
        }
    }

    var showsBubbleUI: Bool {
        switch self {
        case .bubbles:
            return true
        case .palOnly:
            return false
        }
    }
}

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private enum BubbleHorizontalSide {
    case left
    case right
}

private enum BubbleVerticalSide {
    case above
    case below
}

private enum BubbleDensity {
    case regular
    case compact
    case singleLine
}

enum UsageRingDisplayMode: String, CaseIterable {
    case bars
    case labeled
    case rings
    case off

    func menuTitle(strings: AppStrings) -> String {
        switch self {
        case .bars: return strings.usageModeBars
        case .labeled: return strings.usageModeLabeled
        case .rings: return strings.usageModeRings
        case .off: return strings.usageModeOff
        }
    }
}


@MainActor
final class OverlayView: NSView {
    static let basePalSize = NSSize(width: 77, height: 85)
    static let bubbleWidth: CGFloat = 280
    static let regularBubbleHeight: CGFloat = 76
    static let compactBubbleHeight: CGFloat = 64
    static let singleLineBubbleHeight: CGFloat = 46
    static let padding: CGFloat = 14
    static let expandedEdgePadding: CGFloat = 4
    static let bubblePalGap: CGFloat = 8
    // Keep a small amount of transparent-top compensation, but leave enough
    // clearance that larger jump frames do not collide with the bubble stack.
    static let expandedTransparentTopCompensationRatio: CGFloat = 0.05
    static let collapsedBadgeSize: CGFloat = 28
    static let collapsedBadgeRightOutset: CGFloat = 32
    static let collapsedBadgeTopOutset: CGFloat = 14
    static let collapsedBadgeHorizontalAnchor: CGFloat = 0.72
    static let usageRingLabelOutset: CGFloat = 58
    static let usageRingModeDefaultsKey = "codexUsageRingMode"

    var onDrag: ((_ screenPoint: CGPoint, _ palGrabOffset: CGPoint, _ horizontalDelta: CGFloat) -> Void)?
    var onClickPane: ((TmuxPane) -> Void)?
    var onCollapseChanged: (() -> Void)?
    /// Fired when a pane finishes a run that nobody has acknowledged yet, so
    /// the controller can raise the overlay window once.
    var onAttentionRaised: (() -> Void)?

    private var bubbles: [PaneBubble] = []
    private var bubbleRects: [(NSRect, TmuxPane)] = []
    private var lastDragScreenPoint: NSPoint?
    private var dragGrabOffset: CGPoint?
    private var didDrag = false
    private var dragResetTimer: Timer?
    private var isHovering = false
    private var isDragging = false
    private var pendingBubbleClickPaneId: String?
    private var isCollapsed = ProcessInfo.processInfo.environment["AGENTPAL_COLLAPSED"] == "1"
        || UserDefaults.standard.bool(forKey: "bubblesCollapsed")
    private var animationState = "idle"
    private var lastHorizontalDragState = "running-right"
    private var frameIndex = 0
    private var framesByState: [String: [PalFrame]] = [:]
    private var animationTimer: Timer?
    private var palAssetConfig: PalAssetConfig
    private var palScale = PalSettings.displaySize.scale
    private let runClassifier = BubbleRunClassifier()
    private var runStatesByPaneId: [String: BubbleRunState] = [:]
    private var completedBubbleCount = 0
    private var highlightedPaneId: String?
    private var manuallyHighlightedPaneId: String?
    private var acknowledgedPaneIds: Set<String> = []
    private var bubbleHorizontalSide: BubbleHorizontalSide = .left
    private var bubbleVerticalSide: BubbleVerticalSide = .above
    private(set) var showsBubbleUI = true
    private(set) var usageRingMode = UsageRingDisplayMode(
        rawValue: UserDefaults.standard.string(forKey: usageRingModeDefaultsKey) ?? ""
    ) ?? .rings
    var showsUsageRings: Bool {
        usageRingMode == .rings || usageRingMode == .labeled
    }
    var showsUsageBars: Bool {
        usageRingMode == .bars
    }
    var showsAnyUsage: Bool {
        usageRingMode != .off
    }
    private var usageSnapshot: CodexUsageSnapshot?
    private var claudeUsageSnapshot: ClaudeUsageSnapshot?
    private var antigravityUsageSnapshot: AntigravityUsageSnapshot?
    private var openCodeGoUsage: OpenCodeGoUsageReader.Result = .notConfigured
    private var usageRingPalette = UsageRingPalette.default
    private let claudeRingPalette = UsageRingPalette.derived(from: UsageRingPalette.claudeBase)
    private let geminiRingPalette = UsageRingPalette.derived(from: UsageRingPalette.geminiBase)

    init(frame frameRect: NSRect = .zero, palAssetConfig: PalAssetConfig) {
        self.palAssetConfig = palAssetConfig
        super.init(frame: frameRect)
        wantsLayer = false
        reloadPalAssets()
        animationTimer = Timer.scheduledTimer(withTimeInterval: 0.24, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.advanceAnimation()
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect]
        addTrackingArea(NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var palSize: NSSize {
        NSSize(
            width: Self.basePalSize.width * palScale,
            height: Self.basePalSize.height * palScale
        )
    }

    static func size(forBubbleCount count: Int, collapsed: Bool, palSize: NSSize) -> NSSize {
        if collapsed {
            return NSSize(
                width: palSize.width + padding * 2 + collapsedBadgeRightOutset,
                height: palSize.height + padding * 2 + collapsedBadgeTopOutset
            )
        }
        return size(
            forBubbleCount: count,
            collapsed: collapsed,
            palSize: palSize,
            bubbleVerticalSide: .above
        )
    }

    private static func size(
        forBubbleCount count: Int,
        collapsed: Bool,
        palSize: NSSize,
        bubbleVerticalSide: BubbleVerticalSide
    ) -> NSSize {
        if collapsed {
            return NSSize(
                width: palSize.width + padding * 2 + collapsedBadgeRightOutset,
                height: palSize.height + padding * 2 + collapsedBadgeTopOutset
            )
        }
        let bubbleStackHeight = Self.bubbleStackHeight(for: count)
        let transparentTopCompensation = bubbleVerticalSide == .above
            ? expandedTransparentTopCompensation(for: palSize)
            : 0
        let height = palSize.height
            + bubbleStackHeight
            + padding * 2
            + bubblePalGap
            - transparentTopCompensation
        return NSSize(width: bubbleWidth + padding * 2, height: height)
    }

    static func expandedTransparentTopCompensation(for palSize: NSSize) -> CGFloat {
        palSize.height * expandedTransparentTopCompensationRatio
    }

    static func bubbleStackHeight(for count: Int) -> CGFloat {
        CGFloat(count) * bubbleHeight(for: count) + CGFloat(max(0, count - 1)) * bubbleGap(for: count)
    }

    static func bubbleHeight(for count: Int) -> CGFloat {
        switch density(for: count) {
        case .regular: regularBubbleHeight
        case .compact: compactBubbleHeight
        case .singleLine: singleLineBubbleHeight
        }
    }

    static func bubbleGap(for count: Int) -> CGFloat {
        density(for: count) == .singleLine ? 6 : 8
    }

    private static func density(for count: Int) -> BubbleDensity {
        if count >= 6 {
            return .singleLine
        }
        if count >= 4 {
            return .compact
        }
        return .regular
    }

    func preferredSize() -> NSSize {
        if !showsBubbleUI {
            let barsSize = usageBarsPanelSize()
            let barsRight = showsUsageBars && barsSize.width > 0 ? Self.usageBarsPalGap + barsSize.width : 0
            let contentHeight = max(palSize.height, showsUsageBars ? barsSize.height : 0)
            return NSSize(
                width: palSize.width + Self.padding * 2 + usageRingLabelWidth + barsRight,
                height: contentHeight + Self.padding * 2
            )
        }
        var size = Self.size(
            forBubbleCount: max(1, bubbles.count),
            collapsed: isCollapsed,
            palSize: palSize,
            bubbleVerticalSide: bubbleVerticalSide
        )
        if isCollapsed {
            size.width += usageRingLabelWidth
            if showsUsageBars {
                let barsSize = usageBarsPanelSize()
                let extraRight = max(0, Self.usageBarsPalGap + barsSize.width - Self.collapsedBadgeRightOutset)
                size.width += extraRight
                size.height = max(size.height, barsSize.height + Self.padding * 2)
            }
        } else if showsUsageBars {
            let barsSize = usageBarsPanelSize()
            if barsSize.width > 0 {
                let palAndBarsWidth = palSize.width + Self.usageBarsPalGap + barsSize.width + Self.expandedEdgePadding * 2
                size.width = max(size.width, palAndBarsWidth)
            }
        }
        return size
    }

    private static let usageBarsPalGap: CGFloat = 10

    private var usageRingLabelWidth: CGFloat {
        usageRingMode == .labeled ? Self.usageRingLabelOutset : 0
    }

    func updateBubbleLayout(palCenter: CGPoint, visibleFrame: NSRect) {
        guard showsBubbleUI, !isCollapsed else { return }
        let count = max(1, bubbles.count)
        let stackHeight = Self.bubbleStackHeight(for: count)
        let requiredHorizontal = Self.bubbleWidth + Self.padding * 2
        let requiredVertical = stackHeight + Self.padding
        let size = palSize
        bubbleHorizontalSide = palCenter.x - size.width / 2 - requiredHorizontal < visibleFrame.minX ? .right : .left
        bubbleVerticalSide = palCenter.y + size.height / 2 + requiredVertical > visibleFrame.maxY ? .below : .above
        if palCenter.y - size.height / 2 - requiredVertical < visibleFrame.minY {
            bubbleVerticalSide = .above
        }
        needsDisplay = true
    }

    func palRectInBounds() -> NSRect {
        palRect()
    }

    func palCenterInBounds() -> CGPoint {
        let pal = palRect()
        return CGPoint(x: pal.midX, y: pal.midY)
    }

    func palCenterInBounds(for size: NSSize) -> CGPoint {
        let pal = palRect(in: NSRect(origin: .zero, size: size))
        return CGPoint(x: pal.midX, y: pal.midY)
    }

    func reloadPalAssets(config: PalAssetConfig? = nil) {
        if let config {
            palAssetConfig = config
        }
        let loader = PalSpriteLoader(config: palAssetConfig)
        framesByState = loader.loadFrames()
        usageRingPalette = UsageRingPalette.derived(from: loader.dominantColor())
        DebugLog.write("pal assets loaded states=\(framesByState.keys.sorted().joined(separator: ","))")
        needsDisplay = true
    }

    func setPalScale(_ scale: CGFloat) {
        palScale = scale
        needsDisplay = true
    }

    var collapsedState: Bool {
        isCollapsed
    }

    func setCollapsed(_ collapsed: Bool, persist: Bool) {
        isCollapsed = collapsed
        if persist {
            UserDefaults.standard.set(isCollapsed, forKey: "bubblesCollapsed")
        }
        bubbleRects.removeAll()
        needsDisplay = true
        onCollapseChanged?()
    }

    func setShowsBubbleUI(_ showsBubbleUI: Bool) {
        self.showsBubbleUI = showsBubbleUI
        bubbleRects.removeAll()
        needsDisplay = true
        onCollapseChanged?()
    }

    func setUsageRingMode(_ usageRingMode: UsageRingDisplayMode, persist: Bool = true) {
        self.usageRingMode = usageRingMode
        if persist {
            UserDefaults.standard.set(usageRingMode.rawValue, forKey: Self.usageRingModeDefaultsKey)
        }
        needsDisplay = true
    }

    func setUsageSnapshot(_ snapshot: CodexUsageSnapshot?) {
        usageSnapshot = snapshot?.hasVisibleBuckets == true ? snapshot : nil
        needsDisplay = true
    }

    func setClaudeUsageSnapshot(_ snapshot: ClaudeUsageSnapshot?) {
        claudeUsageSnapshot = snapshot?.hasVisibleBuckets == true ? snapshot : nil
        needsDisplay = true
    }

    func setAntigravityUsageSnapshot(_ snapshot: AntigravityUsageSnapshot?) {
        antigravityUsageSnapshot = snapshot?.hasVisibleBuckets == true ? snapshot : nil
        needsDisplay = true
    }

    func setOpenCodeGoUsage(_ result: OpenCodeGoUsageReader.Result) {
        openCodeGoUsage = result
        needsDisplay = true
    }

    func setBubbles(_ bubbles: [PaneBubble]) {
        self.bubbles = bubbles.deduplicatedByPaneID().sorted { lhs, rhs in
            let leftSessionRank = lhs.pane.sessionName == "0" ? 0 : 1
            let rightSessionRank = rhs.pane.sessionName == "0" ? 0 : 1
            if leftSessionRank != rightSessionRank {
                return leftSessionRank < rightSessionRank
            }
            if lhs.pane.sessionName != rhs.pane.sessionName {
                return lhs.pane.sessionName < rhs.pane.sessionName
            }
            let leftWindow = Int(lhs.pane.windowIndex) ?? Int.max
            let rightWindow = Int(rhs.pane.windowIndex) ?? Int.max
            if leftWindow != rightWindow {
                return leftWindow < rightWindow
            }
            let leftPane = Int(lhs.pane.paneIndex) ?? Int.max
            let rightPane = Int(rhs.pane.paneIndex) ?? Int.max
            if leftPane != rightPane {
                return leftPane < rightPane
            }
            return lhs.pane.sessionName < rhs.pane.sessionName
        }
        let previousRunStates = runStatesByPaneId
        let nextRunStates = Dictionary(uniqueKeysWithValues: self.bubbles.map { bubble in
            (bubble.pane.paneId, runClassifier.classify(bubble))
        })
        runStatesByPaneId = nextRunStates
        for (paneId, state) in nextRunStates where state == .running && previousRunStates[paneId] != .running {
            acknowledgedPaneIds.remove(paneId)
        }
        let paneIds = Set(self.bubbles.map { $0.pane.paneId })
        acknowledgedPaneIds.formIntersection(paneIds)
        updateHighlightedPaneId()
        for bubble in self.bubbles where bubble.pane.active && runState(for: bubble) != .running {
            acknowledgedPaneIds.insert(bubble.pane.paneId)
        }
        completedBubbleCount = runStatesByPaneId.values.filter { $0 == .complete }.count
        let hasNewUnacknowledgedCompletion = nextRunStates.contains { paneId, state in
            state == .complete
                && previousRunStates[paneId] == .running
                && !acknowledgedPaneIds.contains(paneId)
        }
        if hasNewUnacknowledgedCompletion {
            onAttentionRaised?()
        }
        if bubbles.isEmpty {
            setAnimationState("waiting")
        } else if bubbles.contains(where: { $0.lastEvent?.event.contains("exited") == true || $0.lastEvent?.event.contains("died") == true }) {
            setAnimationState("failed")
        } else if bubbles.contains(where: { $0.pane.active }) {
            setAnimationState("review")
        } else {
            setAnimationState("idle")
        }
        needsDisplay = true
    }

    func setHighlightedPaneId(_ paneId: String, manual: Bool) {
        highlightedPaneId = paneId
        acknowledgedPaneIds.insert(paneId)
        if manual {
            manuallyHighlightedPaneId = paneId
        }
        needsDisplay = true
    }

    private func updateHighlightedPaneId() {
        let paneIds = Set(bubbles.map { $0.pane.paneId })
        if let manual = manuallyHighlightedPaneId, paneIds.contains(manual) {
            highlightedPaneId = manual
            return
        }
        manuallyHighlightedPaneId = nil
        highlightedPaneId = bubbles.first(where: { $0.pane.active })?.pane.paneId
    }

    func setDragging(horizontalDelta: CGFloat) {
        isDragging = true
        if horizontalDelta < -0.25 {
            lastHorizontalDragState = "running-left"
        } else if horizontalDelta > 0.25 {
            lastHorizontalDragState = "running-right"
        }
        animationState = lastHorizontalDragState
        dragResetTimer?.invalidate()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.clear(dirtyRect)
        super.draw(dirtyRect)
        if showsUsageRings && dirtyRect.intersects(palRect()) {
            drawUsageRings()
        }
        if dirtyRect.intersects(palRect()) {
            drawPal()
        }
        if showsUsageBars {
            let panelRect = usageBarsPanelRect()
            if panelRect.width > 0 && dirtyRect.intersects(panelRect) {
                drawUsageBars(in: panelRect)
            }
        }
        if !showsBubbleUI {
            return
        }
        if isCollapsed {
            if dirtyRect.intersects(collapsedBadgeRect()) {
                drawCollapsedBadge()
            }
        } else {
            drawBubbles(dirtyRect: dirtyRect)
        }
    }

    func writeSnapshot(to url: URL) {
        guard bounds.width > 0, bounds.height > 0,
              let representation = bitmapImageRepForCachingDisplay(in: bounds) else {
            return
        }
        cacheDisplay(in: bounds, to: representation)
        guard let data = representation.representation(using: .png, properties: [:]) else {
            return
        }
        try? data.write(to: url)
    }

    func usageRingTagBounds() -> [(label: String, rect: NSRect)] {
        if showsUsageBars {
            let panelRect = usageBarsPanelRect()
            guard panelRect.width > 0 else { return [] }
            return [(label: "usage-bars", rect: panelRect)]
        }
        return usageRings().map { ring in
            (
                label: ring.label,
                rect: usageRingTagRect(
                    label: ring.label,
                    bucket: ring.bucket,
                    center: ring.center,
                    radius: ring.radius,
                    yOffset: ring.labelYOffset
                )
            )
        }
    }

    private struct OverlayBarRow {
        let label: String
        let bucket: CodexUsageBucket?
        let labelColor: NSColor
        let observedAt: Date?
    }

    private func usageBarRows() -> [OverlayBarRow] {
        let antigravityResult: AntigravityUsageReader.Result = antigravityUsageSnapshot.map { .snapshot($0) } ?? .notConfigured
        let textRows = UsageTextRow.rows(
            codex: usageSnapshot,
            claude: claudeUsageSnapshot,
            antigravity: antigravityResult,
            openCodeGo: openCodeGoUsage
        )
        return textRows.map { row in
            let labelColor: NSColor
            switch row.kind {
            case .claude: labelColor = StatusBarLimitImage.claudeLabelColor
            case .gemini: labelColor = StatusBarLimitImage.geminiLabelColor
            case .codex: labelColor = StatusBarLimitImage.codexLabelColor
            case .openCodeGo: labelColor = StatusBarLimitImage.openCodeGoLabelColor
            }
            return OverlayBarRow(
                label: row.label,
                bucket: row.bucket,
                labelColor: labelColor,
                observedAt: row.observedAt
            )
        }
    }

    private struct UsageBarsMetrics {
        let font: NSFont
        let percentFont: NSFont
        let trackWidth: CGFloat
        let trackHeight: CGFloat
        let rowHeight: CGFloat
        let padX: CGFloat
        let padY: CGFloat
        let labelGap: CGFloat
        let percentGap: CGFloat
        let percentWidth: CGFloat
    }

    private func usageBarsMetrics() -> UsageBarsMetrics {
        let factor = min(max(palScale / 1.2, 1.0), 1.6)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10.5 * factor, weight: .semibold)
        let percentFont = NSFont.monospacedDigitSystemFont(ofSize: 10.0 * factor, weight: .medium)
        let percentWidth = ceil(NSString(string: "100%").size(withAttributes: [.font: percentFont]).width)
        return UsageBarsMetrics(
            font: font,
            percentFont: percentFont,
            trackWidth: 74 * factor,
            trackHeight: 5.5 * factor,
            rowHeight: 16.0 * factor,
            padX: 10.0 * factor,
            padY: 8.0 * factor,
            labelGap: 8.0 * factor,
            percentGap: 6.0 * factor,
            percentWidth: percentWidth
        )
    }

    private func usageBarsPanelSize() -> NSSize {
        guard showsUsageBars else { return .zero }
        let rows = usageBarRows()
        guard !rows.isEmpty else { return .zero }
        let metrics = usageBarsMetrics()
        let labelAttrs: [NSAttributedString.Key: Any] = [.font: metrics.font]
        let maxLabelWidth = rows.map { ceil(NSString(string: $0.label).size(withAttributes: labelAttrs).width) }.max() ?? 0
        let width = metrics.padX * 2 + maxLabelWidth + metrics.labelGap + metrics.trackWidth + metrics.percentGap + metrics.percentWidth
        let height = metrics.padY * 2 + CGFloat(rows.count) * metrics.rowHeight
        return NSSize(width: ceil(width), height: ceil(height))
    }

    private func usageBarsPanelRect() -> NSRect {
        let size = usageBarsPanelSize()
        guard size.width > 0, size.height > 0 else { return .zero }
        let pal = palRect()
        let originX = pal.maxX + Self.usageBarsPalGap
        let rawY = pal.midY - size.height / 2
        let originY = min(max(Self.padding * 0.5, rawY), max(Self.padding * 0.5, bounds.height - size.height - Self.padding * 0.5))
        return NSRect(x: originX, y: originY, width: size.width, height: size.height)
    }

    private func drawUsageBars(in panelRect: NSRect) {
        let rows = usageBarRows()
        guard !rows.isEmpty else { return }
        let metrics = usageBarsMetrics()

        // Translucent dark-glass card for crisp contrast on both light and dark wallpapers
        let cardPath = NSBezierPath(roundedRect: panelRect, xRadius: 10, yRadius: 10)
        NSColor(calibratedWhite: 0.08, alpha: 0.76).setFill()
        cardPath.fill()
        NSColor.white.withAlphaComponent(0.16).setStroke()
        cardPath.lineWidth = 1.0
        cardPath.stroke()

        let labelMeasureAttrs: [NSAttributedString.Key: Any] = [.font: metrics.font]
        let maxLabelWidth = rows.map { ceil(NSString(string: $0.label).size(withAttributes: labelMeasureAttrs).width) }.max() ?? 0
        let labelX = panelRect.minX + metrics.padX
        let trackX = labelX + maxLabelWidth + metrics.labelGap
        let percentX = trackX + metrics.trackWidth + metrics.percentGap

        let rightAlign = NSMutableParagraphStyle()
        rightAlign.alignment = .right

        for (index, row) in rows.enumerated() {
            let rowTop = panelRect.maxY - metrics.padY - CGFloat(index) * metrics.rowHeight
            let rowCenterY = rowTop - metrics.rowHeight / 2

            // Label on left (brand colored, matching StatusBarLimitImage)
            let labelAttrs: [NSAttributedString.Key: Any] = [
                .font: metrics.font,
                .foregroundColor: row.labelColor.withAlphaComponent(0.96)
            ]
            let labelSize = NSString(string: row.label).size(withAttributes: labelAttrs)
            NSString(string: row.label).draw(
                at: CGPoint(x: labelX, y: rowCenterY - labelSize.height / 2),
                withAttributes: labelAttrs
            )

            // Horizontal bar on right
            let trackRect = NSRect(
                x: trackX,
                y: rowCenterY - metrics.trackHeight / 2,
                width: metrics.trackWidth,
                height: metrics.trackHeight
            )
            let cornerRadius = metrics.trackHeight / 2
            NSColor.white.withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: trackRect, xRadius: cornerRadius, yRadius: cornerRadius).fill()

            let percentText: String
            if let bucket = row.bucket {
                let clamped = min(max(bucket.remainingPercent, 0), 100)
                let fillWidth = max(metrics.trackHeight, trackRect.width * CGFloat(clamped / 100.0))
                let fillRect = NSRect(x: trackRect.minX, y: trackRect.minY, width: fillWidth, height: trackRect.height)
                StatusBarLimitImage.barBaseColor.withAlphaComponent(0.95).setFill()
                NSBezierPath(roundedRect: fillRect, xRadius: cornerRadius, yRadius: cornerRadius).fill()

                if let observedAt = row.observedAt, let pace = bucket.paceRemainingPercent(at: observedAt) {
                    NSGraphicsContext.saveGraphicsState()
                    NSBezierPath(roundedRect: trackRect, xRadius: cornerRadius, yRadius: cornerRadius).addClip()
                    if let difference = UsagePaceDifference.between(remaining: clamped, pace: pace) {
                        (difference.kind == .overuse ? StatusBarLimitImage.overuseColor : StatusBarLimitImage.surplusColor).setFill()
                        NSRect(
                            x: trackRect.minX + trackRect.width * difference.lower / 100,
                            y: trackRect.minY,
                            width: trackRect.width * (difference.upper - difference.lower) / 100,
                            height: trackRect.height
                        ).fill()
                    }
                    let markerX = min(max(trackRect.minX + trackRect.width * pace / 100, trackRect.minX + 1), trackRect.maxX - 1)
                    NSColor.white.withAlphaComponent(0.85).setFill()
                    NSRect(x: markerX - 1.2, y: trackRect.minY, width: 2.4, height: trackRect.height).fill()
                    NSColor.black.withAlphaComponent(0.85).setFill()
                    NSRect(x: markerX - 0.6, y: trackRect.minY, width: 1.2, height: trackRect.height).fill()
                    NSGraphicsContext.restoreGraphicsState()
                }
                percentText = "\(Int(round(clamped)))%"
            } else {
                percentText = "--"
            }

            let percentAttrs: [NSAttributedString.Key: Any] = [
                .font: metrics.percentFont,
                .foregroundColor: NSColor.white.withAlphaComponent(row.bucket == nil ? 0.45 : 0.88),
                .paragraphStyle: rightAlign
            ]
            let percentSize = NSString(string: percentText).size(withAttributes: percentAttrs)
            NSString(string: percentText).draw(
                in: NSRect(x: percentX, y: rowCenterY - percentSize.height / 2, width: metrics.percentWidth, height: percentSize.height),
                withAttributes: percentAttrs
            )
        }
    }

    private func drawPal() {
        let palRect = palRect()
        let frames = framesByState[animationState] ?? framesByState["idle"] ?? []
        if let frame = frames.isEmpty ? nil : frames[frameIndex % frames.count] {
            frame.draw(in: palRect)
        } else {
            NSColor.systemGreen.withAlphaComponent(0.25).setFill()
            palRect.fill()
        }
    }

    private func drawUsageRings() {
        guard showsUsageRings else { return }
        let rings = usageRings()
        guard !rings.isEmpty else { return }
        for ring in rings {
            drawUsageRing(ring: ring)
        }
        clearUsageRingGap(rings: rings)
        if usageRingMode == .labeled {
            for ring in rings {
                drawUsageRingTag(ring.label, bucket: ring.bucket, center: ring.center, radius: ring.radius, color: ring.color, yOffset: ring.labelYOffset)
                drawUsageRingEndDot(ring: ring)
            }
        }
        for ring in rings { drawUsagePaceMarker(ring: ring) }
    }


    private struct DrawableUsageRing {
        let label: String
        let bucket: CodexUsageBucket
        let color: NSColor
        let observedAt: Date
        let center: CGPoint
        let radius: CGFloat
        let lineWidth: CGFloat
        let labelYOffset: CGFloat
    }

    private struct UsageRingSpec {
        let label: String
        let bucket: CodexUsageBucket
        let color: NSColor
        let observedAt: Date
    }

    /// Claude rings sit on the outside, Gemini rings in the middle, Codex rings on the inside.
    private func usageRingSpecs() -> [UsageRingSpec] {
        var specs: [UsageRingSpec] = []
        if let claudeUsageSnapshot {
            if let sevenDay = claudeUsageSnapshot.sevenDay {
                specs.append(UsageRingSpec(
                    label: sevenDay.label,
                    bucket: sevenDay,
                    color: claudeRingPalette.weekly,
                    observedAt: claudeUsageSnapshot.sevenDayObservedAt ?? claudeUsageSnapshot.observedAt
                ))
            }
            if let fiveHour = claudeUsageSnapshot.fiveHour {
                specs.append(UsageRingSpec(
                    label: fiveHour.label,
                    bucket: fiveHour,
                    color: claudeRingPalette.shortTerm,
                    observedAt: claudeUsageSnapshot.fiveHourObservedAt ?? claudeUsageSnapshot.observedAt
                ))
            }
        }
        if let antigravityUsageSnapshot {
            if let weekly = antigravityUsageSnapshot.weekly {
                specs.append(UsageRingSpec(
                    label: weekly.label,
                    bucket: weekly,
                    color: geminiRingPalette.weekly,
                    observedAt: antigravityUsageSnapshot.observedAt
                ))
            }
            if let fiveHour = antigravityUsageSnapshot.fiveHour {
                specs.append(UsageRingSpec(
                    label: fiveHour.label,
                    bucket: fiveHour,
                    color: geminiRingPalette.shortTerm,
                    observedAt: antigravityUsageSnapshot.observedAt
                ))
            }
        }
        if let usageSnapshot {
            if let monthly = usageSnapshot.monthly {
                specs.append(UsageRingSpec(
                    label: "M",
                    bucket: monthly,
                    color: usageRingPalette.monthly,
                    observedAt: usageSnapshot.observedAt
                ))
            }
            if let weekly = usageSnapshot.weekly {
                specs.append(UsageRingSpec(
                    label: "W",
                    bucket: weekly,
                    color: usageRingPalette.weekly,
                    observedAt: usageSnapshot.observedAt
                ))
            }
        }
        return specs
    }

    private func usageRings() -> [DrawableUsageRing] {
        let specs = usageRingSpecs()
        guard !specs.isEmpty else { return [] }
        let rect = palRect()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let baseRadius = min(rect.width, rect.height) / 2
        let count = CGFloat(specs.count)
        return specs.enumerated().map { index, spec in
            let depth = CGFloat(index)
            return DrawableUsageRing(
                label: spec.label,
                bucket: spec.bucket,
                color: spec.color,
                observedAt: spec.observedAt,
                center: center,
                radius: baseRadius - 0.5 - 5.5 * depth,
                lineWidth: max(2.6, 3.8 - 0.3 * depth),
                labelYOffset: 14.0 * (count / 2 - depth - 0.5)
            )
        }
    }

    private func drawUsageRing(ring: DrawableUsageRing) {
        drawUsageRingTrack(center: ring.center, radius: ring.radius, lineWidth: ring.lineWidth)
        let remaining = min(max(ring.bucket.remainingPercent, 0), 100)
        func stroke(from lower: Double, to upper: Double, color: NSColor, cap: NSBezierPath.LineCapStyle) {
            guard upper > lower else { return }
            let path = NSBezierPath()
            path.appendArc(withCenter: ring.center, radius: ring.radius,
                           startAngle: 247.5 - 315 * lower / 100,
                           endAngle: 247.5 - 315 * upper / 100, clockwise: true)
            color.setStroke()
            path.lineWidth = ring.lineWidth
            path.lineCapStyle = cap
            path.stroke()
        }
        if remaining > 0.1 {
            stroke(from: 0, to: remaining, color: ring.color.withAlphaComponent(0.96), cap: .round)
        }
        guard let difference = UsagePaceDifference.between(remaining: remaining, pace: ring.bucket.paceRemainingPercent(at: ring.observedAt)) else { return }
        if difference.kind == .overuse {
            stroke(from: difference.lower, to: difference.upper, color: .systemRed, cap: .butt)
            return
        }
        // Surplus: everything past the pace marker, including the rounded end cap, must be green only.
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        clipToUsageRingSectorPastPace(ring: ring, pace: difference.lower, extent: ring.lineWidth * 2)
        stroke(from: 0, to: remaining, color: .systemGreen, cap: .round)
    }

    /// Clips to the sector that starts at the pace angle and runs clockwise past the remaining end.
    private func clipToUsageRingSectorPastPace(ring: DrawableUsageRing, pace: Double, extent: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let sector = CGMutablePath()
        sector.move(to: ring.center)
        sector.addArc(center: ring.center, radius: ring.radius + extent,
                      startAngle: usageRingAngle(forRemainingPercent: pace),
                      endAngle: -110 * .pi / 180, clockwise: true)
        sector.closeSubpath()
        context.addPath(sector)
        context.clip()
    }

    private func drawUsageRingTrack(center: CGPoint, radius: CGFloat, lineWidth: CGFloat) {
        let track = NSBezierPath()
        track.appendArc(
            withCenter: center,
            radius: radius,
            startAngle: 247.5,
            endAngle: -67.5,
            clockwise: true
        )
        NSColor(calibratedWhite: 0.68, alpha: 0.34).setStroke()
        track.lineWidth = lineWidth
        track.lineCapStyle = .round
        track.stroke()
    }

    private func drawUsagePaceMarker(ring: DrawableUsageRing) {
        guard let paceRemaining = ring.bucket.paceRemainingPercent(at: ring.observedAt) else { return }
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let arc = CGMutablePath()
        arc.addArc(center: ring.center, radius: ring.radius, startAngle: 247.5 * .pi / 180,
                   endAngle: -67.5 * .pi / 180, clockwise: true)
        context.addPath(arc.copy(strokingWithWidth: ring.lineWidth, lineCap: .butt, lineJoin: .round, miterLimit: 10))
        context.clip()
        let angle = usageRingAngle(forRemainingPercent: paceRemaining)
        let innerRadius = ring.radius - ring.lineWidth / 2
        let outerRadius = ring.radius + ring.lineWidth / 2
        let inner = CGPoint(
            x: ring.center.x + cos(angle) * innerRadius,
            y: ring.center.y + sin(angle) * innerRadius
        )
        let outer = CGPoint(
            x: ring.center.x + cos(angle) * outerRadius,
            y: ring.center.y + sin(angle) * outerRadius
        )
        let backing = NSBezierPath()
        backing.move(to: inner)
        backing.line(to: outer)
        NSColor.white.withAlphaComponent(0.82).setStroke()
        backing.lineWidth = max(1.8, ring.lineWidth * 0.68)
        backing.lineCapStyle = .butt
        backing.stroke()

        let marker = NSBezierPath()
        marker.move(to: inner)
        marker.line(to: outer)
        NSColor.black.withAlphaComponent(0.72).setStroke()
        marker.lineWidth = max(1.0, ring.lineWidth * 0.36)
        marker.lineCapStyle = .butt
        marker.stroke()
    }

    private func usageRingAngle(forRemainingPercent remainingPercent: Double) -> CGFloat {
        let clamped = min(max(remainingPercent, 0.0), 100.0)
        return (247.5 - 315 * CGFloat(clamped / 100.0)) * .pi / 180.0
    }

    private func clearUsageRingGap(rings: [DrawableUsageRing]) {
        guard let context = NSGraphicsContext.current?.cgContext, !rings.isEmpty else { return }
        context.saveGState()
        context.setBlendMode(.clear)
        for ring in rings {
            let gap = NSBezierPath()
            gap.appendArc(withCenter: ring.center, radius: ring.radius, startAngle: 247.5, endAngle: 292.5, clockwise: false)
            gap.lineWidth = ring.lineWidth + 3.5
            gap.lineCapStyle = .butt
            gap.stroke()
        }
        context.restoreGState()
    }

    private func drawUsageRingEndDot(ring: DrawableUsageRing) {
        let remaining = ring.bucket.remainingPercent
        guard remaining > 0.1 else { return }
        let angle = usageRingAngle(forRemainingPercent: remaining)
        let point = CGPoint(x: ring.center.x + cos(angle) * ring.radius, y: ring.center.y + sin(angle) * ring.radius)
        let dotSize = max(3.0, ring.lineWidth + 0.8)
        let dotRect = NSRect(x: point.x - dotSize / 2, y: point.y - dotSize / 2, width: dotSize, height: dotSize)
        let dot = NSBezierPath(ovalIn: dotRect)
        ring.color.setFill()
        dot.fill()
        guard let difference = UsagePaceDifference.between(remaining: remaining, pace: ring.bucket.paceRemainingPercent(at: ring.observedAt)),
              difference.kind == .surplus,
              let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        clipToUsageRingSectorPastPace(ring: ring, pace: difference.lower, extent: dotSize)
        NSColor.systemGreen.setFill()
        dot.fill()
    }

    private func drawUsageRingTag(_ label: String, bucket: CodexUsageBucket, center: CGPoint, radius: CGFloat, color: NSColor, yOffset: CGFloat) {
        let text = usageRingTagText(label: label, bucket: bucket)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 7.5, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        let tagRect = usageRingTagRect(label: label, bucket: bucket, center: center, radius: radius, yOffset: yOffset)
        let background = NSBezierPath(roundedRect: tagRect, xRadius: 5, yRadius: 5)
        color.withAlphaComponent(0.96).setFill()
        background.fill()
        NSString(string: text).draw(
            at: CGPoint(
                x: tagRect.minX + Self.usageRingTagPadding.width,
                y: tagRect.minY + Self.usageRingTagPadding.height - 0.5
            ),
            withAttributes: attrs
        )
    }

    private func usageRingTagText(label: String, bucket: CodexUsageBucket) -> String {
        "\(label.replacingOccurrences(of: " ", with: "")) \(Int(round(bucket.remainingPercent)))%"
    }

    private func usageRingTagRect(label: String, bucket: CodexUsageBucket, center: CGPoint, radius: CGFloat, yOffset: CGFloat) -> NSRect {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 7.5, weight: .bold)
        ]
        let textSize = NSString(string: usageRingTagText(label: label, bucket: bucket)).size(withAttributes: attrs)
        let padding = Self.usageRingTagPadding
        return NSRect(
            x: center.x - radius - textSize.width - padding.width * 2 - 7,
            y: center.y + yOffset,
            width: textSize.width + padding.width * 2,
            height: textSize.height + padding.height * 2
        )
    }

    private static let usageRingTagPadding = NSSize(width: 5, height: 2.5)

    private func drawBubbles(dirtyRect: NSRect) {
        bubbleRects.removeAll()
        for (rect, bubble) in bubbleLayoutRects() {
            if dirtyRect.intersects(rect) {
                drawBubble(rect: rect, bubble: bubble, dirtyRect: dirtyRect)
            }
            bubbleRects.append((rect, bubble.pane))
        }
    }

    private func bubbleLayoutRects() -> [(NSRect, PaneBubble)] {
        let visibleBubbles = bubbles.isEmpty ? [placeholderBubble()] : bubbles
        let count = visibleBubbles.count
        let bubbleHeight = Self.bubbleHeight(for: count)
        let bubbleGap = Self.bubbleGap(for: count)
        let pal = palRect()
        let startX = bubbleHorizontalSide == .left
            ? pal.maxX - Self.bubbleWidth
            : pal.minX
        let firstY: CGFloat
        if bubbleVerticalSide == .above {
            let visualTop = pal.maxY - Self.expandedTransparentTopCompensation(for: palSize)
            firstY = visualTop + Self.bubblePalGap + Self.bubbleStackHeight(for: count) - bubbleHeight
        } else {
            firstY = pal.minY - Self.bubblePalGap - bubbleHeight
        }
        return visibleBubbles.enumerated().map { index, bubble in
            let y = firstY - CGFloat(index) * (bubbleHeight + bubbleGap)
            return (NSRect(x: startX, y: y, width: Self.bubbleWidth, height: bubbleHeight), bubble)
        }
    }

    private func drawBubble(rect: NSRect, bubble: PaneBubble, dirtyRect: NSRect) {
        let statusRect = statusRect(in: rect)
        if dirtyRect.width <= statusRect.width + 8,
           dirtyRect.height <= statusRect.height + 8,
           dirtyRect.intersects(statusRect.insetBy(dx: -2, dy: -2)) {
            drawStatus(in: statusRect, bubble: bubble)
            return
        }

        let path = NSBezierPath(roundedRect: rect, xRadius: 13, yRadius: 13)
        if isHighlighted(bubble) {
            NSColor(calibratedRed: 0.92, green: 1.0, blue: 0.94, alpha: 0.96).setFill()
        } else {
            NSColor.white.withAlphaComponent(0.92).setFill()
        }
        path.fill()
        if isHighlighted(bubble) {
            NSColor(calibratedRed: 0.15, green: 0.72, blue: 0.38, alpha: 0.34).setStroke()
        } else {
            NSColor.black.withAlphaComponent(0.10).setStroke()
        }
        path.lineWidth = 1
        path.stroke()

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: NSColor(calibratedWhite: 0.14, alpha: 1.0),
            .paragraphStyle: paragraph
        ]
        let parts = bubble.summary.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let headline = parts.first ?? bubble.summary
        let detail = parts.count > 1 ? parts[1] : ""
        let location = locationLabel(for: bubble.pane)
        let bubbleDensity = Self.density(for: max(1, bubbles.count))
        drawStatus(in: statusRect, bubble: bubble)

        if bubbleDensity == .singleLine {
            drawSingleLineBubbleText(
                headline: headline,
                detail: detail,
                in: rect,
                locationWidth: locationWidth(for: location),
                statusRect: statusRect
            )
            drawLocation(location, in: rect, statusRect: statusRect, paragraph: paragraph)
            return
        }

        let locationAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor(calibratedWhite: 0.50, alpha: 0.82),
            .paragraphStyle: paragraph
        ]
        let locationWidth = locationWidth(for: location)
        let locationRect = NSRect(x: statusRect.minX - 6 - locationWidth, y: rect.maxY - 24, width: locationWidth, height: 16)
        NSString(string: location).draw(in: locationRect, withAttributes: locationAttrs)

        let headlineRect = NSRect(x: rect.minX + 12, y: rect.maxY - 29, width: rect.width - 42 - locationWidth, height: 21)
        NSString(string: headline).draw(in: headlineRect, withAttributes: attrs)

        if !detail.isEmpty {
            let detailParagraph = NSMutableParagraphStyle()
            detailParagraph.lineBreakMode = .byTruncatingTail
            detailParagraph.lineSpacing = 1
            let detailAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .regular),
                .foregroundColor: NSColor(calibratedWhite: 0.45, alpha: 1.0),
                .paragraphStyle: detailParagraph
            ]
            let detailRect = detailRect(in: rect, density: bubbleDensity)
            let detailText = bubbleDensity == .compact
                ? NSString(string: detail)
                : detail.twoLineTruncated(width: detailRect.width, attributes: detailAttrs)
            detailText.draw(in: detailRect, withAttributes: detailAttrs)
        }
    }

    private func drawSingleLineBubbleText(
        headline: String,
        detail: String,
        in rect: NSRect,
        locationWidth: CGFloat,
        statusRect: NSRect
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let text = NSMutableAttributedString(
            string: headline,
            attributes: [
                .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
                .foregroundColor: NSColor(calibratedWhite: 0.14, alpha: 1.0),
                .paragraphStyle: paragraph
            ]
        )
        if !detail.isEmpty {
            text.append(NSAttributedString(
                string: " \(detail)",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .regular),
                    .foregroundColor: NSColor(calibratedWhite: 0.45, alpha: 1.0),
                    .paragraphStyle: paragraph
                ]
            ))
        }
        let textRect = NSRect(
            x: rect.minX + 12,
            y: rect.midY - 10,
            width: max(40, statusRect.minX - rect.minX - locationWidth - 30),
            height: 21
        )
        text.draw(in: textRect)
    }

    private func drawLocation(_ location: String, in rect: NSRect, statusRect: NSRect, paragraph: NSParagraphStyle) {
        let locationWidth = locationWidth(for: location)
        let locationAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor(calibratedWhite: 0.50, alpha: 0.82),
            .paragraphStyle: paragraph
        ]
        let locationRect = NSRect(x: statusRect.minX - 6 - locationWidth, y: rect.maxY - 24, width: locationWidth, height: 16)
        NSString(string: location).draw(in: locationRect, withAttributes: locationAttrs)
    }

    private func locationWidth(for location: String) -> CGFloat {
        let locationAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        ]
        return min(112, max(30, NSString(string: location).size(withAttributes: locationAttrs).width + 2))
    }

    private func detailRect(in rect: NSRect, density: BubbleDensity) -> NSRect {
        switch density {
        case .regular:
            return NSRect(x: rect.minX + 12, y: rect.minY + 10, width: rect.width - 24, height: 34)
        case .compact:
            return NSRect(x: rect.minX + 12, y: rect.minY + 11, width: rect.width - 24, height: 18)
        case .singleLine:
            return .zero
        }
    }

    private func drawStatus(in rect: NSRect, bubble: PaneBubble) {
        let state = runState(for: bubble)
        let path = NSBezierPath(ovalIn: rect)
        let green = NSColor(calibratedRed: 0.02, green: 0.72, blue: 0.28, alpha: 1)
        if state == .running {
            green.withAlphaComponent(0.16).setFill()
            path.fill()
            green.setStroke()
            let spinner = NSBezierPath()
            let start = CGFloat(frameIndex % 12) * 30
            spinner.appendArc(
                withCenter: NSPoint(x: rect.midX, y: rect.midY),
                radius: rect.width / 2 - 1.5,
                startAngle: start,
                endAngle: start + 250,
                clockwise: false
            )
            spinner.lineWidth = 2.2
            spinner.lineCapStyle = .round
            spinner.stroke()
            return
        }
        if isAcknowledged(bubble) {
            green.setFill()
            path.fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .bold),
                .foregroundColor: NSColor.white
            ]
            NSString(string: "✓").draw(in: rect.insetBy(dx: 3.2, dy: 0.9), withAttributes: attrs)
            return
        }

        let dotRect = rect.insetBy(dx: 3.5, dy: 3.5)
        green.setFill()
        NSBezierPath(ovalIn: dotRect).fill()
    }

    private func drawCollapsedBadge() {
        let count = completedAwaitingCount()
        let rect = collapsedBadgeRect()
        let path = NSBezierPath(ovalIn: rect)
        NSColor(calibratedRed: 0.04, green: 0.63, blue: 0.25, alpha: 1).setFill()
        path.fill()
        let text = "\(count)"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let size = NSString(string: text).size(withAttributes: attrs)
        let textRect = NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2 - 0.5, width: size.width, height: size.height)
        NSString(string: text).draw(in: textRect, withAttributes: attrs)
    }

    private func locationLabel(for pane: TmuxPane) -> String {
        if pane.paneId == "%placeholder" {
            return ""
        }
        if pane.sessionName == "0" {
            return "\(pane.windowIndex).\(pane.paneIndex)"
        }
        return "\(pane.sessionName):\(pane.windowIndex).\(pane.paneIndex)"
    }

    private func placeholderBubble() -> PaneBubble {
        let pane = TmuxPane(
            sessionName: "",
            windowIndex: "",
            windowId: "",
            windowName: "tmux",
            paneIndex: "",
            paneId: "%placeholder",
            panePid: "",
            paneTty: "",
            currentCommand: "",
            currentPath: "",
            active: false,
            title: "",
            commandLine: "",
            tool: .codex,
            status: .idle
        )
        return PaneBubble(pane: pane, summary: PalSettings.strings.waitingForTmuxPanes)
    }

    private func palRect() -> NSRect {
        palRect(in: bounds)
    }

    private func palRect(in bounds: NSRect) -> NSRect {
        let size = palSize
        if !showsBubbleUI {
            let originY = max(Self.padding, (bounds.height - size.height) / 2)
            return NSRect(x: Self.padding + usageRingLabelWidth, y: originY, width: size.width, height: size.height)
        }
        if isCollapsed {
            let originY = max(Self.padding, (bounds.height - size.height) / 2)
            return NSRect(x: Self.padding + usageRingLabelWidth, y: originY, width: size.width, height: size.height)
        }
        let barsRight = showsUsageBars && usageBarsPanelSize().width > 0
            ? Self.usageBarsPalGap + usageBarsPanelSize().width
            : 0
        let x = bubbleHorizontalSide == .left
            ? max(Self.expandedEdgePadding, bounds.width - Self.expandedEdgePadding - size.width - barsRight)
            : Self.expandedEdgePadding
        let y = bubbleVerticalSide == .above
            ? Self.padding
            : bounds.height - Self.padding - size.height
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func toggleCollapsed() {
        isCollapsed.toggle()
        UserDefaults.standard.set(isCollapsed, forKey: "bubblesCollapsed")
        bubbleRects.removeAll()
        needsDisplay = true
        onCollapseChanged?()
    }

    private func completedAwaitingCount() -> Int {
        completedBubbleCount
    }

    private func runState(for bubble: PaneBubble) -> BubbleRunState {
        runStatesByPaneId[bubble.pane.paneId] ?? .complete
    }

    private func isHighlighted(_ bubble: PaneBubble) -> Bool {
        highlightedPaneId == bubble.pane.paneId
    }

    private func isAcknowledged(_ bubble: PaneBubble) -> Bool {
        acknowledgedPaneIds.contains(bubble.pane.paneId)
    }

    private func advanceAnimation() {
        frameIndex += 1
        if isDragging {
            animationState = lastHorizontalDragState
        } else if isHovering {
            animationState = "jumping"
        }
        setNeedsDisplay(palRect())
        if isCollapsed {
            setNeedsDisplay(collapsedBadgeRect())
        } else {
            for (rect, bubble) in bubbleLayoutRects() where runState(for: bubble) == .running {
                setNeedsDisplay(statusRect(in: rect).insetBy(dx: -2, dy: -2))
            }
        }
    }

    private func statusRect(in bubbleRect: NSRect) -> NSRect {
        let statusSize: CGFloat = 16
        return NSRect(x: bubbleRect.maxX - 12 - statusSize, y: bubbleRect.maxY - 24, width: statusSize, height: statusSize)
    }

    private func collapsedBadgeRect() -> NSRect {
        let pal = palRect()
        let badgeSize = Self.collapsedBadgeSize
        return NSRect(
            x: pal.minX + palSize.width * Self.collapsedBadgeHorizontalAnchor,
            y: pal.maxY - badgeSize + Self.collapsedBadgeTopOutset,
            width: badgeSize,
            height: badgeSize
        )
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        setHovering()
    }

    override func mouseMoved(with event: NSEvent) {
        isHovering = true
        setHovering()
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        setAnimationState(restingAnimationState())
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isHovering = false
        didDrag = false
        let point = convert(event.locationInWindow, from: nil)
        if let bubble = bubble(at: point) {
            pendingBubbleClickPaneId = bubble.pane.paneId
            dragGrabOffset = nil
            lastDragScreenPoint = nil
            return
        }
        pendingBubbleClickPaneId = nil
        let isInsidePalOrBars = palRect().contains(point) || (showsUsageBars && usageBarsPanelRect().contains(point))
        guard isInsidePalOrBars else {
            dragGrabOffset = nil
            return
        }
        let screenPoint = NSEvent.mouseLocation
        lastDragScreenPoint = screenPoint
        let pal = palRect()
        dragGrabOffset = CGPoint(x: point.x - pal.minX, y: point.y - pal.minY)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let previous = lastDragScreenPoint, let grabOffset = dragGrabOffset else { return }
        let current = NSEvent.mouseLocation
        let horizontalDelta = current.x - previous.x
        let verticalDelta = current.y - previous.y
        if hypot(horizontalDelta, verticalDelta) > 0.5 {
            didDrag = true
        }
        lastDragScreenPoint = current
        onDrag?(current, grabOffset, horizontalDelta)
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !didDrag {
            let isInsidePalOrBars = palRect().contains(point) || (showsUsageBars && usageBarsPanelRect().contains(point))
            if let bubble = bubble(at: point) {
                let shouldAcceptClick = pendingBubbleClickPaneId == nil || pendingBubbleClickPaneId == bubble.pane.paneId
                if shouldAcceptClick {
                    onClickPane?(bubble.pane)
                }
            } else if pendingBubbleClickPaneId == nil, isInsidePalOrBars {
                toggleCollapsed()
            }
        }
        pendingBubbleClickPaneId = nil
        lastDragScreenPoint = nil
        dragGrabOffset = nil
        isDragging = false
        dragResetTimer?.invalidate()
        dragResetTimer = nil
        isHovering = true
        setHovering()
    }

    private func setHovering() {
        guard !isDragging else { return }
        animationState = "jumping"
        needsDisplay = true
    }

    private func setAnimationState(_ state: String) {
        guard !isDragging else { return }
        animationState = state
    }

    private func restingAnimationState() -> String {
        if bubbles.isEmpty {
            return "waiting"
        }
        if bubbles.contains(where: { $0.lastEvent?.event.contains("exited") == true || $0.lastEvent?.event.contains("died") == true }) {
            return "failed"
        }
        if bubbles.contains(where: { $0.pane.active }) {
            return "review"
        }
        return "idle"
    }

    private func bubble(at point: CGPoint) -> PaneBubble? {
        guard showsBubbleUI, !isCollapsed else {
            return nil
        }
        return bubbleLayoutRects().first { rect, bubble in
            rect.contains(point) && bubble.pane.paneId != "%placeholder"
        }?.1
    }
}

enum TerminalActivator {
    static func activatePreferredTerminal(for pane: TmuxPane? = nil) {
        let candidates = NSWorkspace.shared.runningApplications.filter { app in
            let name = app.localizedName?.lowercased() ?? ""
            let bundleId = app.bundleIdentifier?.lowercased() ?? ""
            return name.contains("ghostty")
                || bundleId.contains("ghostty")
                || name.contains("terminal")
                || bundleId == "com.apple.terminal"
                || name.contains("iterm")
                || bundleId.contains("iterm")
        }

        let preferred = candidates.first { app in
            let name = app.localizedName?.lowercased() ?? ""
            let bundleId = app.bundleIdentifier?.lowercased() ?? ""
            return name.contains("ghostty") || bundleId.contains("ghostty")
        } ?? candidates.first

        if let preferred {
            let name = preferred.localizedName?.lowercased() ?? ""
            let bundleId = preferred.bundleIdentifier?.lowercased() ?? ""
            if name.contains("ghostty") || bundleId.contains("ghostty") {
                if activateGhosttyByAppleScript(tabPrefix: ghosttyTabPrefix(for: pane)) {
                    return
                }
            }
            preferred.activate(options: [])
        }
    }

    private static func ghosttyTabPrefix(for pane: TmuxPane?) -> String? {
        guard let pane else {
            return nil
        }
        return pane.sessionName == TmuxCollector.herdrSessionName ? "herdr" : "tmux"
    }

    private static func activateGhosttyByAppleScript(tabPrefix: String?) -> Bool {
        var error: NSDictionary?
        let script: String
        if let tabPrefix {
            script = """
            tell application "Ghostty"
                set targetWindowId to missing value
                set targetTabId to missing value
                repeat with ghosttyWindow in windows
                    repeat with ghosttyTab in tabs of ghosttyWindow
                        if name of ghosttyTab starts with "\(tabPrefix)" then
                            set targetWindowId to id of ghosttyWindow as text
                            set targetTabId to id of ghosttyTab as text
                            exit repeat
                        end if
                    end repeat
                    if targetWindowId is not missing value then exit repeat
                end repeat
                if targetWindowId is not missing value then
                    set targetWindow to first window whose id is targetWindowId
                    set targetTab to first tab of targetWindow whose id is targetTabId
                    select tab targetTab
                    activate window targetWindow
                    return true
                end if
            end tell
            return false
            """
        } else {
            script = #"tell application "Ghostty" to activate"#
        }
        if runOsaScript(script) {
            return true
        }
        NSAppleScript(source: script)?.executeAndReturnError(&error)
        if let error {
            DebugLog.write("ghostty tab activation failed: \(error)")
            return false
        }
        return true
    }

    private static func runOsaScript(_ script: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = script
            .split(separator: "\n", omittingEmptySubsequences: true)
            .flatMap { ["-e", String($0)] }
        process.standardOutput = Pipe()
        let error = Pipe()
        process.standardError = error
        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                let outputData = (process.standardOutput as? Pipe)?.fileHandleForReading.readDataToEndOfFile() ?? Data()
                let output = String(data: outputData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return output != "false"
            }
            let data = error.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: data, encoding: .utf8) ?? "osascript failed"
            DebugLog.write("ghostty tab osascript failed: \(message.trimmingCharacters(in: .whitespacesAndNewlines))")
            return false
        } catch {
            DebugLog.write("ghostty tab osascript failed: \(error.localizedDescription)")
            return false
        }
    }
}

private extension String {
    func twoLineTruncated(width: CGFloat, attributes: [NSAttributedString.Key: Any]) -> NSString {
        let text = NSString(string: self)
        let words = self.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard words.count > 1 else {
            return text
        }

        var firstLine = ""
        var secondLine = ""
        var onSecondLine = false
        for word in words {
            let candidate = onSecondLine
                ? [secondLine, word].filter { !$0.isEmpty }.joined(separator: " ")
                : [firstLine, word].filter { !$0.isEmpty }.joined(separator: " ")
            let measured = NSString(string: candidate).size(withAttributes: attributes).width
            if measured <= width {
                if onSecondLine {
                    secondLine = candidate
                } else {
                    firstLine = candidate
                }
                continue
            }

            if !onSecondLine {
                onSecondLine = true
                secondLine = word
                continue
            }
            return NSString(string: "\(firstLine)\n\(secondLine)…")
        }

        if secondLine.isEmpty {
            return NSString(string: firstLine)
        }
        return NSString(string: "\(firstLine)\n\(secondLine)")
    }
}

struct PalFrame {
    let image: NSImage

    func draw(in rect: NSRect) {
        image.draw(in: rect)
    }
}

struct PalSpriteLoader {
    let config: PalAssetConfig
    let cellWidth: CGFloat = 192
    let cellHeight: CGFloat = 208

    func loadFrames() -> [String: [PalFrame]] {
        DebugLog.write("loading pal spritesheet=\(config.spritesheetURL.path)")
        guard let sheet = NSImage(contentsOf: config.spritesheetURL),
              let cgImage = sheet.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return [:]
        }

        var result: [String: [PalFrame]] = [:]
        for row in config.loadRows() {
            var frames: [PalFrame] = []
            for frame in 0..<row.frames {
                let crop = CGRect(x: CGFloat(frame) * cellWidth, y: CGFloat(row.row) * cellHeight, width: cellWidth, height: cellHeight)
                if let cropped = cgImage.cropping(to: crop) {
                    let image = NSImage(cgImage: cropped, size: NSSize(width: cellWidth, height: cellHeight))
                    frames.append(PalFrame(image: image))
                }
            }
            result[row.state] = frames
        }
        return result
    }

    func dominantColor() -> NSColor {
        guard let sheet = NSImage(contentsOf: config.spritesheetURL),
              let cgImage = sheet.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = Self.rgbaContext(width: cgImage.width, height: cgImage.height) else {
            return UsageRingPalette.defaultBase
        }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        guard let raw = context.data else {
            return UsageRingPalette.defaultBase
        }
        let bytes = raw.bindMemory(to: UInt8.self, capacity: cgImage.width * cgImage.height * 4)
        let bytesPerPixel = 4
        let bytesPerRow = context.bytesPerRow
        let width = cgImage.width
        let height = cgImage.height
        var preferredBuckets: [String: (red: CGFloat, green: CGFloat, blue: CGFloat, count: Int)] = [:]
        var fallbackBuckets: [String: (red: CGFloat, green: CGFloat, blue: CGFloat, count: Int)] = [:]
        let step = max(8, min(width, height) / 90)

        for y in stride(from: 0, to: height, by: step) {
            for x in stride(from: 0, to: width, by: step) {
                let offset = y * bytesPerRow + x * bytesPerPixel
                guard bytesPerPixel >= 4 else { continue }
                let red = CGFloat(bytes[offset]) / 255.0
                let green = CGFloat(bytes[offset + 1]) / 255.0
                let blue = CGFloat(bytes[offset + 2]) / 255.0
                let alpha = CGFloat(bytes[offset + 3]) / 255.0
                guard alpha > 0.35 else { continue }
                let maxComponent = max(red, green, blue)
                let minComponent = min(red, green, blue)
                let saturation = maxComponent == 0 ? 0 : (maxComponent - minComponent) / maxComponent
                guard saturation > 0.16, maxComponent > 0.20, maxComponent < 0.96 else { continue }
                Self.addSample(red: red, green: green, blue: blue, to: &fallbackBuckets)
                if !Self.isLikelyHumanTone(red: red, green: green, blue: blue, saturation: saturation, brightness: maxComponent) {
                    Self.addSample(red: red, green: green, blue: blue, to: &preferredBuckets)
                }
            }
        }

        let buckets = preferredBuckets.isEmpty ? fallbackBuckets : preferredBuckets
        guard let dominant = buckets.values.max(by: { $0.count < $1.count }), dominant.count > 0 else {
            return UsageRingPalette.defaultBase
        }
        return NSColor(
            calibratedRed: dominant.red / CGFloat(dominant.count),
            green: dominant.green / CGFloat(dominant.count),
            blue: dominant.blue / CGFloat(dominant.count),
            alpha: 1.0
        )
    }

    private static func addSample(
        red: CGFloat,
        green: CGFloat,
        blue: CGFloat,
        to buckets: inout [String: (red: CGFloat, green: CGFloat, blue: CGFloat, count: Int)]
    ) {
        let key = "\(Int(red * 5))-\(Int(green * 5))-\(Int(blue * 5))"
        let current = buckets[key] ?? (0, 0, 0, 0)
        buckets[key] = (
            current.red + red,
            current.green + green,
            current.blue + blue,
            current.count + 1
        )
    }

    private static func isLikelyHumanTone(
        red: CGFloat,
        green: CGFloat,
        blue: CGFloat,
        saturation: CGFloat,
        brightness: CGFloat
    ) -> Bool {
        let hue = hue(red: red, green: green, blue: blue)
        let warmHue = hue <= 0.13 || hue >= 0.97
        let humanWarmRamp = warmHue
            && red >= green
            && green >= blue
            && saturation >= 0.12
            && saturation <= 0.82
            && brightness >= 0.16
            && brightness <= 0.96
        return humanWarmRamp
    }

    private static func hue(red: CGFloat, green: CGFloat, blue: CGFloat) -> CGFloat {
        let maxComponent = max(red, green, blue)
        let minComponent = min(red, green, blue)
        let delta = maxComponent - minComponent
        guard delta > 0 else { return 0 }
        let rawHue: CGFloat
        if maxComponent == red {
            rawHue = ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
        } else if maxComponent == green {
            rawHue = (blue - red) / delta + 2
        } else {
            rawHue = (red - green) / delta + 4
        }
        let normalized = rawHue / 6
        return normalized < 0 ? normalized + 1 : normalized
    }

    private static func rgbaContext(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }
}

struct UsageRingPalette {
    static let defaultBase = NSColor(calibratedRed: 0.18, green: 0.70, blue: 0.58, alpha: 1)
    // Anthropic brand coral (#D97757) so Claude rings read distinctly from
    // the pal-derived Codex rings.
    static let claudeBase = NSColor(calibratedRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
    // Gemini cyan-blue (#4DB6FF) for Antigravity Gemini quota rings and bars.
    static let geminiBase = NSColor(calibratedRed: 77 / 255, green: 182 / 255, blue: 1.0, alpha: 1)
    static let `default` = UsageRingPalette.derived(from: defaultBase)

    let outer: NSColor
    let weekly: NSColor
    let monthly: NSColor
    let shortTerm: NSColor

    static func derived(from color: NSColor) -> UsageRingPalette {
        let rgb = color.usingColorSpace(.deviceRGB) ?? defaultBase
        let hue = rgb.hueComponent
        let saturation = min(max(rgb.saturationComponent, 0.34), 0.86)
        let brightness = min(max(rgb.brightnessComponent, 0.40), 0.86)
        return UsageRingPalette(
            outer: NSColor(
                calibratedHue: hue,
                saturation: min(0.92, max(0.58, saturation * 1.08)),
                brightness: min(0.70, max(0.50, brightness * 0.72)),
                alpha: 1.0
            ),
            weekly: NSColor(
                calibratedHue: hue,
                saturation: min(0.82, max(0.42, saturation * 0.78)),
                brightness: min(0.88, max(0.66, brightness * 1.08)),
                alpha: 1.0
            ),
            monthly: NSColor(
                calibratedHue: hue,
                saturation: min(0.92, max(0.58, saturation * 1.08)),
                brightness: min(0.70, max(0.50, brightness * 0.72)),
                alpha: 1.0
            ),
            shortTerm: NSColor(
                calibratedHue: hue,
                saturation: min(0.64, max(0.30, saturation * 0.52)),
                brightness: 0.96,
                alpha: 1.0
            )
        )
    }
}

final class AppServerManager {
    private var process: Process?

    func startIfAvailable() {
        guard process == nil else { return }
        let codexCandidates = [
            ProcessInfo.processInfo.environment["AGENTPAL_CODEX_PATH"],
            Self.findExecutable("codex"),
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex"
        ].compactMap { $0 }
        guard let codexPath = codexCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: codexPath)
        process.arguments = [
            "app-server",
            "--listen", "ws://127.0.0.1:17387",
            "-c", "model=\"gpt-5.5\"",
            "-c", "model_reasoning_effort=\"low\""
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            self.process = process
            DebugLog.write("codex app-server started pid=\(process.processIdentifier)")
        } catch {
            self.process = nil
            DebugLog.write("codex app-server failed: \(error.localizedDescription)")
        }
    }

    func stop() {
        process?.terminate()
        process = nil
    }

    private static func findExecutable(_ name: String) -> String? {
        let paths = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        return paths
            .map { URL(fileURLWithPath: $0).appendingPathComponent(name).path }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

enum DebugLog {
    private static let url = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/agentpal.debug.log")

    static func write(_ message: String) {
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            if let handle = try? FileHandle(forWritingTo: url) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            }
        } else {
            try? data.write(to: url)
        }
    }
}
