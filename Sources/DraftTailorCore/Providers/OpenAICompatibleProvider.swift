import Foundation

/// Adapter for any OpenAI-compatible `/chat/completions` endpoint (including custom gateways such as Datasmith AI).
public class OpenAICompatibleProvider: AIProvider, @unchecked Sendable {
    public let config: AIProviderConfig
    internal let secretStore: SecretStore
    internal let session: URLSession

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
        let rawContent = try Self.parseNonStreamingContent(from: data)
        return try AIResponseSanitizer.sanitize(rawContent, originalInput: text)
    }

    public func rewriteStreaming(text: String, systemPrompt: String, customInstruction: String?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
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
                        PrivacyLogger.requestEvent(providerKind: config.kind, statusCode: http.statusCode, outcome: "success_json")
                        continuation.finish()
                        return
                    }

                    var accumulated = ""
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { continue }
                        if trimmed == "data: [DONE]" {
                            break
                        }
                        if trimmed.hasPrefix("data:") {
                            let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                            if let streamErr = Self.parseStreamError(from: payload, providerName: config.name) {
                                throw streamErr
                            }
                            if let delta = try? Self.parseStreamDelta(from: payload), !delta.isEmpty {
                                accumulated += delta
                                continuation.yield(accumulated)
                            }
                        } else if trimmed.hasPrefix("{") {
                            // Some OpenAI-compatible servers ignore stream=true and emit one JSON object.
                            if let data = trimmed.data(using: .utf8) {
                                if let streamErr = Self.parseStreamError(from: trimmed, providerName: config.name) {
                                    throw streamErr
                                }
                                if let full = try? Self.parseNonStreamingContent(from: data) {
                                    accumulated = full
                                    continuation.yield(accumulated)
                                }
                            }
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
        let url = try config.validatedEndpointURL(appending: ["models"])
        var request = URLRequest(url: url, timeoutInterval: min(config.requestTimeoutSeconds, 15))
        request.httpMethod = "GET"
        if let apiKey = try loadOptionalKey(), !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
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

        struct ModelsResponse: Decodable {
            struct ModelItem: Decodable { let id: String }
            let data: [ModelItem]?
        }
        let decoded = try JSONDecoder().decode(ModelsResponse.self, from: data)
        return (decoded.data ?? []).map(\.id).sorted()
    }

    public func testConnection() async throws -> String {
        let output = try await rewrite(
            text: "Test connection.",
            systemPrompt: "Reply with the word OK only.",
            customInstruction: nil
        )
        return "Connected to \(config.name) (\(config.modelName)). Sample reply: \(output.prefix(40))"
    }

    internal func buildChatRequest(
        text: String,
        systemPrompt: String,
        customInstruction: String?,
        stream: Bool
    ) throws -> URLRequest {
        let model = config.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw AIProviderError.invalidConfiguration("Model name cannot be empty.")
        }

        let apiKey = try loadRequiredOrOptionalKey()
        let url = try config.validatedEndpointURL(appending: ["chat", "completions"])

        var request = URLRequest(url: url, timeoutInterval: max(5, config.requestTimeoutSeconds))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let userMessage = AIProviderRequestHelpers.composeUserMessage(selectedText: text, customInstruction: customInstruction)
        let body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userMessage]
            ],
            "temperature": config.temperature,
            "max_tokens": max(1, config.maxOutputTokens),
            "stream": stream
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    internal func loadRequiredOrOptionalKey() throws -> String? {
        let key = try secretStore.loadSecret(forAccount: config.keychainAccount)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if config.kind.requiresAPIKey && (key == nil || key?.isEmpty == true) {
            throw AIProviderError.missingAPIKey(config.name)
        }
        return key
    }

    internal func loadOptionalKey() throws -> String? {
        try secretStore.loadSecret(forAccount: config.keychainAccount)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func parseNonStreamingContent(from data: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIProviderError.invalidResponse("Response was not valid JSON.")
        }
        guard let choices = json["choices"] as? [[String: Any]],
              let first = choices.first else {
            throw AIProviderError.invalidResponse("Response did not contain choices.")
        }
        if let message = first["message"] as? [String: Any] {
            if let content = message["content"] as? String {
                return content
            }
            if let parts = message["content"] as? [[String: Any]] {
                let joined = parts.compactMap { $0["text"] as? String }.joined()
                if !joined.isEmpty { return joined }
            }
        }
        if let text = first["text"] as? String {
            return text
        }
        throw AIProviderError.invalidResponse("Response message content was missing.")
    }

    public static func parseStreamDelta(from jsonString: String) throws -> String? {
        guard let data = jsonString.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first,
              let delta = first["delta"] as? [String: Any] else {
            return nil
        }
        return delta["content"] as? String
    }

    public static func parseStreamError(from jsonString: String, providerName: String) -> AIProviderError? {
        guard let data = jsonString.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let errorDict = json["error"] as? [String: Any] else {
            return nil
        }
        let code = (errorDict["code"] as? Int) ?? 502
        return AIProviderRequestHelpers.mapHTTPStatus(code, bodyData: data, providerName: providerName)
    }
}
