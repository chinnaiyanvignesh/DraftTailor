import AppKit
import Foundation

/// Native macOS `NSServices` handler registered on `NSApp.servicesProvider`.
/// Always delivers selected text to the Preview workflow — NEVER auto-replaces text.
@MainActor
public final class ServicesProvider: NSObject {
    public var onServiceInvoke: ((_ selectedText: String, _ serviceMessage: String) -> Void)?

    @objc public func rewriteProfessionally(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        handle(pboard, serviceMessage: "rewriteProfessionally", error: error)
    }

    @objc public func fixGrammar(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        handle(pboard, serviceMessage: "fixGrammar", error: error)
    }

    @objc public func makeMoreNatural(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        handle(pboard, serviceMessage: "makeMoreNatural", error: error)
    }

    @objc public func makeConcise(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        handle(pboard, serviceMessage: "makeConcise", error: error)
    }

    @objc public func makeMorePolite(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        handle(pboard, serviceMessage: "makeMorePolite", error: error)
    }

    @objc public func makeMoreDirect(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        handle(pboard, serviceMessage: "makeMoreDirect", error: error)
    }

    @objc public func customInstruction(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        handle(pboard, serviceMessage: "customInstruction", error: error)
    }

    public func extractPlainText(from pboard: NSPasteboard) -> String? {
        if let str = pboard.string(forType: .string) {
            return str
        }
        if let objects = pboard.readObjects(forClasses: [NSString.self], options: nil) as? [String],
           let first = objects.first {
            return first
        }
        return nil
    }

    @discardableResult
    public func dispatchServiceText(_ rawText: String?, serviceMessage: String) -> String? {
        guard let text = rawText, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Please select text before invoking AI Writing Assistant."
        }
        onServiceInvoke?(text, serviceMessage)
        return nil
    }

    private func handle(_ pboard: NSPasteboard, serviceMessage: String, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        if let message = dispatchServiceText(extractPlainText(from: pboard), serviceMessage: serviceMessage) {
            error.pointee = message as NSString
        }
    }
}
