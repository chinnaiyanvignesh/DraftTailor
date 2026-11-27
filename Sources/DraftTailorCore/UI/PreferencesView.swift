import SwiftUI

/// Multi-tab Preferences window covering AI Providers, Model & Parameters, Prompts,
/// Shortcuts, Privacy & Security, Startup, and About.
public struct PreferencesView: View {
    @ObservedObject public var settings: SettingsStore
    @ObservedObject public var hotkeyService: HotkeyService
    public var onSettingsChanged: (() -> Void)?

    public init(
        settings: SettingsStore,
        hotkeyService: HotkeyService,
        onSettingsChanged: (() -> Void)? = nil
    ) {
        self.settings = settings
        self.hotkeyService = hotkeyService
        self.onSettingsChanged = onSettingsChanged
    }

    public var body: some View {
        TabView {
            ProvidersTabView(settings: settings, onSettingsChanged: onSettingsChanged)
                .tabItem { Label("AI Providers", systemImage: "cpu") }

            ModelParametersTabView(settings: settings, onSettingsChanged: onSettingsChanged)
                .tabItem { Label("Model", systemImage: "slider.horizontal.3") }

            PromptsTabView(settings: settings, onSettingsChanged: onSettingsChanged)
                .tabItem { Label("Prompts", systemImage: "text.quote") }

            ShortcutsTabView(settings: settings, hotkeyService: hotkeyService, onSettingsChanged: onSettingsChanged)
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }

            PrivacyTabView(settings: settings)
                .tabItem { Label("Privacy", systemImage: "lock.shield") }

            StartupTabView(settings: settings)
                .tabItem { Label("Startup", systemImage: "power") }

            AboutTabView()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .padding(16)
        .frame(width: 720, height: 520)
    }
}

// MARK: - 1. AI Providers Tab

private struct ProvidersTabView: View {
    @ObservedObject var settings: SettingsStore
    var onSettingsChanged: (() -> Void)?

    @State private var selectedID: UUID?
    @State private var apiKeyInput: String = ""
    @State private var showAPIKey = false
    @State private var testStatus: String?
    @State private var isTesting = false

