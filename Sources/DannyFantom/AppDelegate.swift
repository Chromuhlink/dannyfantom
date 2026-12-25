import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let state = AppState()
    private var mainWindow: NSWindow?
    private var preferencesWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        buildMainMenu()
        setupStatusItem()

        state.onSnapshotUpdate = { [weak self] in
            self?.updateStatusItem()
        }
        state.openPreferencesHandler = { [weak self] in
            self?.showPreferences()
        }
        state.closePreferencesHandler = { [weak self] in
            self?.preferencesWindow?.close()
        }

        showMainWindow()
        updateStatusItem()
        scheduleDebugHooks()
    }

    /// Hidden developer helpers driven by environment variables:
    ///   DANNYFANTOM_INSTALL_HELPER_ON_LAUNCH=1  trigger the helper installer
    ///   DANNYFANTOM_SNAPSHOT=/path.png [+ DANNYFANTOM_SNAPSHOT_MODE=prefs,
    ///     DANNYFANTOM_SNAPSHOT_PREVIEW=1, DANNYFANTOM_SNAPSHOT_EXIT=1]
    ///   DANNYFANTOM_SMOKE_FAN=<index>  control a fan at min+200 RPM for a few
    ///     seconds, then restore the previous state and quit.
    private func scheduleDebugHooks() {
        let env = ProcessInfo.processInfo.environment

        if env["DANNYFANTOM_INSTALL_HELPER_ON_LAUNCH"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.state.installHelper()
            }
        }

        if let smokeValue = env["DANNYFANTOM_SMOKE_FAN"], let smokeFan = Int(smokeValue) {
            let originalConfigs = state.configs
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                self?.state.applySmokeConfig(fanIndex: smokeFan)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 7.0) { [weak self] in
                guard let self = self else { return }
                self.state.configs = originalConfigs
                NSApp.terminate(nil)
            }
        }

        guard let path = env["DANNYFANTOM_SNAPSHOT"], !path.isEmpty else {
            return
        }
        let snapshotPreferences = env["DANNYFANTOM_SNAPSHOT_MODE"] == "prefs"
        let previewConfigs = env["DANNYFANTOM_SNAPSHOT_PREVIEW"] == "1"
        if snapshotPreferences {
            showPreferences()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self = self else { return }
            var originalConfigs: [String: FanConfig]? = nil
            if previewConfigs && !snapshotPreferences {
                originalConfigs = self.state.configs
                self.state.applySnapshotPreviewConfigs()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                let window = snapshotPreferences ? self.preferencesWindow : self.mainWindow
                if let contentView = window?.contentView {
                    let bounds = contentView.bounds
                    if let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) {
                        contentView.cacheDisplay(in: bounds, to: rep)
                        if let data = rep.representation(using: .png, properties: [:]) {
                            try? data.write(to: URL(fileURLWithPath: path))
                        }
                    }
                }
                if let originalConfigs = originalConfigs {
                    self.state.configs = originalConfigs
                }
                if ProcessInfo.processInfo.environment["DANNYFANTOM_SNAPSHOT_EXIT"] == "1" {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        state.shutdown()
    }

    // MARK: Windows

    private func makeMainWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: ContentView(state: state))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Danny Fantom"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 1180, height: 900))
        window.minSize = NSSize(width: 1020, height: 860)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("DannyFantomMainWindow")
        return window
    }

    @objc func showMainWindow() {
        if mainWindow == nil {
            mainWindow = makeMainWindow()
        }
        NSApp.activate(ignoringOtherApps: true)
        mainWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func showMainWindowAction() {
        showMainWindow()
    }

    @objc private func showPreferencesAction() {
        showPreferences()
    }

    private func showPreferences() {
        if preferencesWindow == nil {
            let hosting = NSHostingController(rootView: PreferencesView(state: state))
            let window = NSWindow(contentViewController: hosting)
            window.title = "Preferences"
            window.styleMask = [.titled, .closable]
            window.setContentSize(NSSize(width: 560, height: 650))
            window.isReleasedWhenClosed = false
            window.center()
            preferencesWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        preferencesWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: Main menu

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu

        let about = NSMenuItem(title: "About Danny Fantom", action: #selector(showAboutAction), keyEquivalent: "")
        about.target = self
        appMenu.addItem(about)
        appMenu.addItem(.separator())

        let prefs = NSMenuItem(title: "Preferences…", action: #selector(showPreferencesAction), keyEquivalent: ",")
        prefs.target = self
        appMenu.addItem(prefs)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Hide Danny Fantom", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(NSMenuItem(title: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit Danny Fantom", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editItem.submenu = editMenu
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))

        let windowItem = NSMenuItem()
        mainMenu.addItem(windowItem)
        let windowMenu = NSMenu(title: "Window")
        windowItem.submenu = windowMenu
        windowMenu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenu.addItem(NSMenuItem(title: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: ""))
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func showAboutAction() {
        NSApp.activate(ignoringOtherApps: true)
        let credits = NSAttributedString(
            string: "Local SMC fan and temperature control for Apple Silicon.\nNot affiliated with CrystalIDEA.",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Danny Fantom",
            .applicationVersion: "1.0.0",
            .credits: credits,
        ])
    }

    // MARK: Menu bar item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: "Danny Fantom")
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            button.toolTip = "Danny Fantom"
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        statusMenu = menu
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        var parts: [String] = []
        if state.settings.menuBarShowTemp, let hottest = state.hottestTemp {
            parts.append(String(format: "%.0f°", state.displayTemp(hottest)))
        }
        if state.settings.menuBarShowFans, !state.fans.isEmpty {
            parts.append(state.fans.map { "\(Int($0.currentRPM.rounded()))" }.joined(separator: "/"))
        }
        button.title = parts.isEmpty ? "" : " " + parts.joined(separator: "  ")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let openItem = NSMenuItem(title: "Open Danny Fantom", action: #selector(showMainWindowAction), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)
        menu.addItem(.separator())

        if state.fans.isEmpty {
            let item = NSMenuItem(title: "Reading fans…", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        for fan in state.fans {
            let mode = fan.isForced ? "Forced \(Int(fan.targetRPM.rounded())) RPM" : "Auto"
            let item = NSMenuItem(title: "\(fan.name): \(Int(fan.currentRPM.rounded())) RPM · \(mode)",
                                  action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        if let hottest = state.hottestTemp {
            let item = NSMenuItem(title: "Hottest: \(state.formatTemp(hottest)) · \(state.hottestSensorName)",
                                  action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        menu.addItem(.separator())

        let reset = NSMenuItem(title: "Reset All Fans to Auto", action: #selector(resetAllAction), keyEquivalent: "")
        reset.target = self
        reset.isEnabled = !state.fans.isEmpty
        menu.addItem(reset)

        let presets = NSMenuItem(title: "Presets", action: nil, keyEquivalent: "")
        let presetMenu = NSMenu()
        let quiet = NSMenuItem(title: "Quiet (minimum speed)", action: #selector(quietPresetAction), keyEquivalent: "")
        quiet.target = self
        presetMenu.addItem(quiet)
        let maximum = NSMenuItem(title: "Maximum cooling", action: #selector(maxPresetAction), keyEquivalent: "")
        maximum.target = self
        presetMenu.addItem(maximum)
        presets.submenu = presetMenu
        menu.addItem(presets)
        menu.addItem(.separator())

        let prefs = NSMenuItem(title: "Preferences…", action: #selector(showPreferencesAction), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)
        let quit = NSMenuItem(title: "Quit Danny Fantom", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
    }

    @objc private func resetAllAction() {
        state.resetAllToAuto()
    }

    @objc private func quietPresetAction() {
        state.applyQuietPreset()
    }

    @objc private func maxPresetAction() {
        state.applyMaxPreset()
    }
}
