import AppKit
import Foundation

/// Central coordinator connecting macOS Services, global hotkeys, Accessibility capture/replacement,
/// configurable AI providers, and the mandatory Preview-before-Replace workflow.
@MainActor
public final class DraftTailorController: NSObject, NSApplicationDelegate {
    public let settings = SettingsStore()
    public let hotkeyService = HotkeyService.shared
    public let servicesProvider = ServicesProvider()
    public let previewPanelController = PreviewPanelController()

    private var menuBarController: MenuBarController?
    private var lastExternalApp: NSRunningApplication?
    private var activeSession: PreviewSessionModel?
    private var activeGenerationTask: Task<Void, Never>?
    private var userSwitchedToThirdPartyApp = false
    private var workspaceObserver: NSObjectProtocol?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installMainMenu()

        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.bundleIdentifier != Bundle.main.bundleIdentifier {
            lastExternalApp = frontmost
        }

        observeApplicationSwitches()

        servicesProvider.onServiceInvoke = { [weak self] selectedText, serviceMessage in
            self?.handleServiceInvocation(selectedText: selectedText, serviceMessage: serviceMessage)
        }
        NSApp.servicesProvider = servicesProvider
        NSUpdateDynamicServices()

        hotkeyService.onTriggerAction = { [weak self] actionID in
            self?.handleHotkeyInvocation(actionID: actionID)
        }
        hotkeyService.reload(preferences: settings.preferences, prompts: settings.prompts)

        menuBarController = MenuBarController(
            settings: settings,
            hotkeyService: hotkeyService,
            onTriggerAction: { [weak self] actionID in
                self?.handleHotkeyInvocation(actionID: actionID)
            },
            onSettingsChanged: { [weak self] in
                guard let self else { return }
                self.hotkeyService.reload(preferences: self.settings.preferences, prompts: self.settings.prompts)
                self.menuBarController?.refreshMenu()
            }
        )

        PrivacyLogger.info("DraftTailor launched.")
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        menuBarController?.openPreferences()
        return true
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit DraftTailor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    // MARK: - App Switch Tracking

