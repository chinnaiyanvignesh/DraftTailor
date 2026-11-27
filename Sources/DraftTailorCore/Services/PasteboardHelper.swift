import AppKit
import Foundation

/// Represents an atomic multi-representation snapshot of `NSPasteboard`.
public struct PasteboardSnapshot: Sendable {
    public struct ItemData: Sendable {
        public let representations: [(typeRawValue: String, data: Data)]
    }

    public let items: [ItemData]
    public let capturedChangeCount: Int

    public var isEmpty: Bool {
        items.isEmpty
    }
}

/// Manages safe clipboard snapshots and conditional restoration so newer user clipboard
/// activity is never overwritten.
public enum PasteboardHelper {
    public static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    public static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    /// Captures all items and their binary representations from the specified pasteboard.
    public static func snapshot(from pasteboard: NSPasteboard = .general) -> PasteboardSnapshot {
        let items: [PasteboardSnapshot.ItemData] = (pasteboard.pasteboardItems ?? []).map { item in
            var reps: [(String, Data)] = []
            for type in item.types {
                if let data = item.data(forType: type) {
                    reps.append((type.rawValue, data))
                }
            }
            return PasteboardSnapshot.ItemData(representations: reps)
        }
        return PasteboardSnapshot(items: items, capturedChangeCount: pasteboard.changeCount)
    }

    /// Writes ONLY plain UTF-8 text (plus transient/concealed markers) so target rich-text editors
    /// like Apple Mail inherit the surrounding font and style rather than injecting foreign HTML styling.
    @discardableResult
    public static func writeTransientPlainText(_ text: String, to pasteboard: NSPasteboard = .general) -> Int {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: transientType)
        item.setData(Data(), forType: concealedType)
        pasteboard.writeObjects([item])
        return pasteboard.changeCount
    }

    /// Restores a snapshot ONLY if the pasteboard has not been modified by another app or user action
    /// since `expectedChangeCount`.
    @discardableResult
    public static func restoreIfUnchanged(
        _ snapshot: PasteboardSnapshot,
        expectedChangeCount: Int,
        to pasteboard: NSPasteboard = .general
    ) -> Bool {
        guard shouldRestore(currentChangeCount: pasteboard.changeCount, expectedChangeCount: expectedChangeCount) else {
            return false
        }
        pasteboard.clearContents()
        if snapshot.items.isEmpty {
            return true
        }
        let restoredItems: [NSPasteboardItem] = snapshot.items.compactMap { saved in
            let item = NSPasteboardItem()
            for (rawType, data) in saved.representations {
                item.setData(data, forType: NSPasteboard.PasteboardType(rawType))
            }
            return item.types.isEmpty ? nil : item
        }
        if !restoredItems.isEmpty {
            pasteboard.writeObjects(restoredItems)
        }
        return true
    }

    /// Pure predicate checked in unit tests to guarantee newer user clipboard activity is preserved.
    public static func shouldRestore(currentChangeCount: Int, expectedChangeCount: Int) -> Bool {
        currentChangeCount == expectedChangeCount
    }
}
