import AppKit
import ApplicationServices
import Foundation

/// How the original selection was captured.
public enum CaptureMethod: String, Sendable {
    case services
    case accessibility
    case clipboardFallback
}

/// Immutable snapshot of the selected text and its source UI context at invocation time.
/// Never reads or retains surrounding email body, recipients, subjects, or attachments.
public struct SelectionContext: @unchecked Sendable {
    public let originalText: String
    public let normalizedOriginalText: String
    public let sourcePID: pid_t
    public let sourceBundleIdentifier: String?
    public let sourceAppName: String?
    public let captureMethod: CaptureMethod
    public let focusedElement: AXUIElement?
    public let capturedAXRange: CFRange?
    public let anchorRect: CGRect?
    public let capturedAt: Date

    public init(
        originalText: String,
        sourcePID: pid_t,
        sourceBundleIdentifier: String?,
        sourceAppName: String?,
        captureMethod: CaptureMethod,
        focusedElement: AXUIElement? = nil,
        capturedAXRange: CFRange? = nil,
        anchorRect: CGRect? = nil,
        capturedAt: Date = Date()
    ) {
        self.originalText = originalText
        self.normalizedOriginalText = SelectionContext.normalizeLineEndings(originalText)
        self.sourcePID = sourcePID
        self.sourceBundleIdentifier = sourceBundleIdentifier
        self.sourceAppName = sourceAppName
        self.captureMethod = captureMethod
        self.focusedElement = focusedElement
        self.capturedAXRange = capturedAXRange
        self.anchorRect = anchorRect
        self.capturedAt = capturedAt
    }

    public static func normalizeLineEndings(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }
}

/// Result of attempting to replace the original selection after user acceptance.
public enum ReplacementOutcome: Equatable, Sendable {
    case replacedDirectly
    case replacedViaClipboardPaste
    case failedFocusOrAppChanged(reason: String)
    case failedSelectionChanged(reason: String)
    case failedAccessibilityDenied
    case failedUnsupportedField(reason: String)
    case failedClipboardPaste(reason: String)
}

/// General application preferences (non-secret).
public struct AppPreferences: Codable, Equatable, Sendable {
    public var activeProviderID: UUID
    public var defaultActionID: String
    public var globalShortcut: KeyShortcut
    public var globalShortcutEnabled: Bool
    public var startAtLogin: Bool
    public var preserveClipboardOnFallback: Bool
    public var showInlineDiffByDefault: Bool
    public var autoFailoverEnabled: Bool

    public init(
        activeProviderID: UUID,
        defaultActionID: String = DefaultPrompts.defaultActionID,
        globalShortcut: KeyShortcut = .defaultRewriteShortcut,
        globalShortcutEnabled: Bool = true,
        startAtLogin: Bool = false,
        preserveClipboardOnFallback: Bool = true,
        showInlineDiffByDefault: Bool = false,
        autoFailoverEnabled: Bool = true
    ) {
        self.activeProviderID = activeProviderID
        self.defaultActionID = defaultActionID
        self.globalShortcut = globalShortcut
        self.globalShortcutEnabled = globalShortcutEnabled
        self.startAtLogin = startAtLogin
        self.preserveClipboardOnFallback = preserveClipboardOnFallback
        self.showInlineDiffByDefault = showInlineDiffByDefault
        self.autoFailoverEnabled = autoFailoverEnabled
    }

    enum CodingKeys: String, CodingKey {
        case activeProviderID, defaultActionID, globalShortcut, globalShortcutEnabled, startAtLogin, preserveClipboardOnFallback, showInlineDiffByDefault, autoFailoverEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        activeProviderID = try container.decode(UUID.self, forKey: .activeProviderID)
        defaultActionID = try container.decode(String.self, forKey: .defaultActionID)
        globalShortcut = try container.decode(KeyShortcut.self, forKey: .globalShortcut)
        globalShortcutEnabled = try container.decode(Bool.self, forKey: .globalShortcutEnabled)
        startAtLogin = try container.decode(Bool.self, forKey: .startAtLogin)
        preserveClipboardOnFallback = try container.decode(Bool.self, forKey: .preserveClipboardOnFallback)
        showInlineDiffByDefault = try container.decode(Bool.self, forKey: .showInlineDiffByDefault)
        autoFailoverEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoFailoverEnabled) ?? true
    }
}
