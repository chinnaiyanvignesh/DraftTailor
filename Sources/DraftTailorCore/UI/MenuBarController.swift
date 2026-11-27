import AppKit
import SwiftUI

/// Controls the macOS menu bar item (`NSStatusItem`) and the Preferences window.
@MainActor
public final class MenuBarController: NSObject {
    private var statusItem: NSStatusItem?
    private var preferencesWindow: NSWindow?

    private let settings: SettingsStore
    private let hotkeyService: HotkeyService
    private let onTriggerAction: (_ actionID: String?) -> Void
    private let onSettingsChanged: () -> Void

    public init(
        settings: SettingsStore,
        hotkeyService: HotkeyService,
        onTriggerAction: @escaping (_ actionID: String?) -> Void,
        onSettingsChanged: @escaping () -> Void
    ) {
        self.settings = settings
        self.hotkeyService = hotkeyService
        self.onTriggerAction = onTriggerAction
        self.onSettingsChanged = onSettingsChanged
        super.init()
        setupStatusItem()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "pencil.and.outline", accessibilityDescription: "DraftTailor")
            image?.isTemplate = true
            button.image = image
        }
        item.menu = buildMenu()
        self.statusItem = item
    }

    public func refreshMenu() {
        statusItem?.menu = buildMenu()
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        let defaultTitle = "Rewrite Selection (\(settings.defaultPromptAction.title))"
        let rewriteItem = NSMenuItem(title: defaultTitle, action: #selector(triggerDefaultRewrite), keyEquivalent: "")
        rewriteItem.target = self
        menu.addItem(rewriteItem)

        let actionsMenu = NSMenu()
        for prompt in settings.enabledPrompts {
            let item = NSMenuItem(title: prompt.title, action: #selector(triggerSpecificAction(_:)), keyEquivalent: "")
            item.representedObject = prompt.id
            item.target = self
            actionsMenu.addItem(item)
        }
        let actionsParent = NSMenuItem(title: "AI Writing Assistant", action: nil, keyEquivalent: "")
        actionsParent.submenu = actionsMenu
        menu.addItem(actionsParent)

        menu.addItem(.separator())

        let providerInfo = NSMenuItem(
            title: "Provider: \(settings.activeProvider.name) (\(settings.activeProvider.modelName))",
            action: nil,
            keyEquivalent: ""
        )
        providerInfo.isEnabled = false
        menu.addItem(providerInfo)

        if !AccessibilityService.shared.isTrusted {
            let axItem = NSMenuItem(title: "Grant Accessibility Permission...", action: #selector(openAccessibility), keyEquivalent: "")
            axItem.target = self
            menu.addItem(axItem)
        }

        menu.addItem(.separator())

        let prefsItem = NSMenuItem(title: "Preferences...", action: #selector(openPreferences), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        let quitItem = NSMenuItem(title: "Quit DraftTailor", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func triggerDefaultRewrite() {
        onTriggerAction(nil)
    }

    @objc private func triggerSpecificAction(_ sender: NSMenuItem) {
        let id = sender.representedObject as? String
        onTriggerAction(id)
    }

    @objc private func openAccessibility() {
        AccessibilityService.shared.requestTrustPrompt()
        AccessibilityService.shared.openAccessibilitySettings()
    }

    @objc public func openPreferences() {
        if let existing = preferencesWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let rootView = PreferencesView(
            settings: settings,
            hotkeyService: hotkeyService,
            onSettingsChanged: { [weak self] in
                self?.onSettingsChanged()
            }
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "DraftTailor Preferences"
        window.center()
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: rootView)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.preferencesWindow = window
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
