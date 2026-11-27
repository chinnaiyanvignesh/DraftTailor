import Combine
import Foundation

/// Persists non-secret configuration (provider profiles, prompts, shortcuts, preferences) locally.
/// API keys are stored strictly in `SecretStore` (macOS Keychain).
/// Rewritten email content is NEVER persisted to disk.
@MainActor
public final class SettingsStore: ObservableObject {
    public struct PersistedState: Codable, Equatable {
        public var providers: [AIProviderConfig]
        public var prompts: [PromptAction]
        public var preferences: AppPreferences
    }

    @Published public var providers: [AIProviderConfig]
    @Published public var prompts: [PromptAction]
    @Published public var preferences: AppPreferences

    public let secretStore: SecretStore
    private let fileURL: URL

    public init(
        storageDirectory: URL? = nil,
        secretStore: SecretStore = KeychainSecretStore.shared
    ) {
        self.secretStore = secretStore
        let baseDir = storageDirectory ?? Self.defaultStorageDirectory()
        self.fileURL = baseDir.appendingPathComponent("settings.json")

        if let loaded = Self.loadState(from: fileURL) {
            let resolvedProviders = loaded.providers.isEmpty ? AIProviderConfig.defaultPresets() : loaded.providers
            let resolvedPrompts = loaded.prompts.isEmpty ? DefaultPrompts.builtInActions : loaded.prompts
            var prefs = loaded.preferences
            if !resolvedProviders.contains(where: { $0.id == prefs.activeProviderID }),
               let first = resolvedProviders.first {
                prefs.activeProviderID = first.id
            }
            self.providers = resolvedProviders
            self.prompts = resolvedPrompts
            self.preferences = prefs
        } else {
            let defaults = AIProviderConfig.defaultPresets()
            self.providers = defaults
            self.prompts = DefaultPrompts.builtInActions
            self.preferences = AppPreferences(activeProviderID: defaults[0].id)
        }
    }

    public static func defaultStorageDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let draftTailorDir = appSupport.appendingPathComponent("DraftTailor", isDirectory: true)
        let legacyDir = appSupport.appendingPathComponent("MailScribe", isDirectory: true)
        if !FileManager.default.fileExists(atPath: draftTailorDir.path) && FileManager.default.fileExists(atPath: legacyDir.path) {
            try? FileManager.default.copyItem(at: legacyDir, to: draftTailorDir)
        }
        return draftTailorDir
    }

    public var activeProvider: AIProviderConfig {
        providers.first(where: { $0.id == preferences.activeProviderID }) ?? providers[0]
    }

    public var defaultPromptAction: PromptAction {
        prompts.first(where: { $0.id == preferences.defaultActionID && $0.isEnabled })
            ?? prompts.first(where: { $0.isEnabled })
            ?? DefaultPrompts.builtInActions[0]
    }

    public var enabledPrompts: [PromptAction] {
        prompts.filter(\.isEnabled)
    }

    public func prompt(forID id: String) -> PromptAction? {
        prompts.first(where: { $0.id == id })
    }

    public func prompt(forServiceMessage message: String) -> PromptAction? {
        prompts.first(where: { $0.serviceMessage == message && $0.isEnabled })
            ?? prompts.first(where: { $0.serviceMessage == message })
    }

    public func save() {
        let state = PersistedState(providers: providers, prompts: prompts, preferences: preferences)
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(state)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            PrivacyLogger.error("Failed to save settings: \(error.localizedDescription)")
        }
    }

    // MARK: - Provider Management

    public func selectProvider(_ id: UUID) {
        guard providers.contains(where: { $0.id == id }) else { return }
        preferences.activeProviderID = id
        save()
    }

    public func upsertProvider(_ config: AIProviderConfig) {
        if let index = providers.firstIndex(where: { $0.id == config.id }) {
            providers[index] = config
        } else {
            providers.append(config)
        }
        save()
    }

    public func moveProvider(_ id: UUID, offset: Int) {
        guard let currentIndex = providers.firstIndex(where: { $0.id == id }) else { return }
        let targetIndex = currentIndex + offset
        guard providers.indices.contains(targetIndex) else { return }
        let item = providers.remove(at: currentIndex)
        providers.insert(item, at: targetIndex)
        save()
    }

    public func deleteProvider(_ id: UUID) {
        guard providers.count > 1 else { return }
        if let target = providers.first(where: { $0.id == id }) {
            try? secretStore.deleteSecret(forAccount: target.keychainAccount)
        }
        providers.removeAll(where: { $0.id == id })
        if preferences.activeProviderID == id, let first = providers.first {
            preferences.activeProviderID = first.id
        }
        save()
    }

    public func apiKey(for provider: AIProviderConfig) -> String {
        (try? secretStore.loadSecret(forAccount: provider.keychainAccount)) ?? ""
    }

    public func setAPIKey(_ apiKey: String, for provider: AIProviderConfig) throws {
        try secretStore.saveSecret(apiKey, forAccount: provider.keychainAccount)
    }

    public func hasAPIKey(for provider: AIProviderConfig) -> Bool {
        !apiKey(for: provider).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Prompt Management

    public func upsertPrompt(_ action: PromptAction) {
        if let index = prompts.firstIndex(where: { $0.id == action.id }) {
            prompts[index] = action
        } else {
            prompts.append(action)
        }
        if !prompts.contains(where: { $0.id == preferences.defaultActionID && $0.isEnabled }),
           let fallback = prompts.first(where: { $0.isEnabled }) {
            preferences.defaultActionID = fallback.id
        }
        save()
    }

    public func deleteCustomPrompt(_ id: String) {
        guard let index = prompts.firstIndex(where: { $0.id == id }), !prompts[index].isBuiltIn else { return }
        prompts.remove(at: index)
        if preferences.defaultActionID == id {
            preferences.defaultActionID = DefaultPrompts.defaultActionID
        }
        save()
    }

    public func resetBuiltInPrompt(_ id: String) {
        guard let builtIn = DefaultPrompts.builtInDefault(for: id),
              let index = prompts.firstIndex(where: { $0.id == id }) else {
            return
        }
        var updated = builtIn
        updated.shortcut = prompts[index].shortcut
        prompts[index] = updated
        save()
    }

    public func setDefaultAction(_ id: String) {
        guard let index = prompts.firstIndex(where: { $0.id == id }) else { return }
        prompts[index].isEnabled = true
        preferences.defaultActionID = id
        save()
    }

    private static func loadState(from url: URL) -> PersistedState? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(PersistedState.self, from: data)
    }
}
