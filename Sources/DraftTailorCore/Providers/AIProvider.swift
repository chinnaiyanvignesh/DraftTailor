import Foundation

public enum AIProviderError: LocalizedError, Equatable, Sendable {
    case invalidConfiguration(String)
    case insecureTransport(String)
    case missingAPIKey(String)
    case networkUnavailable(String)
    case timeout
    case authenticationFailed(String)
    case rateLimited(String)
    case httpError(statusCode: Int, message: String)
    case invalidResponse(String)
    case emptyResponse
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let detail):
            return detail
        case .insecureTransport(let detail):
            return detail
        case .missingAPIKey(let providerName):
            return "No API key is configured for \(providerName). Open Preferences → AI Providers to add one in macOS Keychain."
        case .networkUnavailable(let detail):
            return "Network unavailable: \(detail)"
        case .timeout:
            return "The AI provider request timed out. You can Retry or increase the timeout in Preferences."
        case .authenticationFailed(let detail):
            return "Authentication failed: \(detail)"
        case .rateLimited(let detail):
            return "Rate limit reached: \(detail)"
        case .httpError(let statusCode, let message):
            return "Provider returned HTTP \(statusCode): \(message)"
        case .invalidResponse(let detail):
            return "Invalid AI response: \(detail)"
        case .emptyResponse:
            return "The AI provider returned an empty response. Original text was left untouched."
        case .cancelled:
            return "Request cancelled."
        }
    }
}

/// Modular provider abstraction. UI and rewriting workflows depend only on this protocol.
public protocol AIProvider: Sendable {
    var config: AIProviderConfig { get }

    /// Rewrites only the explicitly provided selected text.
    func rewrite(text: String, systemPrompt: String, customInstruction: String?) async throws -> String

    /// Streams partial rewritten text chunks as they arrive, finishing with the complete stream.
    func rewriteStreaming(text: String, systemPrompt: String, customInstruction: String?) -> AsyncThrowingStream<String, Error>

    /// Lists available model identifiers from the provider if supported.
    func fetchAvailableModels() async throws -> [String]

    /// Performs a minimal connectivity check and returns a short status description.
    func testConnection() async throws -> String
}

/// Shared request-building and error-mapping utilities across HTTP providers.
public enum AIProviderRequestHelpers {
    public static func composeUserMessage(selectedText: String, customInstruction: String?) -> String {
        let trimmedInstruction = customInstruction?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedInstruction.isEmpty {
            return """
            Rewrite ONLY the text inside <selected_text> according to your system instructions. Return only the rewritten text.

            <selected_text>
            \(selectedText)
            </selected_text>
            """
        }
        return """
        Instruction: \(trimmedInstruction)

        Apply this instruction ONLY to the text inside <selected_text>. Return only the rewritten text.

        <selected_text>
        \(selectedText)
        </selected_text>
        """
    }

    public static func mapURLError(_ error: Error) -> AIProviderError {
        if error is CancellationError {
            return .cancelled
        }
        if let providerError = error as? AIProviderError {
            return providerError
        }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorCancelled:
                return .cancelled
            case NSURLErrorTimedOut:
                return .timeout
            case NSURLErrorNotConnectedToInternet,
                 NSURLErrorCannotConnectToHost,
                 NSURLErrorCannotFindHost,
                 NSURLErrorDNSLookupFailed,
                 NSURLErrorNetworkConnectionLost:
                return .networkUnavailable(nsError.localizedDescription)
            default:
                return .networkUnavailable(nsError.localizedDescription)
            }
        }
        return .networkUnavailable(error.localizedDescription)
    }

    public static func mapHTTPStatus(_ statusCode: Int, bodyData: Data, providerName: String) -> AIProviderError {
        let extractedMessage = extractErrorMessage(from: bodyData) ?? HTTPURLResponse.localizedString(forStatusCode: statusCode)
        switch statusCode {
        case 401, 403:
            return .authenticationFailed("Check the API key for \(providerName) (\(extractedMessage)).")
        case 402:
            return .httpError(statusCode: 402, message: "Insufficient credits on \(providerName) (\(extractedMessage)).")
        case 404:
            return .httpError(statusCode: 404, message: "Model or endpoint not found on \(providerName) (\(extractedMessage)).")
        case 429:
            return .rateLimited(extractedMessage)
        case 502:
            return .httpError(statusCode: 502, message: "Upstream provider failure on \(providerName) (\(extractedMessage)).")
        default:
            return .httpError(statusCode: statusCode, message: extractedMessage)
        }
    }

    public static func extractErrorMessage(from data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let errorDict = json["error"] as? [String: Any],
               let msg = errorDict["message"] as? String {
                if let metadata = errorDict["metadata"] as? [String: Any] {
                    let providerName = metadata["provider_name"] as? String
                    let rawDetail = (metadata["raw"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    var parts: [String] = []
                    if let providerName, !providerName.isEmpty {
                        parts.append(providerName)
                    }
                    if let rawDetail, !rawDetail.isEmpty {
                        parts.append(rawDetail)
                    } else {
                        parts.append(msg)
                    }
                    return String(parts.joined(separator: ": ").prefix(280))
                }
                return String(msg.prefix(240))
            }
            if let msg = json["message"] as? String {
                return String(msg.prefix(240))
            }
            if let detail = json["detail"] as? String {
                return String(detail.prefix(240))
            }
        }
        if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return String(text.prefix(240))
        }
        return nil
    }
}

/// Factory resolving a concrete `AIProvider` from an `AIProviderConfig` and `SecretStore`.
public enum AIProviderFactory {
    public static func makeProvider(
        config: AIProviderConfig,
        secretStore: SecretStore = KeychainSecretStore.shared,
        session: URLSession = .shared
    ) -> any AIProvider {
        switch config.kind {
        case .openAICompatible:
            return OpenAICompatibleProvider(config: config, secretStore: secretStore, session: session)
        case .openAI:
            return OpenAIProvider(config: config, secretStore: secretStore, session: session)
        case .anthropic:
            return AnthropicProvider(config: config, secretStore: secretStore, session: session)
        case .ollama:
            return OllamaProvider(config: config, secretStore: secretStore, session: session)
        }
    }
}
