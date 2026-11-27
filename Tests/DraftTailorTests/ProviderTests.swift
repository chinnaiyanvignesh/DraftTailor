import Foundation
import Testing
@testable import DraftTailorCore

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = MockURLProtocol.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func makeMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return URLSession(configuration: config)
}

private func readBody(from request: URLRequest) -> Data? {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return nil }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count > 0 { data.append(buffer, count: count) } else { break }
    }
    return data
}

@Suite("AI Providers & Endpoint Validation", .serialized)
struct ProviderTests {
    @Test("Remote endpoints enforce HTTPS while localhost allows HTTP")
    func testHTTPSValidation() throws {
        let remoteHTTP = AIProviderConfig(
            kind: .openAICompatible,
            name: "Datasmith",
            baseURL: "http://api.datasmith.ai/v1",
            modelName: "ds-1"
        )
        #expect(throws: AIProviderError.insecureTransport("Remote API endpoints must use HTTPS.")) {
            _ = try remoteHTTP.validatedEndpointURL(appending: ["chat", "completions"])
        }

        let remoteHTTPS = AIProviderConfig(
            kind: .openAICompatible,
            name: "Datasmith",
            baseURL: "https://api.datasmith.ai/v1/",
            modelName: "ds-1"
        )
        let built = try remoteHTTPS.validatedEndpointURL(appending: ["chat", "completions"])
        #expect(built.absoluteString == "https://api.datasmith.ai/v1/chat/completions")

