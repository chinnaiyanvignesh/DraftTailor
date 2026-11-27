# Open-Source Repository Evaluation & Architecture Decision Report

**Project:** Native macOS AI Email Rewriting Assistant (Apple Mail Integration)  
**Date:** 2026-11-27  
**Environment:** macOS 26.0.1 (Apple Silicon `arm64`), Swift 6.1.2, Command Line Tools SDK (`MacOSX15.5.sdk`; full `Xcode.app` not installed)

---

## 1. Executive Summary & Decision

After cloning and inspecting the actual source code, build configurations, licenses, Accessibility/pasteboard pipelines, and AI provider layers of all four candidate repositories, **none of the four candidates can satisfy the project requirements through configuration alone (Approach A), nor is forking any single repository (Approach B) reliable without rewriting most of its core subsystems.**

**Recommended Decision: Approach C — Build a new lightweight, zero-dependency native macOS application in Swift + SwiftUI (Swift Package Manager).**

* **Best reference architectures among the candidates:**
  * **Build & packaging mechanics:** `raousama391/usami` (pure SwiftPM, zero third-party dependencies, `scripts/build_dmg.sh` with designated-requirement `codesign` for persistent TCC permissions, `SMAppService` login item).
  * **AX + Clipboard safety & provider breadth:** `varun-apps/Modo` (MIT-licensed `AccessibilityService` with `SecureInput` check, AX timeout, modifier clearing around `CGEvent`, and multi-provider `AIProvider` + `KeychainService` architecture).
* **Critical legal finding:** `Artlands/InplaceAI` has **no `LICENSE` file** or license grant anywhere in the repository; under default copyright, its code cannot be forked, modified, or copied.

---

## 2. Side-by-Side Comparison Matrix

| Criterion | `Artlands/InplaceAI` | `mekedron/ClipSlop` | `varun-apps/Modo` | `raousama391/usami` |
|---|---|---|---|---|
| **Source Availability** | Full Swift source (`Sources/InplaceAI`) | Full Swift source (`Sources/`) | Full Swift source (`Modo/`) | Full Swift source (`Sources/Usami`) |
| **License & Rights** | **None (All rights reserved)** | **MIT** (`© 2026 mekedron`) | **MIT** (`© 2026 varun-apps`) | **MIT** (`© 2026 Usama Javed`) |
| **Maintenance Activity** | Active (last commit `2026-11-12`, `ddfe459`) | Active (last commit `2026-07-28`, `e7f1022`, v2.3.0) | Active (last commit `2026-06-26`, `d834b43`, v1.2) | Recent burst (last commit `2026-10-17`, `302ee60`, v0.2.1) |
| **Project Format & Deps** | SwiftPM, **0 external deps** | SwiftPM + Xcode AppIntents, **7 external deps** | **Xcode project only** (`.xcodeproj`), Sparkle dep | SwiftPM, **0 external deps** |
| **Builds without Xcode.app** | Yes (`swift build`) | Partial (`appintentsmetadataprocessor` needs Xcode) | **No** (`.xcodeproj` + Sparkle) | Yes (`swift build`) |
| **Apple Silicon (`arm64`)** | Yes (`--arch arm64` default) | Yes (Universal `arm64` + `x86_64`) | Yes (Universal `arm64` + `x86_64`) | Yes (Universal `arm64` + `x86_64`) |
| **Minimum macOS Version** | macOS 13 (`Package.swift`) | **macOS 15.0** (`Package.swift`, despite v14 docs) | **macOS 15.6** (`project.pbxproj`, despite v13 docs) | macOS 14.0 (`Package.swift`) |
| **Native `NSServices`** | Yes, 2 services (`Fix Grammar` auto-replaces without preview; `Explain`) | **None** | Partial: 1 service (`Improve with Modo`), **broken Replace** (`sourceApp = nil`) | **None** |
| **Apple Mail Support** | AX-first + clipboard fallback (not in `clipboardSelectionBundleIdentifiers`) | WebKit `AXWebArea` tree sweep (reads entire thread!) + `⌘C`/`⌘V` | AX-first + `⌘C`/`⌘V` fallback; notes Mail AX limits | AX + `⌘V` fallback (no Mail-specific handling) |
| **Accessibility API Usage** | `AXUIElement`, `UTF-16` range check, `⌘C`/`⌘V` verified paste | Off-main-actor `AXSnapshotService` + `AXObserver` + `PasteboardTransaction` | `AXUIElement` + `CapabilityCache` + `SecureInput` + `CGEvent` | `AXObserver` + `AXUIElement` + `⌘V` fallback |
| **Global Keyboard Shortcuts** | Hardcoded Carbon (`⌥⇧R`, `⌥⇧X`), **not customizable** | `KeyboardShortcuts` library, customizable app + per-prompt | Carbon `RegisterEventHotKey`, customizable (`⌥Space` + per-mode) | **None** (mouse-only ✨ badge) |
| **AI Provider Support** | OpenAI, Custom OpenAI-compat, Local (`localhost`); **no Anthropic** | OpenAI, ChatGPT OAuth, Anthropic, Ollama, OpenAI-compat, CLI | Groq, OpenAI, Anthropic, Gemini, Ollama, Custom OpenAI-compat | **Hardcoded** to `claude` CLI + `chatgpt.com` Codex OAuth only |
| **Model / Request Params** | Base URL, model; **temp hardcoded `1.0`**, no `max_tokens`/timeout UI | Base URL, model, temp, `maxTokens`, per-role timeout | Base URL, model, temp slider, Short/Med/Long tokens, 45s watchdog | Model preset only; **no base URL, temp, tokens, or timeout** |
| **Custom Prompt Management** | 10 built-in modes, **only 1 custom slot** | Folders, full CRUD, YAML/Markdown library, iCloud sync | 7 built-in + custom CRUD + Personal Instructions | Hardcoded tabs + 1-off Custom text field; **no saved presets** |
| **Preview & Acceptance** | Hotkey: **Preview** (`Working...`, editable output, Replace/Copy/Retry/Cancel). Services: **Auto-replaces** | Popup: Preview. **Inline Run: Auto-replaces**. **Magic: Auto-replaces unless verifier warns** | Always previews (`ResultView` + word diff); **Copy/Replace/Retry/Back** | Always previews (`SuggestionCard`); **Accept/Copy/Retry/Close** |
| **Selection / App Change Guard** | Re-checks focus & `⌘C` selection on Replace; keeps panel open on mismatch | Magic checks focus & selection; Popup & Inline do blind `⌘V` | Checks AX `CFEqual` focus on AX write; **skips check on clipboard capture**; yanks focus on app switch | Tracks window via `AXObserver`; no `⌘C` re-verify before paste |
| **Credential Security** | Keychain (`SecItem*`, shared item) | Keychain (`SecItem*`) | Keychain (`SecItem*`; Gemini key in URL query) | **Plaintext JSON files** (`0o600` in App Support) |
| **Packaging & Login Item** | `build_dmg.sh` + `AppBundleInstaller`; legacy `LaunchAgents` plist | `make-app-bundle.sh` + CI DMG + Sparkle; `LaunchAtLogin-Modern` | Xcode-only, no DMG script; Sparkle + `SMAppService` | `build_dmg.sh` (ad-hoc `-r` designated req) + `SMAppService` |

