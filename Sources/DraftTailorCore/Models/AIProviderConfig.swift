import Foundation

/// Supported AI provider adapter types.
public enum ProviderKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case openAICompatible = "openai_compatible"
    case openAI = "openai"
    case anthropic = "anthropic"
    case ollama = "ollama"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openAICompatible: return "OpenAI-Compatible"
        case .openAI: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .ollama: return "Ollama (Local)"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .openAICompatible: return "https://api.openai.com/v1"
        case .openAI: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .ollama: return "http://localhost:11434"
        }
    }

    public var defaultModelName: String {
        switch self {
        case .openAICompatible: return "gpt-4o-mini"
        case .openAI: return "gpt-4o-mini"
        case .anthropic: return "claude-sonnet-4-20250514"
        case .ollama: return "llama3.2"
        }
    }

    public var requiresAPIKey: Bool {
        switch self {
        case .openAI, .anthropic: return true
        case .openAICompatible, .ollama: return false
        }
    }

    public var isLocalByDefault: Bool {
        self == .ollama
    }
}

/// Configuration for a single AI provider profile.
/// API keys are stored separately in the macOS Keychain (never in this struct).
public struct AIProviderConfig: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var kind: ProviderKind
    public var name: String
    public var baseURL: String
    public var modelName: String
    public var temperature: Double
    public var maxOutputTokens: Int
    public var requestTimeoutSeconds: Double
    public var isFallbackEnabled: Bool

    public init(
        id: UUID = UUID(),
        kind: ProviderKind,
        name: String,
        baseURL: String? = nil,
        modelName: String? = nil,
        temperature: Double = 0.2,
        maxOutputTokens: Int = 1024,
        requestTimeoutSeconds: Double = 30.0,
        isFallbackEnabled: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.baseURL = baseURL ?? kind.defaultBaseURL
        self.modelName = modelName ?? kind.defaultModelName
        self.temperature = temperature
        self.maxOutputTokens = maxOutputTokens
        self.requestTimeoutSeconds = requestTimeoutSeconds
        self.isFallbackEnabled = isFallbackEnabled
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, name, baseURL, modelName, temperature, maxOutputTokens, requestTimeoutSeconds, isFallbackEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kind = try container.decode(ProviderKind.self, forKey: .kind)
        name = try container.decode(String.self, forKey: .name)
        baseURL = try container.decode(String.self, forKey: .baseURL)
        modelName = try container.decode(String.self, forKey: .modelName)
        temperature = try container.decode(Double.self, forKey: .temperature)
        maxOutputTokens = try container.decode(Int.self, forKey: .maxOutputTokens)
        requestTimeoutSeconds = try container.decode(Double.self, forKey: .requestTimeoutSeconds)
        isFallbackEnabled = try container.decodeIfPresent(Bool.self, forKey: .isFallbackEnabled) ?? true
    }

    public var keychainAccount: String {
        "provider.\(id.uuidString).apiKey"
    }

    /// Validates and builds an endpoint URL, enforcing HTTPS for all non-local hosts.
    public func validatedEndpointURL(appending pathComponents: [String]) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var components = URLComponents(string: trimmed) else {
            throw AIProviderError.invalidConfiguration("Invalid API base URL.")
        }
        guard let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            throw AIProviderError.invalidConfiguration("API base URL must use https:// (or http:// for localhost).")
        }
        guard let host = components.host?.lowercased(), !host.isEmpty else {
            throw AIProviderError.invalidConfiguration("API base URL is missing a valid host.")
        }
        if components.user != nil || components.password != nil {
            throw AIProviderError.invalidConfiguration("API base URL must not embed credentials.")
        }
        if scheme == "http" && !Self.isLocalHost(host) {
            throw AIProviderError.insecureTransport("Remote API endpoints must use HTTPS.")
        }

        var path = components.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        for segment in pathComponents {
            let clean = segment.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !clean.isEmpty {
                path += "/\(clean)"
            }
        }
        components.path = path
        components.query = nil
        components.fragment = nil

        guard let url = components.url else {
            throw AIProviderError.invalidConfiguration("Unable to construct endpoint URL.")
        }
        return url
    }

    public var isLocalEndpoint: Bool {
        guard let host = URLComponents(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased() else {
            return false
        }
        return Self.isLocalHost(host)
    }

    public static func isLocalHost(_ host: String) -> Bool {
        let clean = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        return clean == "localhost"
            || clean == "127.0.0.1"
            || clean == "::1"
            || clean.hasSuffix(".local")
    }

    public static func defaultPresets() -> [AIProviderConfig] {
        [
            AIProviderConfig(
                kind: .openAICompatible,
                name: "OpenRouter",
                baseURL: "https://openrouter.ai/api/v1",
                modelName: "google/gemma-4-26b-a4b-it",
                temperature: 0.2,
                maxOutputTokens: 1024,
                requestTimeoutSeconds: 30
            ),
            AIProviderConfig(
                kind: .openAICompatible,
                name: "Groq",
                baseURL: "https://api.groq.com/openai/v1",
                modelName: "openai/gpt-oss-20b",
                temperature: 0.2,
                maxOutputTokens: 2048,
                requestTimeoutSeconds: 30
            ),
            AIProviderConfig(
                kind: .openAI,
                name: "OpenAI",
                baseURL: "https://api.openai.com/v1",
                modelName: "gpt-4o-mini",
                temperature: 0.2,
                maxOutputTokens: 1024,
                requestTimeoutSeconds: 30
            ),
            AIProviderConfig(
                kind: .anthropic,
                name: "Anthropic",
                baseURL: "https://api.anthropic.com/v1",
                modelName: "claude-sonnet-4-20250514",
                temperature: 0.2,
                maxOutputTokens: 1024,
                requestTimeoutSeconds: 30
            ),
            AIProviderConfig(
                kind: .ollama,
                name: "Ollama (Local)",
                baseURL: "http://localhost:11434",
                modelName: "llama3.2",
                temperature: 0.2,
                maxOutputTokens: 1024,
                requestTimeoutSeconds: 45,
                isFallbackEnabled: false
            ),
            AIProviderConfig(
                kind: .openAICompatible,
                name: "Custom / Datasmith AI",
                baseURL: "https://api.example.com/v1",
                modelName: "gpt-4o-mini",
                temperature: 0.2,
                maxOutputTokens: 1024,
                requestTimeoutSeconds: 30,
                isFallbackEnabled: false
            )
        ]
    }
}
