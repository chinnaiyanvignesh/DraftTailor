import Foundation

/// Anthropic Messages API adapter (`/v1/messages`).
public final class AnthropicProvider: AIProvider, @unchecked Sendable {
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

    public func rewrite(text: String, systemPrompt: String, customInstruction: String?) async throws -> String {
        let request = try buildMessagesRequest(text: text, systemPrompt: systemPrompt, customInstruction: customInstruction, stream: false)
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
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let request = try buildMessagesRequest(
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
                        PrivacyLogger.requestEvent(providerKind: config.kind, statusCode: http.statusCode, outcome: "http_error")
                        throw AIProviderRequestHelpers.mapHTTPStatus(http.statusCode, bodyData: bodyData, providerName: config.name)
                    }

                    let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
                    if contentType.contains("application/json") {
                        var jsonData = Data()
                        for try await byte in bytes {
                            jsonData.append(byte)
                        }
                        let full = try Self.parseNonStreamingContent(from: jsonData)
                        let sanitized = try AIResponseSanitizer.sanitize(full, originalInput: text)
                        continuation.yield(sanitized)
                        continuation.finish()
                        return
                    }

                    var accumulated = ""
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard trimmed.hasPrefix("data:") else { continue }
                        let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                        if let delta = try? Self.parseStreamDelta(from: payload), !delta.isEmpty {
                            accumulated += delta
                            continuation.yield(accumulated)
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
        guard let apiKey = try secretStore.loadSecret(forAccount: config.keychainAccount)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty else {
            throw AIProviderError.missingAPIKey(config.name)
        }
        let url = try config.validatedEndpointURL(appending: ["models"])
        var request = URLRequest(url: url, timeoutInterval: min(config.requestTimeoutSeconds, 15))
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIProviderError.invalidResponse("Non-HTTP response received.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AIProviderRequestHelpers.mapHTTPStatus(http.statusCode, bodyData: data, providerName: config.name)
        }

        struct ModelsResponse: Decodable {
            struct Item: Decodable { let id: String }
            let data: [Item]?
        }
        let decoded = try JSONDecoder().decode(ModelsResponse.self, from: data)
        return (decoded.data ?? []).map(\.id)
    }

    public func testConnection() async throws -> String {
        let output = try await rewrite(
            text: "Test connection.",
            systemPrompt: "Reply with the word OK only.",
            customInstruction: nil
        )
        return "Connected to \(config.name) (\(config.modelName)). Sample reply: \(output.prefix(40))"
    }

    private func buildMessagesRequest(
        text: String,
        systemPrompt: String,
        customInstruction: String?,
        stream: Bool
    ) throws -> URLRequest {
        let model = config.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw AIProviderError.invalidConfiguration("Model name cannot be empty.")
        }
        guard let apiKey = try secretStore.loadSecret(forAccount: config.keychainAccount)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty else {
            throw AIProviderError.missingAPIKey(config.name)
        }

        let url = try config.validatedEndpointURL(appending: ["messages"])
        var request = URLRequest(url: url, timeoutInterval: max(5, config.requestTimeoutSeconds))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let userMessage = AIProviderRequestHelpers.composeUserMessage(selectedText: text, customInstruction: customInstruction)
        let body: [String: Any] = [
            "model": model,
            "system": systemPrompt,
            "messages": [
                ["role": "user", "content": userMessage]
            ],
            "max_tokens": max(1, config.maxOutputTokens),
            "temperature": config.temperature,
            "stream": stream
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public static func parseNonStreamingContent(from data: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = json["content"] as? [[String: Any]] else {
            throw AIProviderError.invalidResponse("Anthropic response did not contain content blocks.")
        }
        let text = content.compactMap { block -> String? in
            guard (block["type"] as? String) == "text" else { return nil }
            return block["text"] as? String
        }.joined()
        guard !text.isEmpty else {
            throw AIProviderError.invalidResponse("Anthropic response text was empty.")
        }
        return text
    }

    public static func parseStreamDelta(from jsonString: String) throws -> String? {
        guard let data = jsonString.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["type"] as? String) == "content_block_delta",
              let delta = json["delta"] as? [String: Any],
              (delta["type"] as? String) == "text_delta" else {
            return nil
        }
        return delta["text"] as? String
    }
}