---

## 3. Detailed Repository Findings

### 3.1 `Artlands/InplaceAI`
* **Structure & Dependencies:** Pure SwiftPM (`// swift-tools-version: 6.2` in `Package.swift`), zero third-party dependencies, targets `.macOS(.v13)`, `arm64` default in `scripts/build_dmg.sh`.
* **Implementation Highlights:**
  * `Services/SelectionMonitor.swift` and `Services/ReplacementSafety.swift` provide a strong verified-paste safety check (`replaceSelectionUsingVerifiedPaste` re-captures via `⌘C` and verifies `originalText` and `CFEqual` focus before pasting).
  * `Services/TextServiceProvider.swift` registers macOS `NSServices` (`Fix Grammar with InplaceAI`, `Explain with InplaceAI`).
  * `Services/KeychainStore.swift` stores the API key in Keychain and migrates legacy plaintext keys from `settings.json`.
* **Dealbreakers / Gaps:**
  1. **No Open-Source License:** No `LICENSE` file or license declaration exists anywhere in the repo. Code cannot be legally copied, forked, or adapted without explicit permission from the author.
  2. **Auto-replaces via Services:** `fixGrammar(_:userData:error:)` blocks synchronously (`DispatchSemaphore`, 60s) and writes `NSReturnTypes` directly back into the app without preview, hardcoded to `.proofread`.
  3. **Inflexible AI & Shortcut Layer:** No Anthropic adapter, `temperature` is hardcoded to `1.0` (`OpenAIService.swift:148`), no `max_tokens` or configurable timeout, no streaming, Carbon hotkeys (`⌥⇧R`/`⌥⇧X`) are hardcoded, and only a single custom instruction slot exists.

### 3.2 `mekedron/ClipSlop`
* **Structure & Dependencies:** MIT-licensed SwiftPM project (`Package.swift`, `swift-tools-version: 6.0`, `.macOS(.v15)`) with **7 external packages** (`KeyboardShortcuts`, `LaunchAtLogin-Modern`, `Sparkle`, `swift-markdown`, `textual`, `swift-rich-html-editor`, `swift-markdown-engine`). Generating App Intents metadata requires full `Xcode.app` (`Scripts/generate-appintents-metadata.sh`).
* **Implementation Highlights:**
  * `Sources/Services/Magic/AXSnapshotService.swift` explicitly handles Apple Mail's WebKit `AXWebArea` focus behavior (`webAreaIndex == 0`) and pairs with `PasteboardTransaction` (256 MB cap, transient/concealed pasteboard markers) and `MagicInserter` (focus/caret drift verification).
  * Supports OpenAI, Anthropic, Ollama, OpenAI-compatible, ChatGPT OAuth, and CLI tools with Keychain credential storage.
