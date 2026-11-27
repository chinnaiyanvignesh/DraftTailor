import Foundation

/// Normalizes and validates model output before showing it in the preview UI.
public enum AIResponseSanitizer {
    /// Cleans accidental wrapping (whitespace/fences) and rejects empty responses.
    public static func sanitize(_ raw: String, originalInput: String) throws -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip enclosing markdown code fences only if the original input did not use them.
        if !originalInput.contains("```"),
           cleaned.hasPrefix("```"),
           cleaned.hasSuffix("```"),
           cleaned.count >= 6 {
            var lines = cleaned.components(separatedBy: .newlines)
            if lines.count >= 2 {
                lines.removeFirst()
                if lines.last?.trimmingCharacters(in: .whitespaces) == "```" {
                    lines.removeLast()
                }
                cleaned = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Strip accidental XML tag echo if a model wraps its response in <selected_text>.
        if cleaned.hasPrefix("<selected_text>") && cleaned.hasSuffix("</selected_text>") {
            cleaned = String(cleaned.dropFirst("<selected_text>".count).dropLast("</selected_text>".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Strip surrounding straight/smart quotes only when the original was not quoted.
        if !isWrappedInQuotes(originalInput), isWrappedInQuotes(cleaned), cleaned.count >= 2 {
            let inner = String(cleaned.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            if !inner.isEmpty {
                cleaned = inner
            }
        }

        guard !cleaned.isEmpty else {
            throw AIProviderError.emptyResponse
        }
        return cleaned
    }

    private static func isWrappedInQuotes(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return false }
        return (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\""))
            || (trimmed.hasPrefix("“") && trimmed.hasSuffix("”"))
    }
}
