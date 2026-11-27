import AppKit
import ApplicationServices
import Carbon
import Foundation

/// Pure evaluator for verifying that the active app, focused element, and selected text
/// have not drifted between capture and explicit user acceptance.
public enum SelectionDriftEvaluator {
    public enum Verdict: Equatable, Sendable {
        case safe
        case switchedApp(reason: String)
        case selectionChanged(reason: String)
    }

    public static func evaluate(
        capturedBundleID: String?,
        currentFrontmostBundleID: String?,
        ownBundleID: String?,
        userSwitchedToThirdPartyApp: Bool,
        capturedNormalizedText: String,
        liveSelectedText: String?,
        capturedRange: CFRange? = nil,
        liveRange: CFRange? = nil
    ) -> Verdict {
        if userSwitchedToThirdPartyApp {
            return .switchedApp(reason: "You switched to another application while the rewrite was processing.")
        }

        if let currentFrontmostBundleID,
           let capturedBundleID,
           currentFrontmostBundleID != capturedBundleID,
           currentFrontmostBundleID != ownBundleID {
            return .switchedApp(reason: "Active application changed before replacement.")
        }

        if let liveSelectedText {
            let normalizedLive = SelectionContext.normalizeLineEndings(liveSelectedText)
            if normalizedLive != capturedNormalizedText {
                if normalizedLive.isEmpty {
                    return .selectionChanged(reason: "The original text selection is no longer selected.")
                }
                return .selectionChanged(reason: "The selected text changed while processing.")
            }
        }

        if let capturedRange, let liveRange {
            if capturedRange.location != liveRange.location || capturedRange.length != liveRange.length {
                return .selectionChanged(reason: "The cursor or selection range moved before acceptance.")
            }
        }

        return .safe
    }
}

/// Encapsulates macOS Accessibility capture, selection-only bounds lookup,
/// drift verification, and safe replacement (AX or verified clipboard paste).
@MainActor
public final class AccessibilityService {
    public static let shared = AccessibilityService()

    private let axMessagingTimeout: Float = 0.45

    public init() {}

    // MARK: - Permissions

    public var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    public func requestTrustPrompt() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Capture (Selection Only)

    public enum CaptureError: LocalizedError {
        case accessibilityDenied
        case secureInputActive
        case noFrontmostApp
        case noSelection

        public var errorDescription: String? {
            switch self {
            case .accessibilityDenied:
                return "Accessibility permission is required to capture selected text via keyboard shortcut. Grant access in System Settings → Privacy & Security → Accessibility."
            case .secureInputActive:
                return "Secure input is active (such as a password field). DraftTailor refuses to read secure fields."
            case .noFrontmostApp:
                return "Could not identify the active application."
            case .noSelection:
                return "No text is selected. Highlight text in Apple Mail and try again."
            }
        }
    }

    /// Captures ONLY the explicitly selected text from the target application.
    /// Never reads full email bodies, recipients, subjects, or attachments.
    public func captureCurrentSelection(targetApp: NSRunningApplication?, preserveClipboard: Bool) async throws -> SelectionContext {
        guard isTrusted else {
            throw CaptureError.accessibilityDenied
        }
        guard !IsSecureEventInputEnabled() else {
            throw CaptureError.secureInputActive
        }
        guard let app = targetApp ?? NSWorkspace.shared.frontmostApplication else {
            throw CaptureError.noFrontmostApp
        }

        let focused = focusedElement(forPID: app.processIdentifier)
        if let focused, isSecureElement(focused) {
            throw CaptureError.secureInputActive
        }

        var capturedRange: CFRange?
        var anchorRect: CGRect?

        if let focused {
            capturedRange = readSelectedRange(from: focused)
            anchorRect = readSelectionBounds(from: focused, range: capturedRange)

            // 1. Direct AXSelectedText (reads ONLY selected text).
            if let axSelected = readSelectedText(from: focused), !axSelected.isEmpty {
                return SelectionContext(
                    originalText: axSelected,
                    sourcePID: app.processIdentifier,
                    sourceBundleIdentifier: app.bundleIdentifier,
                    sourceAppName: app.localizedName,
                    captureMethod: .accessibility,
                    focusedElement: focused,
                    capturedAXRange: capturedRange,
                    anchorRect: anchorRect
                )
            }

            // 2. Parameterized AXStringForRange for ONLY the selected range (never full value).
            if let range = capturedRange, range.length > 0,
               let rangeText = readStringForRange(range, from: focused), !rangeText.isEmpty {
                return SelectionContext(
                    originalText: rangeText,
                    sourcePID: app.processIdentifier,
                    sourceBundleIdentifier: app.bundleIdentifier,
                    sourceAppName: app.localizedName,
                    captureMethod: .accessibility,
                    focusedElement: focused,
                    capturedAXRange: range,
                    anchorRect: anchorRect
                )
            }
        }

        // 3. Controlled Cmd+C fallback (used when Mail's WebKit editor omits AXSelectedText).
        if let copied = await probeSelectionViaCommandC(preserveClipboard: preserveClipboard), !copied.isEmpty {
            return SelectionContext(
                originalText: copied,
                sourcePID: app.processIdentifier,
                sourceBundleIdentifier: app.bundleIdentifier,
                sourceAppName: app.localizedName,
                captureMethod: .clipboardFallback,
                focusedElement: focused,
                capturedAXRange: capturedRange,
                anchorRect: anchorRect
            )
        }

        throw CaptureError.noSelection
    }