    private func observeApplicationSwitches() {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            Task { @MainActor [weak self] in
                self?.handleActivatedApplication(app)
            }
        }
    }

    private func handleActivatedApplication(_ app: NSRunningApplication) {
        let ownBundleID = Bundle.main.bundleIdentifier
        if app.bundleIdentifier != ownBundleID {
            lastExternalApp = app
        }

        guard let session = activeSession else { return }
        if app.bundleIdentifier != ownBundleID && app.processIdentifier != session.context.sourcePID {
            userSwitchedToThirdPartyApp = true
            session.contextWarning = "Switched to \(app.localizedName ?? "another application"). Original text will not be overwritten—use Copy below."
        }
    }

    // MARK: - Entrypoints (Services & Global Hotkeys)

    private func handleServiceInvocation(selectedText: String, serviceMessage: String) {
        let targetApp = resolveExternalTargetApp()
        guard let targetApp else {
            showAlert(title: "No Source Application", message: "Could not identify the source application for replacement.")
            return
        }

        let context = AccessibilityService.shared.buildServicesSelectionContext(
            selectedText: selectedText,
            targetApp: targetApp
        )
        let action = settings.prompt(forServiceMessage: serviceMessage) ?? settings.defaultPromptAction
        startPreviewSession(context: context, action: action)
    }

    private func handleHotkeyInvocation(actionID: String?) {
        let targetApp = resolveExternalTargetApp()
        let action = actionID.flatMap { settings.prompt(forID: $0) } ?? settings.defaultPromptAction

        Task { @MainActor in
            do {
                let context = try await AccessibilityService.shared.captureCurrentSelection(
                    targetApp: targetApp,
                    preserveClipboard: settings.preferences.preserveClipboardOnFallback
                )
                startPreviewSession(context: context, action: action)
            } catch let captureError as AccessibilityService.CaptureError {
                if case .accessibilityDenied = captureError {
                    AccessibilityService.shared.requestTrustPrompt()
                }
                showAlert(title: "DraftTailor", message: captureError.localizedDescription)
            } catch {
                showAlert(title: "DraftTailor", message: error.localizedDescription)
            }
        }
    }

    private func resolveExternalTargetApp() -> NSRunningApplication? {
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.bundleIdentifier != Bundle.main.bundleIdentifier {
            return frontmost
        }
        return lastExternalApp
    }

    // MARK: - Preview Session Lifecycle

    private func startPreviewSession(context: SelectionContext, action: PromptAction) {
        activeGenerationTask?.cancel()
        activeGenerationTask = nil
        userSwitchedToThirdPartyApp = false

        let providerConfig = settings.activeProvider
        let session = PreviewSessionModel(
            context: context,
            availableActions: settings.enabledPrompts,
            initialActionID: action.id,
            providerName: providerConfig.name,
            modelName: providerConfig.modelName,
            showInlineDiff: settings.preferences.showInlineDiffByDefault
        )

        session.onRunAction = { [weak self, weak session] nextAction, customInstruction in
            guard let self, let session else { return }
            self.runRewrite(in: session, action: nextAction, customInstruction: customInstruction)
        }
        session.onAcceptAndReplace = { [weak self, weak session] in
            guard let self, let session else { return }
            self.acceptAndReplace(in: session)
        }
        session.onCopy = { [weak session] in
            guard let session, session.canCopy else { return }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(session.rewrittenText, forType: .string)
            session.copiedConfirmation = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                session.copiedConfirmation = false
            }
        }
        session.onCancel = { [weak self] in
            self?.cancelActiveSession()
        }
        session.onOpenAccessibilitySettings = {
            AccessibilityService.shared.requestTrustPrompt()
            AccessibilityService.shared.openAccessibilitySettings()
        }

        activeSession = session
        previewPanelController.show(model: session)

        if !action.acceptsCustomInstruction {
            runRewrite(in: session, action: action, customInstruction: nil)
        }
    }

    private func runRewrite(in session: PreviewSessionModel, action: PromptAction, customInstruction: String?) {
        activeGenerationTask?.cancel()
        session.errorMessage = nil
        session.failoverNotice = nil
        session.rewrittenText = ""
        session.isLoading = true
        session.copiedConfirmation = false

        let primaryConfig = settings.activeProvider
        let allProviders = settings.providers
        let autoFailover = settings.preferences.autoFailoverEnabled
        let secretStore = settings.secretStore
        let selectedText = session.context.originalText

        session.providerName = primaryConfig.name
        session.modelName = primaryConfig.modelName

        activeGenerationTask = Task { @MainActor in
            do {
                let outcome = try await ProviderFailoverCoordinator.rewriteStreamingWithFailover(
                    text: selectedText,
                    systemPrompt: action.systemPrompt,
                    customInstruction: customInstruction,
                    primary: primaryConfig,
                    allProviders: allProviders,
                    autoFailoverEnabled: autoFailover,
                    secretStore: secretStore,
                    onProviderActive: { provider, notice in
                        session.providerName = provider.name
                        session.modelName = provider.modelName
                        session.failoverNotice = notice
                    },
                    onPartialText: { partial in
                        session.rewrittenText = partial
                    }
                )
                session.rewrittenText = outcome.rewrittenText
            } catch is CancellationError {
                // Cancelled cleanly; do not show an error.
            } catch let providerError as AIProviderError {
                if case .cancelled = providerError { return }
                session.rewrittenText = ""
                session.errorMessage = providerError.localizedDescription
            } catch {
                session.rewrittenText = ""
                session.errorMessage = error.localizedDescription
            }
            session.isLoading = false
        }
    }

    private func acceptAndReplace(in session: PreviewSessionModel) {
        guard session.canAcceptAndReplace else { return }

        if !AccessibilityService.shared.isTrusted {
            AccessibilityService.shared.requestTrustPrompt()
            session.needsAccessibilityForReplace = true
            return
        }

        let rewritten = session.rewrittenText
        let switched = userSwitchedToThirdPartyApp
        let preserveClipboard = settings.preferences.preserveClipboardOnFallback

        Task { @MainActor in
            let outcome = await AccessibilityService.shared.replaceSelection(
                context: session.context,
                with: rewritten,
                userSwitchedToThirdPartyApp: switched,
                preserveClipboard: preserveClipboard
            )

            switch outcome {
            case .replacedDirectly, .replacedViaClipboardPaste:
                self.cancelActiveSession()
            case .failedAccessibilityDenied:
                session.needsAccessibilityForReplace = true
            case .failedFocusOrAppChanged(let reason), .failedSelectionChanged(let reason):
                session.contextWarning = "\(reason) Original text was left untouched — use Copy below."
            case .failedUnsupportedField(let reason), .failedClipboardPaste(let reason):
                session.contextWarning = "\(reason) Original text was left untouched — use Copy below."
            }
        }
    }

    private func cancelActiveSession() {
        activeGenerationTask?.cancel()
        activeGenerationTask = nil
        activeSession = nil
        userSwitchedToThirdPartyApp = false
        previewPanelController.close()
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
