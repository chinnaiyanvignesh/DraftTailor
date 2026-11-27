import AppKit
import Combine
import Foundation
import SwiftUI

/// Observable state backing the compact floating preview panel.
@MainActor
public final class PreviewSessionModel: ObservableObject {
    public let context: SelectionContext
    public let availableActions: [PromptAction]

    @Published public var providerName: String
    @Published public var modelName: String
    @Published public var failoverNotice: String?
    @Published public var selectedActionID: String
    @Published public var customInstruction: String = ""
    @Published public var rewrittenText: String = ""
    @Published public var isLoading: Bool = false
    @Published public var errorMessage: String?
    @Published public var contextWarning: String?
    @Published public var copiedConfirmation: Bool = false
    @Published public var showInlineDiff: Bool
    @Published public var needsAccessibilityForReplace: Bool = false

    public var onRunAction: ((_ action: PromptAction, _ customInstruction: String?) -> Void)?
    public var onAcceptAndReplace: (() -> Void)?
    public var onCopy: (() -> Void)?
    public var onCancel: (() -> Void)?
    public var onOpenAccessibilitySettings: (() -> Void)?

    public init(
        context: SelectionContext,
        availableActions: [PromptAction],
        initialActionID: String,
        providerName: String,
        modelName: String,
        showInlineDiff: Bool
    ) {
        self.context = context
        self.availableActions = availableActions
        self.selectedActionID = initialActionID
        self.providerName = providerName
        self.modelName = modelName
        self.showInlineDiff = showInlineDiff
    }

    public var selectedAction: PromptAction? {
        availableActions.first(where: { $0.id == selectedActionID })
    }

    public var canAcceptAndReplace: Bool {
        !isLoading
            && errorMessage == nil
            && contextWarning == nil
            && !rewrittenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var canCopy: Bool {
        !rewrittenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Custom `NSPanel` that stays floating above Apple Mail without stealing focus unnecessarily,
/// while still permitting keyboard entry when the user clicks the Custom Instruction field.
private final class FloatingPreviewPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

/// Manages the floating preview window lifecycle and monitors external app switches.
@MainActor
public final class PreviewPanelController {
    private var panel: FloatingPreviewPanel?
    private var keyMonitor: Any?

    public init() {}

    public func show(model: PreviewSessionModel) {
        close()

        let hostingView = NSHostingView(rootView: PreviewView(model: model))
        let initialSize = NSSize(width: 470, height: 420)
        let origin = preferredOrigin(for: model.context.anchorRect, panelSize: initialSize)

        let panel = FloatingPreviewPanel(
            contentRect: NSRect(origin: origin, size: initialSize),
            styleMask: [.nonactivatingPanel, .titled, .closable, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isMovableByWindowBackground = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.minSize = NSSize(width: 400, height: 320)
        panel.maxSize = NSSize(width: 680, height: 700)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = hostingView
        panel.onEscape = { [weak model] in
            model?.onCancel?()
        }

        // Standard close button triggers Cancel cleanly.
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true

        panel.orderFrontRegardless()
        if model.selectedAction?.acceptsCustomInstruction == true {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak model] event in
            guard let model else { return event }
            if event.keyCode == 53 { // Escape
                model.onCancel?()
                return nil
            }
            if event.keyCode == 36 && event.modifierFlags.contains(.command) && model.canAcceptAndReplace {
                model.onAcceptAndReplace?()
                return nil
            }
            return event
        }

        self.panel = panel
    }

    public func close() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        panel?.close()
        panel = nil
    }

    private func preferredOrigin(for anchorRect: CGRect?, panelSize: NSSize) -> NSPoint {
        let mousePoint = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(anchorRect?.origin ?? mousePoint) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let visible = targetScreen?.visibleFrame ?? NSRect(x: 100, y: 100, width: 1200, height: 800)

        var x: CGFloat
        var y: CGFloat

        if let anchorRect {
            x = anchorRect.minX
            y = anchorRect.minY - panelSize.height - 12
            if y < visible.minY + 12 {
                y = min(visible.maxY - panelSize.height - 12, anchorRect.maxY + 12)
            }
        } else {
            x = mousePoint.x - panelSize.width / 2
            y = mousePoint.y - panelSize.height - 16
            if y < visible.minY + 12 {
                y = mousePoint.y + 16
            }
        }

        x = max(visible.minX + 12, min(x, visible.maxX - panelSize.width - 12))
        y = max(visible.minY + 12, min(y, visible.maxY - panelSize.height - 12))
        return NSPoint(x: x, y: y)
    }
}
