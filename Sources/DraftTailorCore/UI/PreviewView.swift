import SwiftUI

/// Compact, macOS-native floating preview window displaying Original Text and Rewritten Text
/// with explicit Accept and Replace, Copy, Retry, and Cancel controls.
public struct PreviewView: View {
    @ObservedObject public var model: PreviewSessionModel
    @FocusState private var customFieldFocused: Bool

    public init(model: PreviewSessionModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar

            if model.selectedAction?.acceptsCustomInstruction == true {
                customInstructionBar
            }

            if let warning = model.contextWarning {
                warningBanner(
                    icon: "exclamationmark.triangle.fill",
                    tint: .orange,
                    text: warning,
                    showSettingsButton: false
                )
            } else if model.needsAccessibilityForReplace {
                warningBanner(
                    icon: "hand.raised.fill",
                    tint: .orange,
                    text: "Accessibility permission is needed to replace text directly in \(model.context.sourceAppName ?? "Apple Mail"). Grant permission or use Copy.",
                    showSettingsButton: true
                )
            } else if let failoverNotice = model.failoverNotice {
                warningBanner(
                    icon: "arrow.triangle.2.circlepath.circle.fill",
                    tint: .blue,
                    text: failoverNotice,
                    showSettingsButton: false
                )
            }

            originalTextSection
            rewrittenTextSection
            footerBar
        }
        .padding(14)
        .frame(minWidth: 400, minHeight: 320)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 1)
        )
        .onAppear {
            if model.selectedAction?.acceptsCustomInstruction == true {
                customFieldFocused = true
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(model.availableActions) { action in
                    Button {
                        model.selectedActionID = action.id
                        if !action.acceptsCustomInstruction {
                            model.onRunAction?(action, nil)
                        } else {
                            customFieldFocused = true
                        }
                    } label: {
                        if action.id == model.selectedActionID {
                            Label(action.title, systemImage: "checkmark")
                        } else {
                            Text(action.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Color.accentColor)
                    Text(model.selectedAction?.title ?? "AI Writing Assistant")
                        .fontWeight(.semibold)
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer()

            HStack(spacing: 4) {
                Circle()
                    .fill(Color.green.opacity(0.85))
                    .frame(width: 6, height: 6)
                Text("\(model.providerName) · \(model.modelName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .help("Selected text is sent only to this configured AI provider.")
        }
    }

    private var customInstructionBar: some View {
        HStack(spacing: 8) {
            TextField("e.g., Make firmer about Friday's deadline", text: $model.customInstruction)
                .textFieldStyle(.roundedBorder)
                .focused($customFieldFocused)
                .onSubmit {
                    runCustomInstruction()
                }
            Button("Generate") {
                runCustomInstruction()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(model.customInstruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isLoading)
        }
    }

    private var originalTextSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Original Text")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(model.context.originalText.count) chars")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            ScrollView {
                Text(model.context.originalText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(maxHeight: 82)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private var rewrittenTextSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Rewritten Text")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                if !model.rewrittenText.isEmpty && !model.isLoading {
                    Toggle("Diff", isOn: $model.showInlineDiff)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                        .controlSize(.small)
                }

                if model.isLoading {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            Group {
                if let error = model.errorMessage {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Rewrite Failed", systemImage: "xmark.octagon.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.red)
                        Text(error)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(10)
                } else if model.isLoading && model.rewrittenText.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(model.selectedAction?.acceptsCustomInstruction == true && model.customInstruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                             ? "Enter an instruction above to generate a rewrite."
                             : "Generating rewrite with \(model.providerName)...")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(10)
                } else if model.rewrittenText.isEmpty {
                    Text(model.selectedAction?.acceptsCustomInstruction == true
                         ? "Enter a custom instruction above and press Generate."
                         : "No rewritten text generated yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(10)
                } else {
                    ScrollView {
                        Group {
                            if model.showInlineDiff {
                                Text(WordDiffBuilder.attributedDiff(original: model.context.originalText, updated: model.rewrittenText))
                            } else {
                                Text(model.rewrittenText)
                            }
                        }
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                    }
                }
            }
            .frame(minHeight: 100, maxHeight: 220)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(model.errorMessage != nil ? Color.red.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Button("Cancel") {
                model.onCancel?()
            }
            .keyboardShortcut(.cancelAction)

            Button("Retry") {
                if let action = model.selectedAction {
                    model.onRunAction?(action, action.acceptsCustomInstruction ? model.customInstruction : nil)
                }
            }
            .disabled(model.isLoading || (model.selectedAction?.acceptsCustomInstruction == true && model.customInstruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))

            Spacer()

            Button(model.copiedConfirmation ? "Copied ✓" : "Copy") {
                model.onCopy?()
            }
            .disabled(!model.canCopy)

            Button("Accept and Replace") {
                model.onAcceptAndReplace?()
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canAcceptAndReplace)
            .help("Replace only the selected text (⌘↩)")
        }
        .padding(.top, 2)
    }

    private func warningBanner(icon: String, tint: Color, text: String, showSettingsButton: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
            Spacer(minLength: 4)
            if showSettingsButton {
                Button("Open Settings") {
                    model.onOpenAccessibilitySettings?()
                }
                .controlSize(.mini)
            }
        }
        .padding(8)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func runCustomInstruction() {
        let trimmed = model.customInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let action = model.selectedAction else { return }
        model.onRunAction?(action, trimmed)
    }
}

/// Lightweight inline word-level diff helper for the Preview Diff toggle.
public enum WordDiffBuilder {
    public static func attributedDiff(original: String, updated: String) -> AttributedString {
        let oldTokens = tokenize(original)
        let newTokens = tokenize(updated)
        guard oldTokens.count <= 600 && newTokens.count <= 600 else {
            return AttributedString(updated)
        }

        let diff = newTokens.difference(from: oldTokens)
        var removedIndices = Set<Int>()
        var insertedIndices = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removedIndices.insert(offset)
            case .insert(let offset, _, _): insertedIndices.insert(offset)
            }
        }

        var result = AttributedString()
        var oldIdx = 0
        var newIdx = 0

        while oldIdx < oldTokens.count || newIdx < newTokens.count {
            if oldIdx < oldTokens.count && removedIndices.contains(oldIdx) {
                var part = AttributedString(oldTokens[oldIdx])
                part.foregroundColor = .red
                part.strikethroughStyle = .single
                result.append(part)
                oldIdx += 1
            } else if newIdx < newTokens.count && insertedIndices.contains(newIdx) {
                var part = AttributedString(newTokens[newIdx])
                part.foregroundColor = .green
                part.underlineStyle = .single
                result.append(part)
                newIdx += 1
            } else if newIdx < newTokens.count {
                result.append(AttributedString(newTokens[newIdx]))
                oldIdx += 1
                newIdx += 1
            } else {
                oldIdx += 1
            }
        }
        return result
    }

    private static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var currentIsSpace: Bool?
        for ch in text {
            let isSpace = ch.isWhitespace
            if currentIsSpace == nil || currentIsSpace == isSpace {
                current.append(ch)
                currentIsSpace = isSpace
            } else {
                tokens.append(current)
                current = String(ch)
                currentIsSpace = isSpace
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }
}
