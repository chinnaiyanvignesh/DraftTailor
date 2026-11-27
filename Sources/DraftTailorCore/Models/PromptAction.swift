import Foundation

/// A keyboard shortcut combination stored independently of Carbon/AppKit event types.
public struct KeyShortcut: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32 // NSEvent.ModifierFlags raw intersection or Carbon-mapped mask
    public var displayString: String

    public init(keyCode: UInt32, modifiers: UInt32, displayString: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.displayString = displayString
    }

    /// Default global shortcut: Option + Shift + R (kVK_ANSI_R = 15).
    /// Modifiers use normalized flag bits: 1 = Command, 2 = Option, 4 = Shift, 8 = Control.
    public static let defaultRewriteShortcut = KeyShortcut(
        keyCode: 15,
        modifiers: ModifierBits.option | ModifierBits.shift,
        displayString: "⌥⇧R"
    )

    public enum ModifierBits {
        public static let command: UInt32 = 1 << 0
        public static let option: UInt32  = 1 << 1
        public static let shift: UInt32   = 1 << 2
        public static let control: UInt32 = 1 << 3
    }
}

/// Defines a rewriting action (predefined or user-created).
public struct PromptAction: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var systemPrompt: String
    public var isBuiltIn: Bool
    public var isEnabled: Bool
    public var acceptsCustomInstruction: Bool
    public var serviceMessage: String?
    public var shortcut: KeyShortcut?

    public init(
        id: String,
        title: String,
        systemPrompt: String,
        isBuiltIn: Bool,
        isEnabled: Bool = true,
        acceptsCustomInstruction: Bool = false,
        serviceMessage: String? = nil,
        shortcut: KeyShortcut? = nil
    ) {
        self.id = id
        self.title = title
        self.systemPrompt = systemPrompt
        self.isBuiltIn = isBuiltIn
        self.isEnabled = isEnabled
        self.acceptsCustomInstruction = acceptsCustomInstruction
        self.serviceMessage = serviceMessage
        self.shortcut = shortcut
    }
}

/// Holds the established professional email-writing defaults and initial predefined actions.
public enum DefaultPrompts {
    public static let coreEmailPreservationRules = """
    CRITICAL RULES:
    - Preserve the original intent and exact factual meaning.
    - Always preserve personal names, company and product names, dates and deadlines, monetary amounts, technical identifiers, URLs, email addresses, responsibilities, and commitments.
    - Do not introduce information, explanations, commitments, timelines, or actions that were not in the original text.
    - Do not add greetings (e.g. "Hi ...") or closing remarks (e.g. "Best regards,") unless they are already in the input.
    - Avoid robotic or cliché phrases such as "Thank you for your understanding".
    - Keep the output concise and proportional to the input; never expand a single-sentence update into a long email.
    - Return ONLY the rewritten text itself—no commentary, no labels, no surrounding quotation marks, and no markdown fences.
    """

    public static let defaultRewriteProfessionallyPrompt = """
    Rewrite the selected business email text so it sounds professional, human, clear, concise, and direct.
    - Be polite without sounding stiff or excessively formal.
    - Avoid unnecessarily complicated vocabulary or over-technical explanations for clients.
    - When communicating completed work, clearly state whether it has been completed, deployed, fixed, or is live.
    - When applicable to multi-sentence drafts, keep structure clean (two to five short paragraphs or concise bullets, depending on the original).
    - Example: Input "Added new clubs as requested and configured the respective fee." -> Output "The new clubs have been added as requested, and the respective fees have been configured."

    \(coreEmailPreservationRules)
    """

    public static let defaultActionID = "rewrite_professionally"

    public static let builtInActions: [PromptAction] = [
        PromptAction(
            id: "rewrite_professionally",
            title: "Rewrite Professionally",
            systemPrompt: defaultRewriteProfessionallyPrompt,
            isBuiltIn: true,
            isEnabled: true,
            acceptsCustomInstruction: false,
            serviceMessage: "rewriteProfessionally",
            shortcut: nil
        ),
        PromptAction(
            id: "fix_grammar",
            title: "Fix Grammar",
            systemPrompt: """
            Correct grammar, spelling, punctuation, and subject-verb agreement in the selected text without changing the author's tone, voice, or sentence structure unnecessarily.

            \(coreEmailPreservationRules)
            """,
            isBuiltIn: true,
            isEnabled: true,
            acceptsCustomInstruction: false,
            serviceMessage: "fixGrammar",
            shortcut: nil
        ),
        PromptAction(
            id: "make_natural",
            title: "Make More Natural",
            systemPrompt: """
            Rewrite the selected email text so it reads smoothly and naturally, like a thoughtful human colleague wrote it, removing awkward phrasing while keeping it professional.

            \(coreEmailPreservationRules)
            """,
            isBuiltIn: true,
            isEnabled: true,
            acceptsCustomInstruction: false,
            serviceMessage: "makeMoreNatural",
            shortcut: nil
        ),
        PromptAction(
            id: "make_concise",
            title: "Make Concise",
            systemPrompt: """
            Tighten the selected text by removing redundant words and filler while keeping every key fact, name, number, date, URL, and commitment intact.

            \(coreEmailPreservationRules)
            """,
            isBuiltIn: true,
            isEnabled: true,
            acceptsCustomInstruction: false,
            serviceMessage: "makeConcise",
            shortcut: nil
        ),
        PromptAction(
            id: "make_polite",
            title: "Make More Polite",
            systemPrompt: """
            Soften abrupt phrasing and improve warmth and courtesy while staying clear, sincere, and business-appropriate. Avoid overly formal or cliché phrasing.

            \(coreEmailPreservationRules)
            """,
            isBuiltIn: true,
            isEnabled: true,
            acceptsCustomInstruction: false,
            serviceMessage: "makeMorePolite",
            shortcut: nil
        ),
        PromptAction(
            id: "make_direct",
            title: "Make More Direct",
            systemPrompt: """
            Rewrite the selected text so the core message, status, or action required is clear, confident, and assertive without sounding rude.

            \(coreEmailPreservationRules)
            """,
            isBuiltIn: true,
            isEnabled: true,
            acceptsCustomInstruction: false,
            serviceMessage: "makeMoreDirect",
            shortcut: nil
        ),
        PromptAction(
            id: "custom_instruction",
            title: "Custom Instruction",
            systemPrompt: """
            Apply the user's specific rewriting instruction to the selected email text.

            \(coreEmailPreservationRules)
            """,
            isBuiltIn: true,
            isEnabled: true,
            acceptsCustomInstruction: true,
            serviceMessage: "customInstruction",
            shortcut: nil
        )
    ]

    public static func builtInDefault(for id: String) -> PromptAction? {
        builtInActions.first { $0.id == id }
    }
}