        let localOllama = AIProviderConfig(
            kind: .ollama,
            name: "Ollama",
            baseURL: "http://127.0.0.1:11434",
            modelName: "llama3.2"
        )
        let ollamaURL = try localOllama.validatedEndpointURL(appending: ["api", "chat"])
        #expect(ollamaURL.absoluteString == "http://127.0.0.1:11434/api/chat")
    }

    @Test("OpenAI-compatible adapter sends selected text only with Keychain auth")
    func testOpenAICompatibleRequestAndResponse() async throws {
        let session = makeMockSession()
        let config = AIProviderConfig(
            kind: .openAICompatible,
            name: "Datasmith AI",
            baseURL: "https://datasmith.example.com/v1",
            modelName: "datasmith-writer",
            temperature: 0.2,
            maxOutputTokens: 512,
            requestTimeoutSeconds: 20
        )
        let secrets = InMemorySecretStore(initial: [config.keychainAccount: "sk-test-1234"])

        MockURLProtocol.handler = { request in
            #expect(request.url?.absoluteString == "https://datasmith.example.com/v1/chat/completions")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test-1234")
            let bodyData = readBody(from: request) ?? Data()
            let json = try JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
            #expect(json?["model"] as? String == "datasmith-writer")
            #expect(json?["max_tokens"] as? Int == 512)

            let messages = json?["messages"] as? [[String: Any]] ?? []
            #expect(messages.count == 2)
            let userContent = messages[1]["content"] as? String ?? ""
            #expect(userContent.contains("Added new clubs as requested and configured the respective fee."))

            let payload = """
            {"choices":[{"message":{"content":"The new clubs have been added as requested, and the respective fees have been configured."}}]}
            """.data(using: .utf8)!
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            return (response, payload)
        }

        let provider = AIProviderFactory.makeProvider(config: config, secretStore: secrets, session: session)
        let result = try await provider.rewrite(
            text: "Added new clubs as requested and configured the respective fee.",
            systemPrompt: DefaultPrompts.defaultRewriteProfessionallyPrompt,
            customInstruction: nil
        )
        #expect(result == "The new clubs have been added as requested, and the respective fees have been configured.")
    }

    @Test("Anthropic adapter sends x-api-key and parses content blocks")
    func testAnthropicAdapter() async throws {
        let session = makeMockSession()
        let config = AIProviderConfig(
            kind: .anthropic,
            name: "Anthropic",
            baseURL: "https://api.anthropic.com/v1",
            modelName: "claude-sonnet-4-20250514"
        )
        let secrets = InMemorySecretStore(initial: [config.keychainAccount: "sk-ant-test"])

        MockURLProtocol.handler = { request in
            #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
            #expect(request.value(forHTTPHeaderField: "x-api-key") == "sk-ant-test")
            #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
            let payload = """
            {"content":[{"type":"text","text":"Please let me know by Friday at 3 PM."}]}
            """.data(using: .utf8)!
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, payload)
        }

        let provider = AIProviderFactory.makeProvider(config: config, secretStore: secrets, session: session)
        let result = try await provider.rewrite(text: "pls tell me by friday 3pm", systemPrompt: "Rewrite", customInstruction: nil)
        #expect(result == "Please let me know by Friday at 3 PM.")
    }

    @Test("Ollama adapter supports local /api/chat and /api/tags without API key")
    func testOllamaAdapter() async throws {
        let session = makeMockSession()
        let config = AIProviderConfig(
            kind: .ollama,
            name: "Ollama",
            baseURL: "http://localhost:11434",
            modelName: "llama3.2"
        )
        let secrets = InMemorySecretStore()

        MockURLProtocol.handler = { request in
            if request.url?.path == "/api/tags" {
                let tags = """
                {"models":[{"name":"llama3.2"},{"name":"qwen2.5:14b"}]}
                """.data(using: .utf8)!
                return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, tags)
            }
            #expect(request.url?.absoluteString == "http://localhost:11434/api/chat")
            let chat = """
            {"message":{"role":"assistant","content":"The invoice for $1,250 has been settled."},"done":true}
            """.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, chat)
        }

        let provider = AIProviderFactory.makeProvider(config: config, secretStore: secrets, session: session)
        let models = try await provider.fetchAvailableModels()
        #expect(models == ["llama3.2", "qwen2.5:14b"])
        let result = try await provider.rewrite(text: "paid $1,250 invoice", systemPrompt: "Rewrite", customInstruction: nil)
        #expect(result == "The invoice for $1,250 has been settled.")
    }

    @Test("HTTP 401, 429, empty response, and timeout map to safe structured errors")
    func testErrorMapping() async throws {
        let session = makeMockSession()
        let config = AIProviderConfig(kind: .openAI, name: "OpenAI", modelName: "gpt-4o-mini")
        let secrets = InMemorySecretStore(initial: [config.keychainAccount: "bad-key"])
        let provider = AIProviderFactory.makeProvider(config: config, secretStore: secrets, session: session)

        MockURLProtocol.handler = { request in
            let body = #"{"error":{"message":"Incorrect API key"}}"#.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!, body)
        }
        await #expect(throws: AIProviderError.authenticationFailed("Check the API key for OpenAI (Incorrect API key).")) {
            _ = try await provider.rewrite(text: "hi", systemPrompt: "s", customInstruction: nil)
        }

        MockURLProtocol.handler = { request in
            let body = #"{"error":{"message":"Too many requests"}}"#.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!, body)
        }
        await #expect(throws: AIProviderError.rateLimited("Too many requests")) {
            _ = try await provider.rewrite(text: "hi", systemPrompt: "s", customInstruction: nil)
        }

        MockURLProtocol.handler = { request in
            let body = #"{"choices":[{"message":{"content":"   "}}]}"#.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        await #expect(throws: AIProviderError.emptyResponse) {
            _ = try await provider.rewrite(text: "hi", systemPrompt: "s", customInstruction: nil)
        }

        MockURLProtocol.handler = { _ in
            throw URLError(.timedOut)
        }
        await #expect(throws: AIProviderError.timeout) {
            _ = try await provider.rewrite(text: "hi", systemPrompt: "s", customInstruction: nil)
        }
    }

    @Test("Response sanitizer strips accidental fences/tags while rejecting blank output")
    func testSanitizer() throws {
        let fenced = """
        ```
        <selected_text>
        "The deployment is live."
        </selected_text>
        ```
        """
        let clean = try AIResponseSanitizer.sanitize(fenced, originalInput: "deployment live now")
        #expect(clean == "The deployment is live.")

        #expect(throws: AIProviderError.emptyResponse) {
            _ = try AIResponseSanitizer.sanitize("   \n ", originalInput: "test")
        }
    }

    @Test("OpenAI-compatible SSE streaming emits incremental chunks and final sanitized text")
    func testOpenAIStreamingSSE() async throws {
        let session = makeMockSession()
        let config = AIProviderConfig(
            kind: .openAI,
            name: "OpenAI",
            baseURL: "https://api.openai.com/v1",
            modelName: "gpt-4o-mini"
        )
        let secrets = InMemorySecretStore(initial: [config.keychainAccount: "sk-stream"])
        MockURLProtocol.handler = { request in
            let sse = """
            data: {"choices":[{"delta":{"content":"The new clubs "}}]}

            data: {"choices":[{"delta":{"content":"have been added."}}]}

            data: [DONE]

            """.data(using: .utf8)!
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            return (response, sse)
        }

        let provider = AIProviderFactory.makeProvider(config: config, secretStore: secrets, session: session)
        var chunks: [String] = []
        for try await partial in provider.rewriteStreaming(
            text: "Added new clubs",
            systemPrompt: "Rewrite",
            customInstruction: nil
        ) {
            chunks.append(partial)
        }
        #expect(chunks.last == "The new clubs have been added.")
        #expect(chunks.count == 2)
    }

    @Test("OpenRouter Gemma 4 SSE handles keepalive comments, ignores reasoning tokens, and surfaces stream errors")
    func testOpenRouterGemma4StreamingAndErrors() async throws {
        let session = makeMockSession()
        let config = AIProviderConfig(
            kind: .openAICompatible,
            name: "OpenRouter",
            baseURL: "https://openrouter.ai/api/v1",
            modelName: "google/gemma-4-26b-a4b-it"
        )
        let secrets = InMemorySecretStore(initial: [config.keychainAccount: "sk-or-v1-test"])

        MockURLProtocol.handler = { request in
            #expect(request.url?.absoluteString == "https://openrouter.ai/api/v1/chat/completions")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-or-v1-test")
            let sse = """
            : OPENROUTER PROCESSING

            data: {"choices":[{"delta":{"reasoning":"thinking..."}}]}

            data: {"choices":[{"delta":{"content":"The new clubs have been added."}}]}

            data: [DONE]

            """.data(using: .utf8)!
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            return (response, sse)
        }

        let provider = AIProviderFactory.makeProvider(config: config, secretStore: secrets, session: session)
        var lastChunk = ""
        for try await partial in provider.rewriteStreaming(
            text: "Added new clubs.",
            systemPrompt: DefaultPrompts.defaultRewriteProfessionallyPrompt,
            customInstruction: nil
        ) {
            lastChunk = partial
        }
        #expect(lastChunk == "The new clubs have been added.")

        MockURLProtocol.handler = { request in
            let body = #"{"error":{"code":402,"message":"Insufficient credits"}}"#.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 402, httpVersion: nil, headerFields: nil)!, body)
        }
        await #expect(throws: AIProviderError.httpError(statusCode: 402, message: "Insufficient credits on OpenRouter (Insufficient credits).")) {
            _ = try await provider.rewrite(text: "hi", systemPrompt: "s", customInstruction: nil)
        }

        MockURLProtocol.handler = { request in
            let sseErr = """
            data: {"error":{"code":502,"message":"Upstream provider error"}}

            """.data(using: .utf8)!
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            return (response, sseErr)
        }
        do {
            for try await _ in provider.rewriteStreaming(text: "hi", systemPrompt: "s", customInstruction: nil) {}
            Issue.record("Expected mid-stream 502 error")
        } catch let err as AIProviderError {
            #expect(err == .httpError(statusCode: 502, message: "Upstream provider failure on OpenRouter (Upstream provider error)."))
        }
    }

    @Test("Groq adapter targets /openai/v1/chat/completions with openai/gpt-oss-20b")
    func testGroqProviderConfigurationAndRequest() async throws {
        let session = makeMockSession()
        let config = AIProviderConfig(
            kind: .openAICompatible,
            name: "Groq",
            baseURL: "https://api.groq.com/openai/v1",
            modelName: "openai/gpt-oss-20b",
            temperature: 0.2,
            maxOutputTokens: 2048
        )
        let secrets = InMemorySecretStore(initial: [config.keychainAccount: "gsk_test_123"])

        MockURLProtocol.handler = { request in
            #expect(request.url?.absoluteString == "https://api.groq.com/openai/v1/chat/completions")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer gsk_test_123")
            let bodyData = readBody(from: request) ?? Data()
            let json = try JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
            #expect(json?["model"] as? String == "openai/gpt-oss-20b")
            #expect(json?["max_tokens"] as? Int == 2048)

            let payload = """
            {"choices":[{"message":{"content":"The deployment is now live."}}]}
            """.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, payload)
        }

        let provider = AIProviderFactory.makeProvider(config: config, secretStore: secrets, session: session)
        let result = try await provider.rewrite(
            text: "deployment live now",
            systemPrompt: DefaultPrompts.defaultRewriteProfessionallyPrompt,
            customInstruction: nil
        )
        #expect(result == "The deployment is now live.")
    }

    @Test("Auto-failover switches from OpenRouter to Groq on failure and skips unconfigured providers")
    @MainActor
    func testAutoFailoverOpenRouterToGroq() async throws {
        let session = makeMockSession()
        let openRouter = AIProviderConfig(
            kind: .openAICompatible,
            name: "OpenRouter",
            baseURL: "https://openrouter.ai/api/v1",
            modelName: "google/gemma-4-26b-a4b-it",
            isFallbackEnabled: true
        )
        let openAIWithoutKey = AIProviderConfig(
            kind: .openAI,
            name: "OpenAI",
            baseURL: "https://api.openai.com/v1",
            modelName: "gpt-4o-mini",
            isFallbackEnabled: true
        )
        let groq = AIProviderConfig(
            kind: .openAICompatible,
            name: "Groq",
            baseURL: "https://api.groq.com/openai/v1",
            modelName: "openai/gpt-oss-20b",
            isFallbackEnabled: true
        )

        let secrets = InMemorySecretStore(initial: [
            openRouter.keychainAccount: "sk-or-1",
            groq.keychainAccount: "gsk-2"
        ])

        let chain = ProviderFailoverCoordinator.candidateChain(
            primary: openRouter,
            allProviders: [openRouter, openAIWithoutKey, groq],
            autoFailoverEnabled: true,
            secretStore: secrets
        )
        #expect(chain.map(\.name) == ["OpenRouter", "Groq"])

        var calledHosts: [String] = []
        MockURLProtocol.handler = { request in
            let host = request.url?.host ?? ""
            calledHosts.append(host)
            if host == "openrouter.ai" {
                let err = #"{"error":{"code":429,"message":"Rate limited"}}"#.data(using: .utf8)!
                return (HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!, err)
            }
            let sse = """
            data: {"choices":[{"delta":{"content":"The deployment is live."}}]}

            data: [DONE]

            """.data(using: .utf8)!
            return (
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!,
                sse
            )
        }

        var notices: [String?] = []
        let outcome = try await ProviderFailoverCoordinator.rewriteStreamingWithFailover(
            text: "deployment is live",
            systemPrompt: DefaultPrompts.defaultRewriteProfessionallyPrompt,
            customInstruction: nil,
            primary: openRouter,
            allProviders: [openRouter, openAIWithoutKey, groq],
            autoFailoverEnabled: true,
            secretStore: secrets,
            session: session,
            onProviderActive: { _, notice in
                notices.append(notice)
            },
            onPartialText: { _ in }
        )

        #expect(calledHosts == ["openrouter.ai", "api.groq.com"])
        #expect(outcome.usedProvider.id == groq.id)
        #expect(outcome.rewrittenText == "The deployment is live.")
        #expect(outcome.switchedFrom == ["OpenRouter"])
        #expect(notices.last??.contains("auto-switched to Groq") == true)
    }

    @Test("Auto-failover disabled stops on primary error without contacting secondary provider")
    func testAutoFailoverDisabledStopsAtPrimary() async throws {
        let session = makeMockSession()
        let openRouter = AIProviderConfig(
            kind: .openAICompatible,
            name: "OpenRouter",
            baseURL: "https://openrouter.ai/api/v1",
            modelName: "google/gemma-4-26b-a4b-it"
        )
        let groq = AIProviderConfig(
            kind: .openAICompatible,
            name: "Groq",
            baseURL: "https://api.groq.com/openai/v1",
            modelName: "openai/gpt-oss-20b"
        )
        let secrets = InMemorySecretStore(initial: [
            openRouter.keychainAccount: "sk-or-1",
            groq.keychainAccount: "gsk-2"
        ])

        var calledHosts: [String] = []
        MockURLProtocol.handler = { request in
            calledHosts.append(request.url?.host ?? "")
            let err = #"{"error":{"code":502,"message":"Upstream failure"}}"#.data(using: .utf8)!
            return (HTTPURLResponse(url: request.url!, statusCode: 502, httpVersion: nil, headerFields: nil)!, err)
        }

        do {
            _ = try await ProviderFailoverCoordinator.rewriteStreamingWithFailover(
                text: "hello",
                systemPrompt: "Rewrite",
                customInstruction: nil,
                primary: openRouter,
                allProviders: [openRouter, groq],
                autoFailoverEnabled: false,
                secretStore: secrets,
                session: session,
                onProviderActive: { _, _ in },
                onPartialText: { _ in }
            )
            Issue.record("Expected primary failure when auto-failover is disabled")
        } catch {
            #expect(calledHosts == ["openrouter.ai"])
        }
    }

    @Test("OpenRouter metadata.provider_name and metadata.raw are surfaced in error messages")
    func testOpenRouterMetadataErrorExtraction() {
        let json = """
        {"error":{"message":"Provider returned error","code":429,"metadata":{"provider_name":"Google AI Studio","raw":"Resource has been exhausted (e.g. check quota)."}}}
        """.data(using: .utf8)!
        let mapped = AIProviderRequestHelpers.mapHTTPStatus(429, bodyData: json, providerName: "OpenRouter")
        #expect(mapped == .rateLimited("Google AI Studio: Resource has been exhausted (e.g. check quota)."))
    }
}
