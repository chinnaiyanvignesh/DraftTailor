# DraftTailor

> **Native macOS AI Email Rewriting Assistant for Apple Mail**  
> *Preview-first, privacy-focused, multi-provider email rewriting without leaving your compose window.*

[![macOS](https://img.shields.io/badge/macOS-14.0%2B%20%28Sonoma%20%7C%20Sequoia%29-blue?logo=apple)](https://apple.com)
[![Swift](https://img.shields.io/badge/Swift-6.0-orange?logo=swift)](https://swift.org)
[![Architecture](https://img.shields.io/badge/Architecture-Apple%20Silicon%20%28arm64%29-purple)](#)
[![License](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![Dependencies](https://img.shields.io/badge/Dependencies-0%20External-brightgreen)](#)

---

## The Problem

Drafting important emails often leads to a tedious, repetitive workflow:
1. Write a draft inside Apple Mail.
2. Select and copy sentences or paragraphs that need polish.
3. Switch to a browser or separate AI app (e.g. ChatGPT, Claude).
4. Paste the text, prompt the model, and wait.
5. Copy the AI's rewritten response.
6. Switch back to Apple Mail.
7. Paste it over the selection—frequently breaking email font sizes, line heights, or colors.

**DraftTailor eliminates this entire loop.**

Select any text in Apple Mail → Right-click (**AI Writing Assistant**) or press `⌥⇧R` → Review the live floating preview → Click **Accept and Replace** (`⌘↩`).

---

## Core Principles & Features

- **Mandatory Preview Before Replacement:** DraftTailor **never** automatically replaces your text. A floating, non-activating preview panel shows the **Original Text**, **Rewritten Text**, and **Diff View** so you retain 100% control before applying changes.
- **Selection-Only Scope:** Reads and transmits **only** the explicitly highlighted text. DraftTailor never scans full inboxes, quoted email threads, message headers, attachments, or recipient lists.
- **Surrounding Formatting Preservation:** When replacing text in Apple Mail, DraftTailor uses transient plain-text injection with style preservation so surrounding fonts, sizes (e.g. `Helvetica 12`), and colors remain intact.
- **Multi-Provider Architecture with Auto-Failover:**
  - **OpenRouter** (e.g. `google/gemma-4-26b-a4b-it` or `google/gemma-4-26b-a4b-it:free`)
  - **Groq** (ultra-fast inference, e.g. `openai/gpt-oss-20b`, `llama-3.3-70b-versatile`)
  - **OpenAI** (`gpt-4o`, `gpt-4o-mini`)
  - **Anthropic** (`claude-3-5-sonnet`, `claude-3-5-haiku`)
  - **Ollama** (100% local, offline inference via `http://localhost:11434`)
  - **Custom OpenAI-Compatible** gateways (e.g. Datasmith AI, LiteLLM, vLLM)
- **Automatic Fallback Switching:** If your primary provider hits a rate limit (`429`), upstream downtime (`502`), or timeout, DraftTailor seamlessly tries your next configured provider in priority order and displays a fallback banner in the preview panel.
- **macOS Keychain Security:** API keys are never written to disk files or configuration JSON. All secrets are stored securely in the macOS Keychain (`com.drafttailor.app`).
- **Safety Drift Guards:** If you switch applications or change text selection while AI is generating, DraftTailor detects the shift and refuses replacement, safely offering **Copy** to clipboard instead.
- **Zero Third-Party Dependencies:** Built natively using Swift, SwiftUI, AppKit, and Carbon hotkeys. No bloated node frameworks, Electron wrappers, or external package vulnerabilities.

---

## Quickstart & Installation

### Option 1: Install from Pre-Built DMG

1. Open `dist/DraftTailor-1.0.0.dmg`.
2. Drag **DraftTailor.app** into `/Applications`.
3. Launch **DraftTailor** from `/Applications`. The app runs as a lightweight menu-bar utility with a pencil icon (`✎`) in your macOS menu bar.
4. *(If opening an ad-hoc local build)* If macOS Gatekeeper displays an untrusted prompt on first launch, right-click `DraftTailor.app` in `/Applications` → click **Open** (or run `xattr -dr com.apple.quarantine /Applications/DraftTailor.app`).

### Option 2: Build from Source

Requirements: macOS 14.0+, Swift 6.0+ (Xcode Command Line Tools).

```bash
# Clone the repository
git clone https://github.com/YOUR_USERNAME/DraftTailor.git
cd DraftTailor

# Run unit test suite (19 tests)
swift test

# Build and package the release application and DMG
./scripts/build_dmg.sh
```

The resulting `DraftTailor.app` and `DraftTailor-1.0.0.dmg` will be placed in the `dist/` directory.

---

## Permissions & Setup

### 1. Grant Accessibility Permission
Accessibility permission allows DraftTailor to read selected text on shortcut invocation and replace it upon your confirmation.

1. Click the DraftTailor menu-bar icon → **Preferences...** → **Startup** tab (or click **Grant Accessibility Permission...**).
2. Click **Open Settings**, or open macOS **System Settings → Privacy & Security → Accessibility**.
3. Toggle the switch to **On** for **DraftTailor**.

### 2. Enable macOS Services Right-Click Menu
DraftTailor provides a native **AI Writing Assistant** submenu in Apple Mail's right-click context menu:
- *Rewrite Professionally*
- *Fix Grammar*
- *Make More Natural*
- *Make Concise*
- *Make More Polite*
- *Make More Direct*
- *Custom Instruction...*

If the submenu doesn't appear immediately upon right-clicking text:
1. Open **Preferences → Startup** and click **Refresh Services Menu**.
2. Or open macOS **System Settings → Keyboard → Keyboard Shortcuts → Services → Text** and ensure **AI Writing Assistant** items are checked.
3. Relaunch Apple Mail once to force macOS Services cache reload.

---

## Configuring Providers & Credentials

Open **DraftTailor Preferences (`⌘,`) → AI Providers**:

### OpenRouter
1. Obtain an API key from [OpenRouter Settings](https://openrouter.ai/settings/keys).
2. In DraftTailor, select **OpenRouter** in the provider list (or click `+ Add → OpenRouter`).
3. Set the model name (e.g. `google/gemma-4-26b-a4b-it`).
4. Paste your API key, click **Save Key**, and click **Set as Active Provider**.
5. Click **Test Connection** to verify credentials.

### Groq
1. Obtain an API key from [Groq Console](https://console.groq.com/keys).
2. Select **Groq** in the provider list.
3. Set the model name (e.g. `openai/gpt-oss-20b` or `llama-3.3-70b-versatile`).
4. Paste your API key, click **Save Key**.
5. Click **Test Connection**.

### Setting Up Auto-Switch Failover
1. Save keys for both OpenRouter and Groq.
2. Check **Auto-switch on failure** at the bottom of the provider list.
3. Use the `↑` and `↓` buttons to arrange your priority order (e.g., OpenRouter as Primary, Groq as secondary).
4. If your primary provider encounters rate limits (`429`) or server errors, DraftTailor automatically routes the prompt to Groq in real time.

---

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `⌥⇧R` (`Option + Shift + R`) | Rewrite selected text with default action (*Rewrite Professionally*) |
| `⌘↩` (`Command + Return`) | Accept and Replace rewritten text in Apple Mail (in Preview window) |
| `⌘C` (`Command + C`) | Copy rewritten text to clipboard |
| `⌘R` (`Command + R`) | Retry generation |
| `Esc` (`Escape`) | Cancel and dismiss preview without touching original text |

Custom shortcut combinations for every action can be tailored under **Preferences → Shortcuts**.

---

## Privacy & Security Architecture

- **Zero Cloud Intermediaries:** Requests travel directly from your Mac to your configured AI provider endpoint over strict TLS/HTTPS. There are no proprietary backend servers or tracking proxies.
- **Keychain Storage:** All credentials use `SecItemAdd` / `SecItemCopyMatching` with `kSecAttrAccessibleAfterFirstUnlock`.
- **Local Host Exemption:** `http://` is strictly prohibited unless targeting local development endpoints (`localhost`, `127.0.0.1`, `::1`, or `.local`).
- **Selection Drift Evaluation:** Before writing any text back into Apple Mail, DraftTailor inspects the frontmost application bundle, window focus, and current selection range. If focus has drifted, replacement is aborted to prevent accidental overwrites.
- **No Email Sending:** The application contains zero code or capabilities to send emails, click "Send", or read mailbox directories.

---

## Project Structure

```
DraftTailor/
├── Package.swift                             # Swift Package Manager manifest
├── LICENSE                                   # MIT License
├── README.md                                 # Project documentation
├── .gitignore                                # Git ignore configuration
├── scripts/
│   ├── build_dmg.sh                          # Compiles, signs, and packages .dmg
│   └── generate_icon.swift                   # Dynamic native AppIcon generator
├── Sources/
│   ├── DraftTailor/
│   │   └── main.swift                        # Application entry point & AppKit runloop
│   └── DraftTailorCore/
│       ├── App/
│       │   └── DraftTailorController.swift   # Main app coordinator & menu lifecycle
│       ├── Models/
│       │   ├── AIProviderConfig.swift        # Provider configurations & URL validation
│       │   ├── PromptAction.swift            # Predefined & custom prompt models
│       │   └── RewriteRequest.swift          # Session context & drift evaluation models
│       ├── Providers/
│       │   ├── AIProvider.swift              # Provider protocol & error mapping
│       │   ├── OpenAICompatibleProvider.swift# OpenRouter, Groq & generic OpenAI endpoints
│       │   ├── OpenAIProvider.swift          # Official OpenAI endpoint implementation
│       │   ├── AnthropicProvider.swift       # Anthropic Claude endpoint implementation
│       │   ├── OllamaProvider.swift          # Local Ollama endpoint implementation
│       │   ├── ProviderFailoverCoordinator.swift # Sequential automatic failover engine
│       │   └── AIResponseSanitizer.swift     # Output sanitization & markdown fence stripper
│       ├── Security/
│       │   ├── KeychainService.swift         # macOS Keychain API wrapper
│       │   └── PrivacyLogger.swift           # Metadata-only diagnostic logger
│       ├── Services/
│       │   ├── AccessibilityService.swift    # Selection capture & drift verification
│       │   ├── HotkeyService.swift           # Global Carbon event hotkeys
│       │   ├── LaunchAtLoginService.swift    # SMAppService startup manager
│       │   ├── PasteboardHelper.swift        # Transient plain-text clipboard manager
│       │   ├── ServicesProvider.swift        # Native macOS NSServices responder
│       │   └── SettingsStore.swift           # JSON preferences & prompt persistence
│       └── UI/
│           ├── MenuBarController.swift       # Status bar item & menu management
│           ├── PreferencesView.swift         # 7-tab SwiftUI settings interface
│           ├── PreviewPanelController.swift  # Floating non-activating window controller
│           ├── PreviewView.swift             # Diff/preview UI with Accept/Copy/Retry
│           └── HotkeyRecorderView.swift      # Interactive key combination recorder
├── Tests/
│   └── DraftTailorTests/
│       ├── ProviderTests.swift               # Provider SSE & error mapping test suite
│       ├── PromptStoreTests.swift            # Prompt CRUD & settings isolation tests
│       └── SecurityAndSafetyTests.swift      # Drift evaluation & clipboard guard tests
└── docs/
    ├── setup-and-troubleshooting.md          # In-depth setup & recovery instructions
    ├── qa-report.md                          # Test suite matrix & verification results
    └── open-source-evaluation.md             # Initial investigation & architecture rationale
```

---

## Contributing & License

Contributions, bug reports, and suggestions are welcome! DraftTailor is open-source software licensed under the [MIT License](LICENSE).
