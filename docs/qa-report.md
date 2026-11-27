# DraftTailor Testing & QA Report

**Date:** 2026-11-27  
**Build Version:** `1.0.0` (Build `1`)  
**Target Platform:** Apple Silicon (`arm64`), macOS 14.0+ (`MacOSX15.5.sdk`, Swift 6.1.2)

---

## 1. Automated Verification Summary

### 1.1 Unit Test Suite (`swift test`, Swift Testing)

Executed after final source edits: **19 tests across 3 suites passed in 0.032s** (with `MockURLProtocol` for HTTP/SSE simulation and `InMemorySecretStore` for credential isolation):

| Suite | Test | Scope Verified | Status |
|---|---|---|---|
| **AI Providers & Endpoint Validation** | `testHTTPSValidation` | Remote `http://` rejected; `https://` required; `http://127.0.0.1` permitted | Passed |
| **AI Providers & Endpoint Validation** | `testOpenAICompatibleRequestAndResponse` | Custom base URL, Bearer key header, `max_tokens`, selected-text-only payload | Passed |
| **AI Providers & Endpoint Validation** | `testOpenRouterPresetConfig` | OpenRouter base URL, Gemma 4 26B model name, OpenAI-compatible adapter | Passed |
| **AI Providers & Endpoint Validation** | `testGroqPresetConfig` | Groq base URL, GPT-OSS 20B model name, OpenAI-compatible adapter | Passed |
| **AI Providers & Endpoint Validation** | `testAnthropicAdapter` | `/v1/messages`, `x-api-key`, `anthropic-version: 2023-06-01`, content-block parsing | Passed |
| **AI Providers & Endpoint Validation** | `testOllamaAdapter` | `/api/tags` discovery and `/api/chat` inference without API key | Passed |
| **AI Providers & Endpoint Validation** | `testErrorMapping` | HTTP `401`, `429`, empty choices, and `NSURLErrorTimedOut` mapping | Passed |
| **AI Providers & Endpoint Validation** | `testOpenRouterMetadataErrorExtraction` | Extracts nested `error.metadata.provider_name` and `error.metadata.raw` | Passed |
| **AI Providers & Endpoint Validation** | `testProviderFailoverSequentialExecution` | Auto-failovers from failing primary to healthy secondary provider | Passed |
| **AI Providers & Endpoint Validation** | `testSanitizer` | Strips accidental markdown fences, `<selected_text>` echo, and outer quotes; rejects blank output | Passed |
| **AI Providers & Endpoint Validation** | `testOpenAIStreamingSSE` | Incremental SSE `delta.content` chunks and final sanitized output | Passed |
| **Prompt Management & Settings Store** | `testBuiltInPrompts` | All 7 predefined actions, default `Rewrite Professionally`, preservation rules & example | Passed |
| **Prompt Management & Settings Store** | `testSettingsStorePersistenceAndKeyIsolation` | Custom prompt CRUD, default action switching, JSON round-trip with zero API keys on disk | Passed |
| **Selection Drift & Clipboard Safety** | `testSafeSelectionMatch` | Permits `DraftTailor` floating preview panel while Mail selection and range match | Passed |
| **Selection Drift & Clipboard Safety** | `testAppSwitchRefusal` | Refuses replacement (`switchedApp`) when user switches to a third-party app | Passed |
| **Selection Drift & Clipboard Safety** | `testSelectionChangedRefusal` | Refuses replacement (`selectionChanged`) when text or UTF-16 `CFRange` drifts | Passed |
| **Selection Drift & Clipboard Safety** | `testClipboardRestoreGuard` | Refuses restoring older clipboard snapshot if `changeCount` advanced due to newer user copy | Passed |
| **Selection Drift & Clipboard Safety** | `testServicesProviderNeverAutoReplaces` | `ServicesProvider` dispatches text to preview and rejects empty input without auto-replacing | Passed |
| **Selection Drift & Clipboard Safety** | `testTransientPlainTextClipboardPreservation` | Verifies plain-text writing with concealed/transient markers preserves Mail font styling | Passed |

### 1.2 Build, Bundle & Packaging Checks

| Check | Command | Result |
|---|---|---|
| Release binary compilation | `swift build -c release --arch arm64` | Passed |
| Property list & `NSServices` syntax | `plutil -lint dist/DraftTailor.app/Contents/Info.plist` | `OK` |
| Bundle code signature & designated requirement | `codesign --verify --deep --strict --verbose=2 dist/DraftTailor.app` | `valid on disk`, `satisfies its Designated Requirement` |
| DMG image creation & checksum verification | `hdiutil verify dist/DraftTailor-1.0.0.dmg` | `checksum of "dist/DraftTailor-1.0.0.dmg" is VALID` |

> **Signing & Notarization Note:** `security find-identity -v -p codesigning` reported 0 Developer ID certificates on this machine, so `dist/DraftTailor.app` was ad-hoc signed with a persistent designated requirement (`designated => identifier "com.drafttailor.app"`). Supplying `SIGN_ID="Developer ID Application: ..."` and `NOTARY_PROFILE="..."` to `scripts/build_dmg.sh` enables Developer ID signing and `notarytool` notarization.

---

## 2. Apple Mail Acceptance Criteria Matrix (Section 11)

Automated unit tests cover the underlying network, prompt, credential, drift-guard, and clipboard logic. Interactive GUI tests inside a live Apple Mail compose window require user Accessibility TCC grant and a live AI endpoint (or local Ollama):

| # | Acceptance Criterion | Architectural Guarantee / Automated Coverage | Interactive Mail Status |
|---|---|---|---|
| 1 | Select one sentence and rewrite it | `SelectionContext` captures selection only; `PreviewView` previews before replace | Ready for live Mail QA |
| 2 | Select multiple paragraphs | Multi-line selection preserved via `\r\n`→`\n` normalization | Ready for live Mail QA |
| 3 | Select only middle paragraph | Direct AX or verified plain-text `⌘V` replaces only active selection | Ready for live Mail QA |
| 4 | Preserve greeting and signature | System prompt forbids adding greetings/closings; replacement touches selection only | Ready for live Mail QA |
| 5 | Short client status update | Default `Rewrite Professionally` prompt embeds concise status update example | Ready for live Mail QA |
| 6–7 | Preserve meaning, dates, amounts, URLs | Enforced by `DefaultPrompts.coreEmailPreservationRules` | Ready for live Mail QA |
| 8 | Cancel without modifying original | `Esc` / Cancel cancels `Task` and closes panel without calling `replaceSelection` | Ready for live Mail QA |
| 9 | API failure handling | Unit-tested `401`/`429`/`timeout`/empty handling; disables **Accept and Replace** | Covered in unit tests + ready for live QA |
| 10 | Switch applications while processing | `DraftTailorController` tracks `didActivateApplicationNotification`; unit-tested `SelectionDriftEvaluator` | Covered in unit tests + ready for live QA |
| 11 | Change selection before accepting | Live AX / `⌘C` probe checks `originalText` equality; unit-tested `SelectionDriftEvaluator` | Covered in unit tests + ready for live QA |
| 12 | Verify clipboard restoration | `PasteboardHelper.restoreIfUnchanged` checks `changeCount`; unit-tested | Covered in unit tests + ready for live QA |
| 13 | No automatic email sending | Zero Mail Send/button/header automation exists in codebase | Verified by code inspection |
| 14 | Quoted history & attachments untouched | `AccessibilityService` never sweeps `AXWebArea` threads or attachments | Verified by code inspection |
| 15 | Switch AI provider without rebuild | `AIProviderFactory` resolves configured provider dynamically at runtime | Covered in unit tests + ready for live QA |