    /// Enriches a `macOS Services` invocation (where Services already supplied `selectedText`)
    /// with target `focusedElement` and screen anchor bounds when Accessibility is enabled.
    public func buildServicesSelectionContext(selectedText: String, targetApp: NSRunningApplication) -> SelectionContext {
        var focused: AXUIElement?
        var range: CFRange?
        var bounds: CGRect?

        if isTrusted {
            focused = focusedElement(forPID: targetApp.processIdentifier)
            if let focused {
                range = readSelectedRange(from: focused)
                bounds = readSelectionBounds(from: focused, range: range)
            }
        }

        return SelectionContext(
            originalText: selectedText,
            sourcePID: targetApp.processIdentifier,
            sourceBundleIdentifier: targetApp.bundleIdentifier,
            sourceAppName: targetApp.localizedName,
            captureMethod: .services,
            focusedElement: focused,
            capturedAXRange: range,
            anchorRect: bounds
        )
    }

    // MARK: - Replacement (After Explicit Acceptance Only)

    public func replaceSelection(
        context: SelectionContext,
        with rewrittenText: String,
        userSwitchedToThirdPartyApp: Bool,
        preserveClipboard: Bool
    ) async -> ReplacementOutcome {
        guard isTrusted else {
            return .failedAccessibilityDenied
        }
        guard let sourceApp = NSRunningApplication(processIdentifier: context.sourcePID), !sourceApp.isTerminated else {
            return .failedFocusOrAppChanged(reason: "The original application is no longer running.")
        }

        let preCheck = SelectionDriftEvaluator.evaluate(
            capturedBundleID: context.sourceBundleIdentifier,
            currentFrontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            ownBundleID: Bundle.main.bundleIdentifier,
            userSwitchedToThirdPartyApp: userSwitchedToThirdPartyApp,
            capturedNormalizedText: context.normalizedOriginalText,
            liveSelectedText: nil
        )
        if case .switchedApp(let reason) = preCheck {
            return .failedFocusOrAppChanged(reason: reason)
        }

        // Bring the source application back into focus cleanly before verifying selection.
        let activated = await ensureAppActive(sourceApp, timeoutMS: 500)
        guard activated else {
            return .failedFocusOrAppChanged(reason: "Could not reactivate \(context.sourceAppName ?? "the target app").")
        }

        let currentFocused = focusedElement(forPID: context.sourcePID)
        if let currentFocused, isSecureElement(currentFocused) {
            return .failedUnsupportedField(reason: "Focused element is a secure field.")
        }

        // Check focused element identity when both are available and not WebKit proxy differences.
        if let capturedEl = context.focusedElement, let currentFocused, !CFEqual(capturedEl, currentFocused) {
            let capturedRole = stringAttribute(kAXRoleAttribute, of: capturedEl)
            let currentRole = stringAttribute(kAXRoleAttribute, of: currentFocused)
            if capturedRole != currentRole {
                return .failedFocusOrAppChanged(reason: "Focus moved to a different field.")
            }
        }

        // Verify live selection still matches originalText before touching anything.
        let liveRange = currentFocused.flatMap { readSelectedRange(from: $0) }
        var liveSelectedText = currentFocused.flatMap { readSelectedText(from: $0) }
        if (liveSelectedText == nil || liveSelectedText?.isEmpty == true),
           let currentFocused, let liveRange, liveRange.length > 0 {
            liveSelectedText = readStringForRange(liveRange, from: currentFocused)
        }
        if liveSelectedText == nil || liveSelectedText?.isEmpty == true {
            // In WebKit Mail compose views, verify via controlled Cmd+C probe so we never overwrite a moved selection.
            liveSelectedText = await probeSelectionViaCommandC(preserveClipboard: true)
        }

        let driftVerdict = SelectionDriftEvaluator.evaluate(
            capturedBundleID: context.sourceBundleIdentifier,
            currentFrontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            ownBundleID: Bundle.main.bundleIdentifier,
            userSwitchedToThirdPartyApp: userSwitchedToThirdPartyApp,
            capturedNormalizedText: context.normalizedOriginalText,
            liveSelectedText: liveSelectedText,
            capturedRange: context.capturedAXRange,
            liveRange: liveRange
        )

        switch driftVerdict {
        case .switchedApp(let reason):
            return .failedFocusOrAppChanged(reason: reason)
        case .selectionChanged(let reason):
            return .failedSelectionChanged(reason: reason)
        case .safe:
            break
        }

        // Strategy 1: Direct AX replacement for native non-WebArea fields when settable.
        if let targetEl = currentFocused ?? context.focusedElement,
           context.captureMethod == .accessibility,
           stringAttribute(kAXRoleAttribute, of: targetEl) != "AXWebArea",
           isAttributeSettable(kAXSelectedTextAttribute, of: targetEl) {
            let err = AXUIElementSetAttributeValue(targetEl, kAXSelectedTextAttribute as CFString, rewrittenText as CFTypeRef)
            if err == .success {
                // Verify selection collapsed or changed rather than silently failing.
                try? await Task.sleep(nanoseconds: 60_000_000)
                let after = readSelectedText(from: targetEl)
                if after == nil || after?.isEmpty == true || after == rewrittenText {
                    return .replacedDirectly
                }
            }
        }

        // Strategy 2: Controlled plain-text clipboard paste fallback (preserves Apple Mail formatting & style).
        return await replaceViaVerifiedClipboardPaste(rewrittenText, preserveClipboard: preserveClipboard)
    }