* **Dealbreakers / Gaps:**
  1. **Violates FR-01 / Privacy Scope:** `AXSnapshotService.collectWebAreaSurroundings` / `collectWebAreaTree` sweeps the entire `AXWebArea` including quoted email thread history, violating the requirement to read/transmit *only* explicitly selected text.
  2. **Violates Mandatory Preview Default:** Inline shortcuts (`PromptShortcutService.runInline`) auto-replace blindly without preview or focus checks, and Magic Button (`⌘⌃M`) auto-inserts on clean pass instead of previewing first.
  3. **No Native `NSServices` Menu:** `SupportingFiles/Info.plist` has no `NSServices` entries; Mail right-click integration is absent.
  4. **Overweight & Build Constraint:** 7 third-party packages, OCR/screen-capture/Spotlight/iCloud sync bloat, and macOS 15.0 deployment floor + Xcode requirement for App Intents.

### 3.3 `varun-apps/Modo`
* **Structure & Dependencies:** MIT-licensed Xcode project (`Modo.xcodeproj`, Sparkle 2.9.2 external dependency). No `Package.swift` exists, and `Modo.xcodeproj/project.pbxproj` sets target `MACOSX_DEPLOYMENT_TARGET = 15.6` using macOS 14+ SwiftUI modifiers.
* **Implementation Highlights:**
  * Clean service separation (`AccessibilityService`, `AIProviderService`, `KeychainService`, `StreamWatchdog`, `CircuitBreaker`, `GenerationSettings`).
  * `AccessibilityService` checks `IsSecureEventInputEnabled()`, clears modifier flags around synthetic `CGEvent` `⌘C`/`⌘V`, caches per-app capability, and sets `AXUIElementSetMessagingTimeout(..., 0.25)` during background peeks.
  * Streaming preview (`ResultView`) with optional `WordDiff`, Retry, Copy, and explicit Replace.
* **Dealbreakers / Gaps:**
  1. **Broken Services → Replace Flow:** `AppDelegate.improveWithModo(_:userData:error:)` passes pasteboard text directly to `FloatingWindowController.show(withText:)` without capturing `sourceApp` or `focusedElement`. When the user clicks **Replace**, `AccessibilityService.replaceSelectedText` fails (`guard let sourceApp else { return .failed }`) and falls back to clipboard-only. Furthermore, only a single `"Improve with Modo"` Service item exists.
  2. **Selection Drift & Focus Yank Gaps:** On clipboard-captured selections (which Apple Mail frequently triggers), `AccessibilityService.replaceSelectedText` skips `focusHasChanged` completely and sends `⌘V` to `sourceApp`. Meanwhile, `FloatingWindowController` closes on `didActivateApplicationNotification` and calls `reactivateSourceApp()`, yanking focus back to Mail if the user switches apps.
  3. **Privacy Default Violation:** `HistoryStore` saves up to 20 `(originalText, resultText)` rewrites in plaintext `UserDefaults` by default unless toggled off.
  4. **Build System Incompatibility:** Cannot be built via `swift build` on environments with only Command Line Tools (`xcodebuild` fails without `Xcode.app`). Also lacks a DMG packaging script (`Distribution/` is gitignored) and lacks explicit `max_tokens` numeric / per-provider timeout configuration.

### 3.4 `raousama391/usami`
* **Structure & Dependencies:** MIT-licensed pure SwiftPM project (`Package.swift`, `swift-tools-version: 5.9`, `.macOS(.v14)`), **zero external dependencies**. Includes `scripts/build_dmg.sh` building a universal `.app` and `.dmg` with `codesign -r="designated => identifier ..."` to preserve Accessibility TCC grants across builds.
* **Implementation Highlights:**
  * Clean `.nonactivatingPanel` floating card (`PopupController` / `PopupPanel`) that keeps Mail focused while showing a compact preview with explicit **Accept**, **Copy**, **Retry**, and **Close (`✕`)** actions.
