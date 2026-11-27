import Foundation

/// Coordinates sequential auto-failover across configured AI providers when a primary request fails.
/// Never sends user text to multiple providers concurrently, and skips unconfigured remote providers.
public enum ProviderFailoverCoordinator {
    public struct FailoverOutcome: Equatable, Sendable {
        public let usedProvider: AIProviderConfig
        public let rewrittenText: String
        public let switchedFrom: [String]
    }

    /// Computes the ordered list of providers to attempt: primary first, then eligible fallbacks.
    public static func candidateChain(
        primary: AIProviderConfig,
        allProviders: [AIProviderConfig],
        autoFailoverEnabled: Bool,
        secretStore: SecretStore
    ) -> [AIProviderConfig] {
        guard autoFailoverEnabled else {
            return [primary]
        }

        var chain: [AIProviderConfig] = [primary]
        for candidate in allProviders where candidate.id != primary.id && candidate.isFallbackEnabled {
            if candidate.isLocalEndpoint {
                chain.append(candidate)
            } else {
                let key = (try? secretStore.loadSecret(forAccount: candidate.keychainAccount))?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if let key, !key.isEmpty {
                    chain.append(candidate)
                }
            }
        }
        return chain
    }

    /// Streams from the primary provider and automatically fails over sequentially to eligible
    /// fallback providers on error (never on user cancellation).
    public static func rewriteStreamingWithFailover(
        text: String,
        systemPrompt: String,
        customInstruction: String?,
        primary: AIProviderConfig,
        allProviders: [AIProviderConfig],
        autoFailoverEnabled: Bool,
        secretStore: SecretStore = KeychainSecretStore.shared,
        session: URLSession = .shared,
        onProviderActive: @Sendable @MainActor (_ provider: AIProviderConfig, _ failoverNotice: String?) -> Void,
        onPartialText: @Sendable @MainActor (_ text: String) -> Void
    ) async throws -> FailoverOutcome {
        let candidates = candidateChain(
            primary: primary,
            allProviders: allProviders,
            autoFailoverEnabled: autoFailoverEnabled,
            secretStore: secretStore
        )

        var failures: [(providerName: String, reason: String)] = []

        for (index, candidate) in candidates.enumerated() {
            try Task.checkCancellation()

            let notice: String? = failures.isEmpty ? nil : {
                let last = failures[failures.count - 1]
                return "\(last.providerName) failed — auto-switched to \(candidate.name) (\(candidate.modelName))."
            }()
            await onProviderActive(candidate, notice)
            await onPartialText("")

            let client = AIProviderFactory.makeProvider(config: candidate, secretStore: secretStore, session: session)
            var latestText = ""

            do {
                let stream = client.rewriteStreaming(
                    text: text,
                    systemPrompt: systemPrompt,
                    customInstruction: customInstruction
                )
                for try await partial in stream {
                    try Task.checkCancellation()
                    latestText = partial
                    await onPartialText(partial)
                }

                let trimmed = latestText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    throw AIProviderError.emptyResponse
                }

                return FailoverOutcome(
                    usedProvider: candidate,
                    rewrittenText: latestText,
                    switchedFrom: failures.map(\.providerName)
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch let providerError as AIProviderError {
                if case .cancelled = providerError {
                    throw AIProviderError.cancelled
                }
                failures.append((candidate.name, providerError.localizedDescription))
                PrivacyLogger.info("Failover step \(index + 1)/\(candidates.count) failed on \(candidate.kind.rawValue)")
            } catch {
                failures.append((candidate.name, error.localizedDescription))
                PrivacyLogger.info("Failover step \(index + 1)/\(candidates.count) failed on \(candidate.kind.rawValue)")
            }
        }

        if failures.count == 1 {
            throw AIProviderError.invalidConfiguration(failures[0].reason)
        }
        let summary = failures.map { "• \($0.providerName): \($0.reason)" }.joined(separator: "\n")
        throw AIProviderError.invalidConfiguration("All configured providers failed:\n\(summary)")
    }
}