    // MARK: - AX & Event Helpers

    private func focusedElement(forPID pid: pid_t) -> AXUIElement? {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, axMessagingTimeout)
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &value)
        guard err == .success, let value else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, axMessagingTimeout)
        return element
    }

    private func isSecureElement(_ element: AXUIElement) -> Bool {
        stringAttribute(kAXRoleAttribute, of: element) == "AXSecureTextField"
    }

    private func stringAttribute(_ attr: String, of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attr as CFString, &value)
        guard err == .success else { return nil }
        if let str = value as? String {
            return str
        }
        if let attrStr = value as? NSAttributedString {
            return attrStr.string
        }
        return nil
    }

    private func readSelectedText(from element: AXUIElement) -> String? {
        stringAttribute(kAXSelectedTextAttribute, of: element)
    }

    private func readSelectedRange(from element: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value)
        guard err == .success, let axValue = value, CFGetTypeID(axValue) == AXValueGetTypeID() else {
            return nil
        }
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue(axValue as! AXValue, .cfRange, &range) else {
            return nil
        }
        return range
    }

    private func readStringForRange(_ range: CFRange, from element: AXUIElement) -> String? {
        var mutableRange = range
        guard let rangeValue = AXValueCreate(.cfRange, &mutableRange) else { return nil }
        var value: CFTypeRef?
        let err = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXStringForRangeParameterizedAttribute as CFString,
            rangeValue,
            &value
        )
        guard err == .success else { return nil }
        if let str = value as? String { return str }
        if let attr = value as? NSAttributedString { return attr.string }
        return nil
    }

    private func readSelectionBounds(from element: AXUIElement, range: CFRange?) -> CGRect? {
        if var mutableRange = range, mutableRange.length > 0,
           let rangeValue = AXValueCreate(.cfRange, &mutableRange) {
            var boundsValue: CFTypeRef?
            let err = AXUIElementCopyParameterizedAttributeValue(
                element,
                kAXBoundsForRangeParameterizedAttribute as CFString,
                rangeValue,
                &boundsValue
            )
            if err == .success, let axBounds = boundsValue, CFGetTypeID(axBounds) == AXValueGetTypeID() {
                var rect = CGRect.zero
                if AXValueGetValue(axBounds as! AXValue, .cgRect, &rect), !rect.isEmpty {
                    return convertAXRectToAppKitScreen(rect)
                }
            }
        }

        // Fallback to element frame if range bounds aren't exposed.
        var posVal: CFTypeRef?
        var sizeVal: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posVal) == .success,
           AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeVal) == .success,
           let posAX = posVal, let sizeAX = sizeVal {
            var pos = CGPoint.zero
            var size = CGSize.zero
            if AXValueGetValue(posAX as! AXValue, .cgPoint, &pos),
               AXValueGetValue(sizeAX as! AXValue, .cgSize, &size),
               size.width > 0 && size.height > 0 {
                return convertAXRectToAppKitScreen(CGRect(origin: pos, size: size))
            }
        }
        return nil
    }

    /// AX coordinates originate at top-left of primary screen; AppKit `NSWindow` uses bottom-left.
    private func convertAXRectToAppKitScreen(_ axRect: CGRect) -> CGRect {
        guard let primaryHeight = NSScreen.screens.first?.frame.height else {
            return axRect
        }
        return CGRect(
            x: axRect.origin.x,
            y: primaryHeight - axRect.origin.y - axRect.height,
            width: axRect.width,
            height: axRect.height
        )
    }

    private func isAttributeSettable(_ attribute: String, of element: AXUIElement) -> Bool {
        var settable = DarwinBoolean(false)
        let err = AXUIElementIsAttributeSettable(element, attribute as CFString, &settable)
        return err == .success && settable.boolValue
    }

    private func ensureAppActive(_ app: NSRunningApplication, timeoutMS: Int) async -> Bool {
        if app.isActive { return true }
        app.activate(options: [])
        let deadline = Date().addingTimeInterval(Double(timeoutMS) / 1000.0)
        while Date() < deadline {
            if app.isActive { return true }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        return app.isActive
    }

    private func probeSelectionViaCommandC(preserveClipboard: Bool) async -> String? {
        let pasteboard = NSPasteboard.general
        let snapshot = preserveClipboard ? PasteboardHelper.snapshot(from: pasteboard) : nil
        let initialCount = pasteboard.changeCount

        postCommandKey(virtualKey: CGKeyCode(kVK_ANSI_C))

        var copied: String?
        let deadline = Date().addingTimeInterval(0.45)
        while Date() < deadline {
            if pasteboard.changeCount != initialCount {
                copied = pasteboard.string(forType: .string)
                break
            }
            try? await Task.sleep(nanoseconds: 15_000_000)
        }

        let afterCopyCount = pasteboard.changeCount
        if let snapshot {
            _ = PasteboardHelper.restoreIfUnchanged(snapshot, expectedChangeCount: afterCopyCount, to: pasteboard)
        }
        return copied
    }

    private func replaceViaVerifiedClipboardPaste(_ text: String, preserveClipboard: Bool) async -> ReplacementOutcome {
        let pasteboard = NSPasteboard.general
        let snapshot = preserveClipboard ? PasteboardHelper.snapshot(from: pasteboard) : nil
        let ourChangeCount = PasteboardHelper.writeTransientPlainText(text, to: pasteboard)

        // Small settle delay ensures Mail's responder chain is ready after activation.
        try? await Task.sleep(nanoseconds: 40_000_000)
        let posted = postCommandKey(virtualKey: CGKeyCode(kVK_ANSI_V))
        guard posted else {
            if let snapshot {
                _ = PasteboardHelper.restoreIfUnchanged(snapshot, expectedChangeCount: ourChangeCount, to: pasteboard)
            }
            return .failedClipboardPaste(reason: "Could not synthesize Paste event.")
        }

        if let snapshot {
            // Allow target app time to read pasteboard before restoring, and only restore if unchanged.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 500_000_000)
                _ = PasteboardHelper.restoreIfUnchanged(snapshot, expectedChangeCount: ourChangeCount, to: pasteboard)
            }
        }
        return .replacedViaClipboardPaste
    }

    @discardableResult
    private func postCommandKey(virtualKey: CGKeyCode) -> Bool {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return false }

        // Clear potentially held modifiers (e.g. Option/Shift from hotkey invocation) to prevent stuck modifiers.
        if let clearDown = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
            clearDown.type = .flagsChanged
            clearDown.flags = []
            clearDown.post(tap: .cgAnnotatedSessionEventTap)
        }

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: false) else {
            return false
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cgAnnotatedSessionEventTap)
        keyUp.post(tap: .cgAnnotatedSessionEventTap)

        if let clearUp = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
            clearUp.type = .flagsChanged
            clearUp.flags = []
            clearUp.post(tap: .cgAnnotatedSessionEventTap)
        }
        return true
    }
}
