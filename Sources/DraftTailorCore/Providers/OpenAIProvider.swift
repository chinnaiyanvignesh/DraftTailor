import Foundation

/// OpenAI API provider adapter (`https://api.openai.com/v1` by default).
public final class OpenAIProvider: OpenAICompatibleProvider, @unchecked Sendable {
    public override init(
        config: AIProviderConfig,
        secretStore: SecretStore = KeychainSecretStore.shared,
        session: URLSession = .shared
    ) {
        super.init(config: config, secretStore: secretStore, session: session)
    }

    public override func fetchAvailableModels() async throws -> [String] {
        let models = try await super.fetchAvailableModels()
        let chatModels = models.filter {
            $0.contains("gpt") || $0.hasPrefix("o1") || $0.hasPrefix("o3") || $0.hasPrefix("o4")
        }
        return chatModels.isEmpty ? models : chatModels
    }
}
