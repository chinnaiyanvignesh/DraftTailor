import Foundation
import Testing
@testable import DraftTailorCore

@Suite("Prompt Management & Settings Store")
struct PromptStoreTests {
    @Test("Default predefined actions match specification")
    func testBuiltInPrompts() {
        let titles = DefaultPrompts.builtInActions.map(\.title)
        #expect(titles == [
            "Rewrite Professionally",
            "Fix Grammar",
            "Make More Natural",
            "Make Concise",
            "Make More Polite",
            "Make More Direct",
            "Custom Instruction"
        ])
        #expect(DefaultPrompts.defaultActionID == "rewrite_professionally")
        let pro = DefaultPrompts.builtInDefault(for: "rewrite_professionally")
        #expect(pro?.systemPrompt.contains("Added new clubs as requested") == true)
        #expect(pro?.systemPrompt.contains("Thank you for your understanding") == true)
        #expect(pro?.systemPrompt.contains("Do not add greetings") == true)
    }

    @Test("SettingsStore supports custom prompt CRUD, default selection, and persists without API keys")
    @MainActor
    func testSettingsStorePersistenceAndKeyIsolation() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("DraftTailorTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let secrets = InMemorySecretStore()
        let store = SettingsStore(storageDirectory: tempDir, secretStore: secrets)

        let active = store.activeProvider
        try store.setAPIKey("super-secret-api-key-999", for: active)

        let custom = PromptAction(
            id: "custom_client_update",
            title: "Client Status Update",
            systemPrompt: "Keep it ultra brief.",
            isBuiltIn: false,
            isEnabled: true
        )
        store.upsertPrompt(custom)
        store.setDefaultAction("custom_client_update")

        // Verify JSON on disk never contains the API key.
        let settingsURL = tempDir.appendingPathComponent("settings.json")
        let diskText = try String(contentsOf: settingsURL, encoding: .utf8)
        #expect(!diskText.contains("super-secret-api-key-999"))

        // Reload into a fresh store instance.
        let reloaded = SettingsStore(storageDirectory: tempDir, secretStore: secrets)
        #expect(reloaded.defaultPromptAction.id == "custom_client_update")
        #expect(reloaded.hasAPIKey(for: reloaded.activeProvider) == true)

        reloaded.deleteCustomPrompt("custom_client_update")
        #expect(reloaded.prompt(forID: "custom_client_update") == nil)
        #expect(reloaded.defaultPromptAction.id == DefaultPrompts.defaultActionID)
    }
}