    private var selectedProvider: AIProviderConfig? {
        settings.providers.first(where: { $0.id == selectedID }) ?? settings.activeProvider
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                List(selection: $selectedID) {
                    ForEach(settings.providers) { provider in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(provider.name)
                                    .fontWeight(provider.id == settings.preferences.activeProviderID ? .semibold : .regular)
                                Text(provider.kind.displayName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if provider.id == settings.preferences.activeProviderID {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                        }
                        .tag(provider.id)
                    }
                }
                .listStyle(.bordered)

                HStack {
                    Menu {
                        Button("OpenRouter (Gemma 4 26B)") {
                            addProvider(AIProviderConfig(
                                kind: .openAICompatible,
                                name: "OpenRouter",
                                baseURL: "https://openrouter.ai/api/v1",
                                modelName: "google/gemma-4-26b-a4b-it"
                            ))
                        }
                        Button("Groq (GPT-OSS 20B)") {
                            addProvider(AIProviderConfig(
                                kind: .openAICompatible,
                                name: "Groq",
                                baseURL: "https://api.groq.com/openai/v1",
                                modelName: "openai/gpt-oss-20b",
                                maxOutputTokens: 2048
                            ))
                        }
                        Button("OpenAI") {
                            addProvider(AIProviderConfig(kind: .openAI, name: "OpenAI"))
                        }
                        Button("Anthropic") {
                            addProvider(AIProviderConfig(kind: .anthropic, name: "Anthropic"))
                        }
                        Button("Ollama (Local)") {
                            addProvider(AIProviderConfig(kind: .ollama, name: "Ollama (Local)"))
                        }
                        Divider()
                        Button("Custom OpenAI-Compatible") {
                            addProvider(AIProviderConfig(
                                kind: .openAICompatible,
                                name: "Custom Endpoint",
                                baseURL: "https://api.example.com/v1",
                                modelName: "gpt-4o-mini"
                            ))
                        }
                    } label: {
                        Label("Add", systemImage: "plus")
                    }

                    Button {
                        if let current = selectedProvider, settings.providers.count > 1 {
                            settings.deleteProvider(current.id)
                            selectedID = settings.activeProvider.id
                            onSettingsChanged?()
                        }
                    } label: {
                        Image(systemName: "minus")
                    }
                    .help("Remove selected provider")
                    .disabled(settings.providers.count <= 1)

                    Spacer()

                    Button {
                        if let current = selectedProvider {
                            settings.moveProvider(current.id, offset: -1)
                        }
                    } label: {
                        Image(systemName: "arrow.up")
                    }
                    .help("Move up in failover priority")

                    Button {
                        if let current = selectedProvider {
                            settings.moveProvider(current.id, offset: 1)
                        }
                    } label: {
                        Image(systemName: "arrow.down")
                    }
                    .help("Move down in failover priority")
                }

                Toggle("Auto-switch on failure", isOn: $settings.preferences.autoFailoverEnabled)
                    .font(.caption)
                    .onChange(of: settings.preferences.autoFailoverEnabled) {
                        settings.save()
                    }
            }
            .frame(width: 225)

            if let provider = selectedProvider {
                providerEditor(for: provider)
            }
        }
        .onAppear {
            selectedID = settings.activeProvider.id
            loadKeyForSelected()
        }
        .onChange(of: selectedID) {
            testStatus = nil
            showAPIKey = false
            loadKeyForSelected()
        }
    }

    @ViewBuilder
    private func providerEditor(for provider: AIProviderConfig) -> some View {
        Form {
            Section("Profile") {
                TextField("Provider Name", text: binding(for: provider, keyPath: \.name))
                Picker("Adapter Type", selection: binding(for: provider, keyPath: \.kind)) {
                    ForEach(ProviderKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                HStack {
                    if provider.id == settings.preferences.activeProviderID {
                        Label("Active Provider", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("Set as Active Provider") {
                            settings.selectProvider(provider.id)
                            onSettingsChanged?()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                Toggle("Include in auto-switch fallback", isOn: binding(for: provider, keyPath: \.isFallbackEnabled))
                Text("If the active provider fails, DraftTailor tries fallback providers in list order (only when an API key is saved or the endpoint is local).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Endpoint & Credentials") {
                TextField("API Base URL", text: binding(for: provider, keyPath: \.baseURL))
                if let urlError = validateURLPreview(provider) {
                    Text(urlError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                TextField("Model Name", text: binding(for: provider, keyPath: \.modelName))

                HStack(spacing: 6) {
                    if showAPIKey {
                        TextField(
                            provider.kind.requiresAPIKey ? "API Key (stored in macOS Keychain)" : "API Key (optional)",
                            text: $apiKeyInput
                        )
                        .textFieldStyle(.roundedBorder)
                    } else {
                        SecureField(
                            provider.kind.requiresAPIKey ? "API Key (stored in macOS Keychain)" : "API Key (optional)",
                            text: $apiKeyInput
                        )
                        .textFieldStyle(.roundedBorder)
                    }

                    Button {
                        showAPIKey.toggle()
                    } label: {
                        Image(systemName: showAPIKey ? "eye.slash" : "eye")
                    }
                    .help(showAPIKey ? "Hide API key" : "Show API key")

                    Button("Paste") {
                        if let clipboard = NSPasteboard.general.string(forType: .string)?
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                           !clipboard.isEmpty {
                            apiKeyInput = clipboard
                            testStatus = "Pasted key from clipboard — click Save Key or Test Connection."
                        } else {
                            testStatus = "Clipboard does not contain text."
                        }
                    }

                    Button("Save Key") {
                        do {
                            try settings.setAPIKey(apiKeyInput, for: provider)
                            testStatus = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "API key removed from macOS Keychain."
                                : "API key saved securely to macOS Keychain."
                        } catch {
                            testStatus = error.localizedDescription
                        }
                    }
                }
            }

            Section("Verification") {
                HStack {
                    Button {
                        runConnectionTest(for: provider)
                    } label: {
                        if isTesting {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Test Connection")
                        }
                    }
                    .disabled(isTesting)

                    if let testStatus {
                        Text(testStatus)
                            .font(.caption)
                            .foregroundStyle(testStatus.hasPrefix("Connected") || testStatus.contains("saved") ? Color.green : Color.secondary)
                            .lineLimit(3)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func binding<T>(for provider: AIProviderConfig, keyPath: WritableKeyPath<AIProviderConfig, T>) -> Binding<T> {
        Binding(
            get: { settings.providers.first(where: { $0.id == provider.id })?[keyPath: keyPath] ?? provider[keyPath: keyPath] },
            set: { newValue in
                var updated = settings.providers.first(where: { $0.id == provider.id }) ?? provider
                updated[keyPath: keyPath] = newValue
                settings.upsertProvider(updated)
                onSettingsChanged?()
            }
        )
    }

    private func addProvider(_ config: AIProviderConfig) {
        settings.upsertProvider(config)
        selectedID = config.id
        onSettingsChanged?()
    }

    private func loadKeyForSelected() {
        guard let provider = selectedProvider else { return }
        apiKeyInput = settings.apiKey(for: provider)
    }

    private func validateURLPreview(_ provider: AIProviderConfig) -> String? {
        do {
            _ = try provider.validatedEndpointURL(appending: [])
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func runConnectionTest(for provider: AIProviderConfig) {
        isTesting = true
        testStatus = "Testing..."
        Task {
            do {
                try settings.setAPIKey(apiKeyInput, for: provider)
                let client = AIProviderFactory.makeProvider(config: provider, secretStore: settings.secretStore)
                let msg = try await client.testConnection()
                testStatus = msg
            } catch {
                testStatus = error.localizedDescription
            }
            isTesting = false
        }
    }
}

// MARK: - 2. Model & Parameters Tab

private struct ModelParametersTabView: View {
    @ObservedObject var settings: SettingsStore
    var onSettingsChanged: (() -> Void)?

    @State private var fetchedModels: [String] = []
    @State private var fetchError: String?
    @State private var isFetching = false

    private var active: AIProviderConfig { settings.activeProvider }

    var body: some View {
        Form {
            Section("Active Provider: \(active.name)") {
                HStack {
                    TextField("Model Name", text: activeBinding(\.modelName))
                    Button {
                        fetchModels()
                    } label: {
                        if isFetching {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Fetch Models")
                        }
                    }
                    .disabled(isFetching)
                }

                if !fetchedModels.isEmpty {
                    Picker("Discovered Models", selection: activeBinding(\.modelName)) {
                        ForEach(fetchedModels, id: \.self) { model in
                            Text(model).tag(model)
                        }
                    }
                }

                if let fetchError {
                    Text(fetchError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("Generation Parameters") {
                HStack {
                    Text("Temperature")
                    Slider(value: activeBinding(\.temperature), in: 0.0...1.2, step: 0.05)
                    Text(String(format: "%.2f", active.temperature))
                        .monospacedDigit()
                        .frame(width: 42, alignment: .trailing)
                }

                Stepper(
                    "Max Output Tokens: \(active.maxOutputTokens)",
                    value: activeBinding(\.maxOutputTokens),
                    in: 128...16384,
                    step: 128
                )

                Stepper(
                    "Request Timeout: \(Int(active.requestTimeoutSeconds))s",
                    value: activeBinding(\.requestTimeoutSeconds),
                    in: 5...180,
                    step: 5
                )
            }

            Section("Preview Defaults") {
                Toggle("Show inline word diff by default", isOn: $settings.preferences.showInlineDiffByDefault)
                    .onChange(of: settings.preferences.showInlineDiffByDefault) {
                        settings.save()
                    }
            }
        }
        .formStyle(.grouped)
    }

    private func activeBinding<T>(_ keyPath: WritableKeyPath<AIProviderConfig, T>) -> Binding<T> {
        Binding(
            get: { settings.activeProvider[keyPath: keyPath] },
            set: { newValue in
                var updated = settings.activeProvider
                updated[keyPath: keyPath] = newValue
                settings.upsertProvider(updated)
                onSettingsChanged?()
            }
        )
    }

    private func fetchModels() {
        isFetching = true
        fetchError = nil
        let provider = settings.activeProvider
        Task {
            do {
                let client = AIProviderFactory.makeProvider(config: provider, secretStore: settings.secretStore)
                let models = try await client.fetchAvailableModels()
                fetchedModels = models
                if models.isEmpty {
                    fetchError = "Endpoint returned an empty model list."
                }
            } catch {
                fetchError = error.localizedDescription
            }
            isFetching = false
        }
    }
}

// MARK: - 3. Prompts Tab

private struct PromptsTabView: View {
    @ObservedObject var settings: SettingsStore
    var onSettingsChanged: (() -> Void)?

    @State private var selectedPromptID: String?

    private var selectedPrompt: PromptAction? {
        settings.prompts.first(where: { $0.id == selectedPromptID }) ?? settings.prompts.first
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                List(selection: $selectedPromptID) {
                    ForEach(settings.prompts) { action in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(action.title)
                                    .fontWeight(action.id == settings.preferences.defaultActionID ? .semibold : .regular)
                                    .foregroundStyle(action.isEnabled ? .primary : .secondary)
                                if action.id == settings.preferences.defaultActionID {
                                    Text("Default")
                                        .font(.caption2)
                                        .foregroundStyle(.green)
                                }
                            }
                            Spacer()
                            if !action.isEnabled {
                                Text("Off")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tag(action.id)
                    }
                }
                .listStyle(.bordered)

                HStack {
                    Button {
                        let newAction = PromptAction(
                            id: "custom_\(UUID().uuidString.prefix(8))",
                            title: "Custom Email Style",
                            systemPrompt: DefaultPrompts.defaultRewriteProfessionallyPrompt,
                            isBuiltIn: false,
                            isEnabled: true
                        )
                        settings.upsertPrompt(newAction)
                        selectedPromptID = newAction.id
                        onSettingsChanged?()
                    } label: {
                        Label("New", systemImage: "plus")
                    }

                    Button {
                        if let prompt = selectedPrompt, !prompt.isBuiltIn {
                            settings.deleteCustomPrompt(prompt.id)
                            selectedPromptID = settings.prompts.first?.id
                            onSettingsChanged?()
                        }
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .disabled(selectedPrompt?.isBuiltIn != false)
                }
            }
            .frame(width: 220)

            if let prompt = selectedPrompt {
                promptEditor(for: prompt)
            }
        }
        .onAppear {
            selectedPromptID = settings.preferences.defaultActionID
        }
    }

    @ViewBuilder
    private func promptEditor(for prompt: PromptAction) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Action Title", text: promptBinding(for: prompt, keyPath: \.title))
                    .textFieldStyle(.roundedBorder)
                Toggle("Enabled", isOn: promptBinding(for: prompt, keyPath: \.isEnabled))
            }

            HStack {
                if prompt.id == settings.preferences.defaultActionID {
                    Label("Default Action", systemImage: "star.fill")
                        .foregroundStyle(.yellow)
                        .font(.caption)
                } else {
                    Button("Set as Default Action") {
                        settings.setDefaultAction(prompt.id)
                        onSettingsChanged?()
                    }
                    .controlSize(.small)
                }

                Spacer()

                if prompt.isBuiltIn {
                    Button("Reset to Default") {
                        settings.resetBuiltInPrompt(prompt.id)
                        onSettingsChanged?()
                    }
                    .controlSize(.small)
                }
            }

            Text("System Prompt Instructions")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            TextEditor(text: promptBinding(for: prompt, keyPath: \.systemPrompt))
                .font(.system(.body, design: .monospaced))
                .padding(4)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                )
        }
    }

    private func promptBinding<T>(for prompt: PromptAction, keyPath: WritableKeyPath<PromptAction, T>) -> Binding<T> {
        Binding(
            get: { settings.prompts.first(where: { $0.id == prompt.id })?[keyPath: keyPath] ?? prompt[keyPath: keyPath] },
            set: { newValue in
                var updated = settings.prompts.first(where: { $0.id == prompt.id }) ?? prompt
                updated[keyPath: keyPath] = newValue
                settings.upsertPrompt(updated)
                onSettingsChanged?()
            }
        )
    }
}

// MARK: - 4. Shortcuts & Services Tab

private struct ShortcutsTabView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var hotkeyService: HotkeyService
    var onSettingsChanged: (() -> Void)?

    var body: some View {
        Form {
            Section("Global Keyboard Shortcut (Default Action: \(settings.defaultPromptAction.title))") {
                Toggle("Enable Global Rewrite Shortcut", isOn: $settings.preferences.globalShortcutEnabled)
                    .onChange(of: settings.preferences.globalShortcutEnabled) {
                        settings.save()
                        onSettingsChanged?()
                    }

                HStack {
                    Text("Rewrite Selected Text")
                    Spacer()
                    HotkeyRecorderView(
                        shortcut: Binding(
                            get: { settings.preferences.globalShortcut },
                            set: { newVal in
                                settings.preferences.globalShortcut = newVal ?? .defaultRewriteShortcut
                                settings.save()
                                onSettingsChanged?()
                            }
                        )
                    )
                }
            }

            Section("Per-Action Shortcuts") {
                ForEach(settings.prompts) { action in
                    HStack {
                        Text(action.title)
                        Spacer()
                        HotkeyRecorderView(
                            shortcut: Binding(
                                get: { action.shortcut },
                                set: { newVal in
                                    var updated = action
                                    updated.shortcut = newVal
                                    settings.upsertPrompt(updated)
                                    onSettingsChanged?()
                                }
                            )
                        )
                    }
                }
            }

            if !hotkeyService.registrationErrors.isEmpty {
                Section("Shortcut Conflicts") {
                    ForEach(hotkeyService.registrationErrors, id: \.self) { err in
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }

            Section("Apple Mail Right-Click Services") {
                Text("Select text in Apple Mail → Right-click → Services → AI Writing Assistant → choose an action. If items do not appear, check System Settings → Keyboard → Keyboard Shortcuts → Services → Text.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 5. Privacy & Security Tab

private struct PrivacyTabView: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        Form {
            Section("Active Data Destination") {
                LabeledContent("Configured Provider", value: settings.activeProvider.name)
                LabeledContent("Model", value: settings.activeProvider.modelName)
                LabeledContent("Endpoint", value: settings.activeProvider.baseURL)
                LabeledContent(
                    "Credential Storage",
                    value: settings.hasAPIKey(for: settings.activeProvider) ? "Stored in macOS Keychain" : "No API key stored"
                )
            }

            Section("Clipboard & Preview Safeguards") {
                Toggle("Preserve and restore clipboard when fallback paste is used", isOn: $settings.preferences.preserveClipboardOnFallback)
                    .onChange(of: settings.preferences.preserveClipboardOnFallback) {
                        settings.save()
                    }
            }

            Section("Privacy Guarantees") {
                privacyRow("Selection-only scope", "Only explicitly selected text is read and transmitted—never full emails, recipients, subjects, or attachments.")
                privacyRow("No automatic replacement", "Rewritten text is always previewed first and only inserted after you click Accept and Replace.")
                privacyRow("No email sending", "DraftTailor never sends emails, clicks Send, or alters headers.")
                privacyRow("Zero history or telemetry", "No rewritten text history, keystrokes, or analytics are stored or logged.")
            }
        }
        .formStyle(.grouped)
    }

    private func privacyRow(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: "checkmark.shield.fill")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.green)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 6. Startup & Permissions Tab

private struct StartupTabView: View {
    @ObservedObject var settings: SettingsStore
    @State private var isTrusted = AccessibilityService.shared.isTrusted
    @State private var startupError: String?

    var body: some View {
        Form {
            Section("Login") {
                Toggle("Start DraftTailor at Login", isOn: Binding(
                    get: { settings.preferences.startAtLogin },
                    set: { newValue in
                        do {
                            try LaunchAtLoginService.setEnabled(newValue)
                            settings.preferences.startAtLogin = newValue
                            settings.save()
                            startupError = nil
                        } catch {
                            startupError = "Start at Login requires running DraftTailor from an installed .app bundle (\(error.localizedDescription))."
                        }
                    }
                ))

                if let startupError {
                    Text(startupError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section("macOS Accessibility Permission") {
                HStack {
                    Label(
                        isTrusted ? "Accessibility Granted" : "Accessibility Not Granted",
                        systemImage: isTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(isTrusted ? .green : .orange)
                    Spacer()
                    Button("Refresh") {
                        isTrusted = AccessibilityService.shared.isTrusted
                    }
                    Button("Open Settings") {
                        AccessibilityService.shared.requestTrustPrompt()
                        AccessibilityService.shared.openAccessibilitySettings()
                    }
                }
                Text("Required for global keyboard shortcuts and safe replacement inside Apple Mail.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("macOS Services Registration") {
                Button("Refresh Services Menu") {
                    NSUpdateDynamicServices()
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 7. About Tab

private struct AboutTabView: View {
    private var versionString: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "envelope.badge.shield.half.filled")
                .font(.system(size: 48))
                .foregroundStyle(Color.accentColor)

            Text("DraftTailor")
                .font(.title2.bold())

            Text("Version \(versionString)")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Text("Lightweight native macOS AI writing assistant built with Swift & SwiftUI for Apple Mail.")
                .multilineTextAlignment(.center)
                .font(.body)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420)

            Divider().frame(maxWidth: 360)

            Text("Preview-before-replacement • Selection-only privacy • Configurable AI providers • macOS Keychain credentials")
                .font(.caption)
                .foregroundStyle(.secondary)

            Text("MIT License • Copyright © 2026 DraftTailor Contributors")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
