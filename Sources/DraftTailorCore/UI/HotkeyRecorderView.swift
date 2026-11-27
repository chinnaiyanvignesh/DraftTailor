import AppKit
import Carbon
import SwiftUI

/// Interactive shortcut recorder requiring at least one modifier key.
public struct HotkeyRecorderView: View {
    public let title: String
    @Binding public var shortcut: KeyShortcut?
    @State private var isRecording = false
    @State private var monitor: Any?

    public init(title: String = "Shortcut", shortcut: Binding<KeyShortcut?>) {
        self.title = title
        self._shortcut = shortcut
    }

    public var body: some View {
        HStack(spacing: 6) {
            Button {
                toggleRecording()
            } label: {
                Text(buttonLabel)
                    .font(.system(.body, design: .monospaced))
                    .frame(minWidth: 96)
            }
            .buttonStyle(.bordered)
            .tint(isRecording ? .accentColor : .secondary)

            if shortcut != nil {
                Button {
                    stopRecording()
                    shortcut = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear shortcut")
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private var buttonLabel: String {
        if isRecording {
            return "Press keys..."
        }
        return shortcut?.displayString ?? "Record"
    }

    private func toggleRecording() {
        if isRecording {
            stopRecording()
            return
        }
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }
            let modifiers = HotkeyService.modifierBits(from: event.modifierFlags)
            guard modifiers != 0 else {
                NSSound.beep()
                return nil
            }
            let display = HotkeyService.formatDisplayString(
                keyCode: event.keyCode,
                modifiers: modifiers,
                charactersIgnoringModifiers: event.charactersIgnoringModifiers
            )
            shortcut = KeyShortcut(keyCode: UInt32(event.keyCode), modifiers: modifiers, displayString: display)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
