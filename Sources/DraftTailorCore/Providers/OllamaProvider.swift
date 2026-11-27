import Foundation

/// Ollama local inference adapter (`/api/chat` + `/api/tags`, or `/v1` if user specifies a `/v1` base URL).
public final class OllamaProvider: AIProvider, @unchecked Sendable {
    public let config: AIProviderConfig
    private let secretStore: SecretStore
    private let session: URLSession

    public init(
        config: AIProviderConfig,
        secretStore: SecretStore = KeychainSecretStore.shared,
        session: URLSession = .shared
    ) {
        self.config = config
        self.secretStore = secretStore
        self.session = session
    }

    private var usesOpenAICompatPath: Bool {
        config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasSuffix("/v1")
    }

    public func rewrite(text: String, systemPrompt: String, customInstruction: String?) async throws -> String {
        if usesOpenAICompatPath {
            return try await OpenAICompatibleProvider(config: config, secretStore: secretStore, session: session)
                .rewrite(text: text, systemPrompt: systemPrompt, customInstruction: customInstruction)
        }

        let request = try buildChatRequest(text: text, systemPrompt: systemPrompt, customInstruction: customInstruction, stream: false)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            PrivacyLogger.requestEvent(providerKind: config.kind, statusCode: nil, outcome: "network_error")
            throw AIProviderRequestHelpers.mapURLError(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw AIProviderError.invalidResponse("Non-HTTP response received.")
        }
        guard (200..<300).contains(http.statusCode) else {
            PrivacyLogger.requestEvent(providerKind: config.kind, statusCode: http.statusCode, outcome: "http_error")
            throw AIProviderRequestHelpers.mapHTTPStatus(http.statusCode, bodyData: data, providerName: config.name)
        }

        PrivacyLogger.requestEvent(providerKind: config.kind, statusCode: http.statusCode, outcome: "success")
        let raw = try Self.parseNonStreamingContent(from: data)
        return try AIResponseSanitizer.sanitize(raw, originalInput: text)
    }

    public func rewriteStreaming(text: String, systemPrompt: String, customInstruction: String?) -> AsyncThrowingStream<String, Error> {
        if usesOpenAICompatPath {
            return OpenAICompatibleProvider(config: config, secretStore: secretStore, session: session)
                .rewriteStreaming(text: text, systemPrompt: systemPrompt, customInstruction: customInstruction)
        }

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try buildChatRequest(
                        text: text,
                        systemPrompt: systemPrompt,
                        customInstruction: customInstruction,
                        stream: true
                    )
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw AIProviderError.invalidResponse("Non-HTTP response received.")
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        var bodyData = Data()
                        for try await byte in bytes {
                            bodyData.append(byte)
                            if bodyData.count >= 16_384 { break }
                        }
                        throw AIProviderRequestHelpers.mapHTTPStatus(http.statusCode, bodyData: bodyData, providerName: config.name)
                    }

                    var accumulated = ""
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty, let lineData = trimmed.data(using: .utf8),
                              let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                            continue
                        }
                        if let message = json["message"] as? [String: Any],
                           let chunk = message["content"] as? String,
                           !chunk.isEmpty {
                            accumulated += chunk
                            continuation.yield(accumulated)
                        }
                        if (json["done"] as? Bool) == true {
                            break
                        }
                    }

                    let sanitized = try AIResponseSanitizer.sanitize(accumulated, originalInput: text)
                    if sanitized != accumulated {
                        continuation.yield(sanitized)
                    }
                    PrivacyLogger.requestEvent(providerKind: config.kind, statusCode: http.statusCode, outcome: "success_stream")
                    continuation.finish()
                } catch {
                    PrivacyLogger.requestEvent(providerKind: config.kind, statusCode: nil, outcome: "stream_error")
                    continuation.finish(throwing: AIProviderRequestHelpers.mapURLError(error))
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    public func fetchAvailableModels() async throws -> [String] {
        if usesOpenAICompatPath {
            return try await OpenAICompatibleProvider(config: config, secretStore: secretStore, session: session)
                .fetchAvailableModels()
        }

        let url = try config.validatedEndpointURL(appending: ["api", "tags"])
        var request = URLRequest(url: url, timeoutInterval: min(config.requestTimeoutSeconds, 10))
        request.httpMethod = "GET"
        if let key = try? secretStore.loadSecret(forAccount: config.keychainAccount), !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AIProviderRequestHelpers.mapURLError(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw AIProviderError.invalidResponse("Non-HTTP response received.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AIProviderRequestHelpers.mapHTTPStatus(http.statusCode, bodyData: data, providerName: config.name)
        }

        struct TagsResponse: Decodable {
            struct ModelTag: Decodable { let name: String }
            let models: [ModelTag]?
        }
        let decoded = try JSONDecoder().decode(TagsResponse.self, from: data)
        return (decoded.models ?? []).map(\.name).sorted()
    }

    public func testConnection() async throws -> String {
        let output = try await rewrite(
            text: "Test connection.",
            systemPrompt: "Reply with the word OK only.",
            customInstruction: nil
        )
        return "Connected to \(config.name) (\(config.modelName)). Sample reply: \(output.prefix(40))"
    }

    private func buildChatRequest(
        text: String,
        systemPrompt: String,
        customInstruction: String?,
        stream: Bool
    ) throws -> URLRequest {
        let model = config.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw AIProviderError.invalidConfiguration("Model name cannot be empty.")
        }
        let url = try config.validatedEndpointURL(appending: ["api", "chat"])
        var request = URLRequest(url: url, timeoutInterval: max(5, config.requestTimeoutSeconds))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key = try? secretStore.loadSecret(forAccount: config.keychainAccount), !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        let userMessage = AIProviderRequestHelpers.composeUserMessage(selectedText: text, customInstruction: customInstruction)
        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userMessage]
            ],
            "stream": stream,
            "options": [
                "temperature": config.temperature,
                "num_predict": max(1, config.maxOutputTokens)
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public static func parseNonStreamingContent(from data: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = json["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw AIProviderError.invalidResponse("Ollama response did not contain message content.")
        }
        return content
    }
}
