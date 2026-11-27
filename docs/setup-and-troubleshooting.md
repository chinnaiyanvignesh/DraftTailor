# DraftTailor Setup, Configuration & Troubleshooting Guide

## 1. Installation

1. Open `dist/DraftTailor-1.0.0.dmg`.
2. Drag **DraftTailor.app** into **Applications**.
3. Launch **DraftTailor** from `/Applications`. Because DraftTailor is a lightweight menu-bar app, its icon (pencil/document outline) appears in the macOS menu bar at the top right.
4. *(If installed from an ad-hoc / unnotarized local build)* If Gatekeeper prompts on first launch, right-click `DraftTailor.app` in `/Applications` → **Open** (or run `xattr -dr com.apple.quarantine /Applications/DraftTailor.app`).

---

## 2. Granting Accessibility Permission

Accessibility permission is required for global keyboard shortcuts (`Option + Shift + R`) and for safely verifying and replacing selected text inside Apple Mail.

1. Click the **DraftTailor** menu-bar icon → **Preferences...** → **Startup** (or click **Grant Accessibility Permission...**).
2. Click **Open Settings** when prompted, or open **System Settings → Privacy & Security → Accessibility**.
3. Enable **DraftTailor**.

---

## 3. Enabling Apple Mail Right-Click Services

DraftTailor registers a native **AI Writing Assistant** submenu under macOS Services:
- `Rewrite Professionally`
- `Fix Grammar`
- `Make More Natural`
- `Make Concise`
- `Make More Polite`
- `Make More Direct`
- `Custom Instruction...`

If these items do not immediately appear when right-clicking selected text in Apple Mail:
1. Open **DraftTailor Preferences → Startup** and click **Refresh Services Menu** (or relaunch Apple Mail once after installing `DraftTailor.app` into `/Applications`).
2. Verify they are enabled under **System Settings → Keyboard → Keyboard Shortcuts → Services → Text**.

---

## 4. Configuring AI Providers & Credentials

Open **DraftTailor Preferences → AI Providers**:
- **OpenRouter (Google Gemma 4 26B A4B):**
  1. Create an API key at [openrouter.ai/settings/keys](https://openrouter.ai/settings/keys).
  2. Select the built-in **OpenRouter** preset (or click **Add → OpenRouter (Gemma 4 26B)**).
  3. Confirm **Adapter Type** = `OpenAI-Compatible`, **API Base URL** = `https://openrouter.ai/api/v1`, and **Model Name** = `google/gemma-4-26b-a4b-it` (or `google/gemma-4-26b-a4b-it:free` if using the free-tier slug).
  4. Paste your OpenRouter API key, click **Save Key**, click **Set as Active Provider**, and click **Test Connection**.
- **Groq (`openai/gpt-oss-20b`):**
  1. Create an API key at [console.groq.com/keys](https://console.groq.com/keys).
  2. Select the built-in **Groq** preset (or click **Add → Groq (GPT-OSS 20B)**).
  3. Confirm **Adapter Type** = `OpenAI-Compatible`, **API Base URL** = `https://api.groq.com/openai/v1`, and **Model Name** = `openai/gpt-oss-20b`.
  4. Paste your Groq API key, click **Save Key**, click **Set as Active Provider**, and click **Test Connection**.
- **OpenAI:** Base URL `https://api.openai.com/v1`, enter your OpenAI API key, click **Save Key**, then **Test Connection**.
- **Anthropic:** Base URL `https://api.anthropic.com/v1`, enter your Anthropic API key (`x-api-key`), click **Save Key**.
- **Ollama (Local):** Ensure Ollama is running (`http://localhost:11434`), set your local model (e.g. `llama3.2`), no API key needed.
- **Custom OpenAI-Compatible (e.g., Datasmith AI):** Select **OpenAI-Compatible**, set the HTTPS Base URL (e.g. `https://your-endpoint/v1`), model name, and optional API key.

All API keys are stored exclusively in the **macOS Keychain** (`com.drafttailor.app`). Remote endpoints strictly require `https://` (`http://` is permitted only for local `localhost` / `127.0.0.1` / `::1` / `.local` addresses).

### Auto-Switch Failover (OpenRouter ↔ Groq)

1. Save API keys in Keychain for both **OpenRouter** and **Groq** under **Preferences → AI Providers**.
2. Set your preferred primary provider (e.g., **OpenRouter**) via **Set as Active Provider**.
3. Ensure **Auto-switch on failure** is enabled below the provider list, and use the `↑` / `↓` buttons to set your fallback order.
4. Ensure **Include in auto-switch fallback** is checked on your secondary provider (e.g., **Groq**). Unconfigured providers without a Keychain key are automatically skipped.
5. If the primary provider hits a rate limit (`429`), upstream error (`502`), timeout, or empty response, DraftTailor automatically switches to the next configured provider and shows which provider generated the rewrite in the Preview window.

---

## 5. Everyday Workflow in Apple Mail

1. Draft an email in Apple Mail and select only the sentence or paragraph you want to improve.
2. **Right-click → Services → AI Writing Assistant → Rewrite Professionally** (or press **`Option + Shift + R`**).
3. Review **Original Text** and **Rewritten Text** in the compact floating preview window.
4. Click **Accept and Replace** (`⌘↩`) to replace only the selected text while keeping your greeting, signature, font formatting, attachments, and quoted thread intact—or use **Copy**, **Retry**, or **Cancel** (`Esc`).

---

## 6. Troubleshooting

| Symptom | Resolution |
|---|---|
| Right-click Services menu does not show **AI Writing Assistant** | Ensure `DraftTailor.app` is in `/Applications`, click **Refresh Services Menu** in Preferences → Startup, check System Settings → Keyboard → Keyboard Shortcuts → Services → Text, and restart Apple Mail. |
| Global shortcut `⌥⇧R` does nothing | Grant Accessibility permission in System Settings → Privacy & Security → Accessibility; check Preferences → Shortcuts for conflicts. |
| "Selection changed" or "Switched app" warning in Preview | Deliberate safety guard: DraftTailor detected focus or selection drift while processing, left Apple Mail untouched, and preserved the rewrite for **Copy**. |
| Remote HTTP URL rejected | Remote endpoints require `https://`. Only local inference (`localhost`, `127.0.0.1`, `::1`, `.local`) may use `http://`. |

---

## 7. Uninstallation

1. Disable **Start DraftTailor at Login** in **Preferences → Startup**.
2. Quit **DraftTailor** from the menu bar.
3. Move `/Applications/DraftTailor.app` to Trash.
4. *(Optional)* Remove stored configuration and Keychain items:
   ```bash
   rm -rf "$HOME/Library/Application Support/DraftTailor"
   security delete-generic-password -s "com.drafttailor.app"
   ```
   (Repeat the `security` command if multiple provider keys were saved, or remove `com.drafttailor.app` entries in Keychain Access.)
