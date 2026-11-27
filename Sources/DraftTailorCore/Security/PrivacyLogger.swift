import Foundation
import os

/// Privacy-preserving diagnostic logger.
/// NEVER logs API keys, authorization headers, email text, prompts, or rewritten outputs.
public enum PrivacyLogger {
    private static let logger = Logger(subsystem: "com.drafttailor.app", category: "runtime")

    public static func info(_ message: String) {
        logger.info("\(message, privacy: .public)")
    }

    public static func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
    }

    public static func requestEvent(providerKind: ProviderKind, statusCode: Int?, outcome: String) {
        let codeStr = statusCode.map(String.init) ?? "none"
        logger.info("provider=\(providerKind.rawValue, privacy: .public) status=\(codeStr, privacy: .public) outcome=\(outcome, privacy: .public)")
    }
}