* **Dealbreakers / Gaps:**
  1. **No `NSServices` and No Global Shortcuts:** Triggering requires clicking a floating `✨` badge (which disappears on scroll/mousedown).
  2. **Unsuitable AI Provider Architecture:** Hardcoded enum (`ProviderKind.claude` shelling out to `claude` CLI subprocess and deleting `ANTHROPIC_API_KEY`; `ProviderKind.codex` hitting ChatGPT's undocumented `chatgpt.com/backend-api/codex/responses` with hardcoded `gpt-6-*` models). No OpenAI API, no OpenAI-compatible custom URLs, no Anthropic API, no Ollama.
  3. **Plaintext Credential Storage:** `TokenStore.swift` intentionally writes OAuth tokens as plaintext JSON files in `~/Library/Application Support/Usami/*.token` instead of macOS Keychain.
  4. **No Prompt Management & Destructive Cleaner:** Cannot create/edit/save reusable prompts, cannot change the default action, and `OutputCleaner.removeDashes` strips all em/en dashes.
  5. **Unsafe Mail Verification:** `AccessibilityText.replaceSelection` verifies AX writes using `kAXValueAttribute.contains(text)`, which can misdetect existing text in WebKit Mail drafts and trigger a duplicate `⌘V`.

---

## 4. Approach Decision: Why Build New (Approach C)?

| Option | Verdict | Rationale |
|---|---|---|
| **A. Adopt as-is** | **Rejected** | No project meets the core requirements: `InplaceAI` lacks an OS license and auto-replaces on Services; `ClipSlop` sweeps entire Mail threads and auto-replaces; `Modo` breaks Replace from macOS Services and requires Xcode; `usami` lacks Services, hotkeys, Keychain storage, and configurable API providers. |
| **B. Fork & customize** | **Rejected** | Forking `usami` requires replacing >85% of the app (providers, auth, Keychain, prompts, hotkeys, Services, AX verification). Forking `Modo` requires converting Xcode+Sparkle to SwiftPM, fixing Services capture/replace, rewriting selection-drift guards, removing plaintext history, and restructuring the Service/preview UX. Forking `ClipSlop` carries 7 dependencies and AppIntents/Xcode baggage while stripping out most of its Magic engine. |
| **C. Build new lightweight SwiftPM app** | **Selected** | A clean-room, zero-dependency Swift + SwiftUI + AppKit (`Package.swift`) macOS application builds natively with Swift 6.1.2 / `swift build` + `codesign` + `hdiutil`, cleanly satisfies every privacy/security/UX constraint from day one, and avoids inherited technical debt and licensing ambiguity. |

---

## 5. Key Technical Risks & Architecture Mitigations for Apple Mail

1. **Apple Mail WebKit (`WKWebView` / `AXWebArea`) Accessibility Limitations:**
   * *Risk:* Mail compose windows often expose partial or read-only AX text attributes, causing direct `AXUIElementSetAttributeValue(kAXSelectedTextAttribute)` writes to fail or misreport ranges.
   * *Mitigation:* Support dual capture (`NSServices` pasteboard delivery + AX `kAXSelectedTextAttribute` / `kAXSelectedTextRangeAttribute` / verified `⌘C` fallback) and **Verified Replacement**: try direct AX write only when element + range + `AXSelectedText` match `originalText`; otherwise re-verify `sourceApp` + focused element + `⌘C` selection equality against `originalText` before sending `⌘V` (writing **plain text only** to pasteboard so Mail inherits surrounding font/style instead of pasting foreign HTML formatting like Times 16pt). If focus, app, or selection changed, **refuse replacement** and keep the floating preview open with Copy fallback.
2. **macOS `NSServices` Context Preservation:**
   * *Risk:* As seen in `Modo`, invoking an app via `NSServices` often loses `sourceApp` / `focusedElement`, breaking **Accept and Replace**.
   * *Mitigation:* Omit `NSReturnTypes` on `NSServices` entries (so macOS never expects synchronous auto-replacement) and register hierarchical submenu items (`AI Writing Assistant/Rewrite Professionally`, etc.). Track `lastExternalApplication` via `NSWorkspace.didActivateApplicationNotification`, capture the live `AXUIElement` & selection snapshot inside the Services handler when Mail is still active (or from `lastExternalApplication` PID), and store the exact `originalText` delivered by the Service pasteboard.
3. **Ad-hoc Signing & Persistent Accessibility Permissions:**
   * *Risk:* Rebuilding an unsigned or standard ad-hoc signed `.app` invalidates macOS TCC Accessibility grants.
   * *Mitigation:* Follow the proven SwiftPM bundling technique (`codesign --force --deep --sign - -r="designated => identifier \"...\""`) in `scripts/build_dmg.sh` so TCC permissions bind to the bundle identifier across rebuilds (and support Developer ID + `notarytool` when available).
4. **License & Attribution Hygiene:**
   * Copy **zero** code from `Artlands/InplaceAI` (unlicensed).
   * Implement our codebase cleanly from scratch using standard Apple SDK APIs (`ApplicationServices`, `Carbon` / `AppKit`, `Security`, `ServiceManagement`, `SwiftUI`).
