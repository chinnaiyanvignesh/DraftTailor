import AppKit
import ApplicationServices
import Foundation
import Testing
@testable import DraftTailorCore

@Suite("Selection Drift & Clipboard Safety")
struct SecurityAndSafetyTests {
    @Test("Selection drift permits own preview panel and matching Mail selection")
    func testSafeSelectionMatch() {
        let verdict = SelectionDriftEvaluator.evaluate(
            capturedBundleID: "com.apple.mail",
            currentFrontmostBundleID: "com.drafttailor.app",
            ownBundleID: "com.drafttailor.app",
            userSwitchedToThirdPartyApp: false,
            capturedNormalizedText: "Line 1\nLine 2",
            liveSelectedText: "Line 1\r\nLine 2",
            capturedRange: CFRange(location: 12, length: 13),
            liveRange: CFRange(location: 12, length: 13)
        )
        #expect(verdict == .safe)
    }

    @Test("Selection drift refuses replacement if user switched apps")
    func testAppSwitchRefusal() {
        let verdict = SelectionDriftEvaluator.evaluate(
            capturedBundleID: "com.apple.mail",
            currentFrontmostBundleID: "com.apple.Safari",
            ownBundleID: "com.drafttailor.app",
            userSwitchedToThirdPartyApp: true,
            capturedNormalizedText: "Hello",
            liveSelectedText: "Hello"
        )
        if case .switchedApp = verdict {
            // expected
        } else {
            Issue.record("Expected switchedApp verdict, got \(verdict)")
        }
    }

    @Test("Selection drift refuses replacement if selection text or range changed")
    func testSelectionChangedRefusal() {
        let textChanged = SelectionDriftEvaluator.evaluate(
            capturedBundleID: "com.apple.mail",
            currentFrontmostBundleID: "com.apple.mail",
            ownBundleID: "com.drafttailor.app",
            userSwitchedToThirdPartyApp: false,
            capturedNormalizedText: "Original sentence.",
            liveSelectedText: "Different sentence."
        )
        if case .selectionChanged = textChanged {
            // expected
        } else {
            Issue.record("Expected selectionChanged for modified text")
        }

        let rangeChanged = SelectionDriftEvaluator.evaluate(
            capturedBundleID: "com.apple.mail",
            currentFrontmostBundleID: "com.apple.mail",
            ownBundleID: "com.drafttailor.app",
            userSwitchedToThirdPartyApp: false,
            capturedNormalizedText: "Same",
            liveSelectedText: "Same",
            capturedRange: CFRange(location: 5, length: 4),
            liveRange: CFRange(location: 25, length: 4)
        )
        if case .selectionChanged = rangeChanged {
            // expected
        } else {
            Issue.record("Expected selectionChanged for moved range")
        }
    }

    @Test("Clipboard restoration guard skips restoring if user copied newer data")
    func testClipboardRestoreGuard() {
        #expect(PasteboardHelper.shouldRestore(currentChangeCount: 42, expectedChangeCount: 42) == true)
        #expect(PasteboardHelper.shouldRestore(currentChangeCount: 43, expectedChangeCount: 42) == false)
    }

    @Test("ServicesProvider routes selected text to preview without auto-replacing")
    @MainActor
    func testServicesProviderNeverAutoReplaces() {
        let provider = ServicesProvider()
        var capturedText: String?
        var capturedMessage: String?
        provider.onServiceInvoke = { text, msg in
            capturedText = text
            capturedMessage = msg
        }

        let errNil = provider.dispatchServiceText("Added new clubs as requested.", serviceMessage: "rewriteProfessionally")
        #expect(errNil == nil)
        #expect(capturedText == "Added new clubs as requested.")
        #expect(capturedMessage == "rewriteProfessionally")

        let errEmpty = provider.dispatchServiceText("   ", serviceMessage: "fixGrammar")
        #expect(errEmpty != nil)
    }
}
