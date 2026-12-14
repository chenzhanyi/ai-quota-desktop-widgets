<div align="center">

# AIQuota · AI 額度

**Native macOS Desktop Widgets — Monitor AI Quotas, API Balances, eSIM Traffic & Local Token Usage at a Glance**

![macOS 14+](https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-111827?style=flat-square&logo=apple&logoColor=white)
![SwiftUI + AppKit](https://img.shields.io/badge/SwiftUI%20%2B%20AppKit-No%20Xcode%20Required-F05138?style=flat-square&logo=swift&logoColor=white)
![Version](https://img.shields.io/badge/version-v1.6.8-4D6BFE?style=flat-square)
![Languages](https://img.shields.io/badge/i18n-%E7%B9%81%E9%AB%94%20%7C%20%E7%AE%80%E4%BD%93%20%7C%20English-10A37F?style=flat-square)
![License: MIT](https://img.shields.io/badge/license-MIT-10A37F?style=flat-square)

[繁體中文](README.md) · [简体中文](README.zh-CN.md) · **English**

<a href="https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.6.8/AIQuota-v1.6.8-macOS-arm64.dmg"><img src="https://img.shields.io/badge/Download-v1.6.8%20%C2%B7%20DMG-4D6BFE?style=for-the-badge&logo=apple&logoColor=white" alt="Download" /></a>

[All releases](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases) · [Supported Providers](#supported-widgets) · [Screenshots](#screenshots) · [Installation](#installation) · [Privacy & Data Sources](#data-sources--privacy) · [Changelog](CHANGELOG.md)

<br/>

<img src="docs/images/en/overview-desktop.png" alt="AIQuota Desktop Overview" width="92%" />

</div>

---

## ✦ Task Capsule: your AIs report back from the notch

<p align="center">
  <img src="docs/images/capsule/capsule-demo.gif" alt="Task Capsule motion: done reminders, answering in the capsule, deny once" width="720" />
</p>

<p align="center"><sub>Rendered frame by frame offscreen from the app's own SwiftUI views with synthetic demo data. No real conversation or desktop was recorded.</sub></p>

Running Claude, Codex, DeepSeek, Antigravity and Grok at once? Stop tab-hopping to check on them. The Task Capsule lives under the notch and drops down whenever one of them needs you:

- **⚡ Done, instantly**: a black capsule slides out of the notch with a chime, then gets pulled back in after about 3.5 s. It never steals focus. With **Watch all conversations** enabled, Codex sends one alert per turn when the main conversation receives its final reply. Subagents and background reviews finish silently.
- **📝 Answer right in the capsule**: when an AI asks you something (single choice, multiple choice, free text), the capsule expands into a form and sends your answer back to the original chat. Recommended options are marked, never preselected.
- **🛡 Deny-only approvals**: for command approvals the capsule offers only "Deny this once" or a jump back to the app. **It never auto-approves.** Locked screen, timeout, replay or already-handled on the desktop all stop a submission.
- **🎬 Hand-tuned motion**: appear, expand, submit-and-fold and the cancel "genie" are all tuned frame by frame at 60 fps, and fall back to a fade with Reduce Motion.
- **🔊 Four sounds**: done, needs review, waiting for answers, submitted. Toggle, preview and set the volume of each without touching system volume.
- **🔒 Local only**: a same-user local Unix socket. No vendor Remote Control, no cloud, no credentials, no uploads.

Everything is configured in Preferences → Task Capsule.

---

## Highlights

- **True Native macOS Experience**: Built in pure SwiftUI + AppKit. Widgets sit directly on the desktop icon layer with a menu-bar-only footprint (no Dock icon), supporting multi-display placement, cross-screen drag & drop, and `16pt` magnetic edge/neighbor snapping with trackpad haptic feedback.
- **Liquid Glass & Segmented HUD Design**: Defaults to native `.behindWindow` dark frosted glass (stays color-neutral even on bright wallpapers, with a single crisp hairline border) plus an instant Solid Dark surface toggle. Every quota bar uses unified segmented LED cells (or Solid Bar mode) that automatically turn warning red at **≥ 85%**.
- **Privacy-First & Strictly Read-Only**: Most metrics are parsed read-only from local logs and caches; DeepSeek API keys are encrypted in macOS Keychain; when Claude Desktop closes, all Claude local & API reads pause immediately and values freeze cleanly.
- **Live Multilingual Switching (繁體中文 / 简体中文 / English)**: Built-in localization engine with instant live switching (no restart needed) in **Settings → General → Language**, covering every widget, popover, summary chart, menu bar item, date/countdown formatter, and service status.
- **Zero-Xcode Build & Built-in GitHub Updater**: Install directly from DMG or compile in seconds using system `swiftc`, with built-in commit comparison and background hot updates.

---

## Supported Widgets

| Widget | What It Monitors | Data Source |
|---|---|---|
| **Antigravity** | **Gemini / Claude & GPT** 4-way Weekly & 5h remaining quotas, reset countdowns, plus local 7-day / today tokens, active sessions & model share | Local logs + official `agy usage --json` |
| **Claude** | **5h Limit**, **Weekly Limit**, per-model weekly limits (Opus / Sonnet / Fable), reset countdown, depletion pace & 7-day tokens.<br>**Safety rule**: pauses all reads & dims/freezes immediately when Claude Desktop quits | Local cache + optional read-only OAuth sync |
| **Claude Ready** | **Local Network Safety Guard (Zero Third-Party Websites)**: 0–100 safety score, egress region compliance, Residential vs Datacenter ASN classification, Cloudflare shield probe, Web/API split-tunnel check, local IPv6/DNS leak check, egress drift sentinel & `NWPathMonitor` auto-check on network change | Direct `claude.ai` probes + standard DNS (Team Cymru / DNSBL) / RIR RDAP + local OS diagnostics |
| **Codex** | **Plan-adaptive layout**: Plus shows **5h + Weekly** dual quota rows (matching Claude); Pro single-window mode adds a 7-day sparkline and three-part footer automatically | Local `~/.codex/sessions` + optional official sync |
| **DeepSeek** | Separate balances and spending histories for `CNY ¥` and `USD $`, with automatic migration of existing ledgers, **Top-up / Granted dual-color segmented gauge**, customizable low-balance alert, and a local **30-day daily spend chart** (tap any bar on Large for daily breakdown); also indexes **DeepSeek Harness** local sessions & tokens | Keychain key → `/user/balance` + local ledger & Harness logs |
| **Grok Bot** | Shared Cursor **Premium Weekly Limit**, reset countdown, depletion estimate, **7-day daily activity chart**, and **Top Active Bots**; **adaptive Bonus Trial Credits** (auto-shown while active, auto-hidden once expired, depleted, or absent) | **100% Local Offline** read-only `sand-client-persistence` |
| **Traffic (eSIM)** | Paste any custom usage URL (native BillionConnect / Trip support such as `flow-consumer-center.billionconnect.com/usageq/trip/...`, plus generic JSON/HTML GB fallback) to track data used, plan cap, remaining validity & daily regional breakdown | Queries only the user-provided URL |
| **Token Overview** | Aggregates 7-day tokens across Antigravity, Claude, Codex & DeepSeek Harness with multi-color share & donut ring; click the top-left icon to open the full **AI Usage Summary** dashboard | 100% Local aggregation |

---

## Screenshots

### Claude Ready Network Safety Guard (Local Standards · Zero Third-Party Websites)

Probes `claude.ai/cdn-cgi/trace` and Cloudflare challenge headers directly, combined with standard DNS (Team Cymru ASN / DNSBL), local `getifaddrs` IPv6/TUN inspection, system DNS checks, and pinned egress drift detection with automatic `NWPathMonitor` re-checks on network switch.

<p align="center">
  <img src="docs/images/en/claude-ready-sizes.png" alt="Claude Ready Widget Sizes" width="88%" />
</p>

### DeepSeek Balance & 30-Day Spend Trend

Small displays available balance and alert threshold; Medium combines a 30-day spend bar chart with a dual-color top-up/granted gauge (automatically switches to a clean breakdown layout before any spend is recorded); Large lists Today / 7d / 30d spend with clickable daily bars.

<p align="center">
  <img src="docs/images/en/deepseek-sizes.png" alt="DeepSeek Widget Sizes" width="88%" />
</p>

### Grok Bot Shared Weekly Quota & Activity (100% Local Offline)

Reads local Grok Bot persistence blobs with zero network calls to show shared weekly usage, reset countdown, and 7-day bot leaderboard. When unexpired bonus trial credits are present, all three sizes automatically surface bonus progress and expiry, collapsing back cleanly once expired or depleted.

<p align="center">
  <img src="docs/images/en/grokbot-sizes.png" alt="Grok Bot Widget Sizes" width="88%" />
</p>

### Full Widget Matrix (Small `164×164` · Medium `344×164` · Large `344×Auto`)

<details>
<summary>Expand to view all 8 widgets × 3 sizes (24 cards)</summary>
<br/>
<p align="center">
  <img src="docs/images/en/all-sizes.png" alt="All Widget Sizes" width="92%" />
</p>
</details>

### Widget Gallery, Edit Mode & Usage Summary

| Widget Gallery (Target Display Picker) | Desktop Edit Mode (Snapping & Resize) |
| :---: | :---: |
| <img src="docs/images/en/gallery.png" alt="Widget Gallery" width="100%" /> | <img src="docs/images/en/edit-mode.png" alt="Desktop Edit Mode" width="100%" /> |

| Usage Summary (Yearly Heatmap & Stacked Chart) | Session Inspector & Token Breakdown |
| :---: | :---: |
| <img src="docs/images/en/summary-usage.png" alt="Usage Summary" width="100%" /> | <img src="docs/images/en/summary-sessions.png" alt="Sessions Inspector" width="100%" /> |

### Settings & In-App GitHub Updater

The Settings window smoothly animates its height per tab. The **Updates** tab compares the embedded `GitCommitSHA` against GitHub `main` first, and only pulls, compiles, and atomically relaunches when a newer commit exists.

<p align="center">
  <img src="docs/images/en/settings-update.png" alt="Updates Settings Tab" width="76%" />
</p>

---

## Installation

### Option 1: Direct DMG Install (Recommended)

1. Download the latest `AIQuota-v1.6.8-macOS-arm64.dmg` from [GitHub Releases](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/latest) (Apple Silicon, macOS 14+).
2. Open the DMG and drag **`AI 額度.app`** into `Applications`, then launch (quit any previous version from the menu bar before upgrading).

### Option 2: Build from Source (No Xcode Required)

Requires macOS 14+ (Apple Silicon) and Apple Command Line Tools (`swiftc` & `git`):

```bash
git clone https://github.com/chenzhanyi/ai-quota-desktop-widgets.git
cd ai-quota-desktop-widgets
chmod +x build.sh

# Compile, install to /Applications/AI 額度.app, and launch
./build.sh --install
```

For source builds, you can pin a code signing identity from your login Keychain by saving its 40-character hexadecimal certificate fingerprint in `~/Library/Application Support/AIQuota/signing-identity.sha1`. Only the public fingerprint belongs in this file. A missing or mismatched pinned identity stops the build. The updater checks the current certificate requirement on the new app and its staged copy.

---

## Usage & Settings

- **Connect apps**　In **Settings → Task Capsule → Connect apps**, select the clients and click **Install selected**. Reload the clients and review Codex hooks. The sheet also supports undo. For a dry run, use `"/Applications/AI 額度.app/Contents/MacOS/AIQuota" --setup install all`. Append `--yes` to apply the changes.
- **Task Capsule**　Open **Settings → Task Capsule** and turn on the capsule and **Watch all conversations** for events exposed by Claude Code, Codex, DeepSeek Harness, Antigravity and Grok Bot. The app remembers these choices. Codex Desktop native questions, conversation navigation, Grok Bot and native approval alerts require Accessibility. Codex needs one window with a uniquely identifiable sidebar entry and matching question controls. Screenshots and remote desktop sharing are opt-in and remembered. Sharing may expose drafts. Direct replies depend on the integration. Some alerts open the original app. [Setup and platform details (Traditional Chinese)](Resources/Capsule/CapsuleGuide.md)

- **Desktop Controls**: Drag any widget directly without entering Edit Mode; widgets snap magnetically to screen edges and neighbors (hold `⌥ Option` to temporarily unsnap). Right-click any card to resize, move to another display, or switch between **Segmented / Solid Bar** and **Glass / Solid**.
- **Official Quota Sync (Optional)**: Enable under **Menu Bar → Settings → Access** (off by default; strictly read-only, never stores or refreshes credentials).
  - **Claude** In Official Quota Sync, Auto reads Desktop history for your active organization first. Background checks skip Claude Code when both the 5-hour and weekly readings are under 20 minutes old. Missing readings, older samples or a confirmed weekly reset trigger a fallback check. After a successful Claude Code check, timed refreshes wait 15 minutes before checking again. Click `↻` on the Claude card to check manually. During a rate limit, the app only reloads local data and shows the deadline in details. Desktop only skips Claude Code Keychain access and online quota checks. If Desktop history lags, check Settings → Usage in Claude.
  - **Antigravity**: Install and sign in to the official CLI (`curl -fsSL https://antigravity.google/cli/install.sh | bash && agy`) to display all four model remaining quotas.
- **Keychain access** Startup and background checks are silent. Under **Access**, check each account or choose **Check both**. The app tries existing grants first. Verify the app and item names before choosing Always Allow to remember access. Claude Code and DeepSeek have separate items. An ad hoc signed update may need new approval.
- **DeepSeek API Key**: **Settings → DeepSeek** and paste `sk-...` (stored encrypted in macOS Keychain) with optional full-bar reference and low-balance alert threshold.
- **Traffic Link**: **Settings → Traffic** and paste your eSIM / roaming usage URL with optional plan cap (GB).
- **Language Switching**: Choose **Auto / 简体中文 / 繁體中文 / English** in **Settings → General → Language** — takes effect instantly with no restart.
- **In-App Updates**: **Menu Bar → Check for Updates…** compares against GitHub `main` and builds/relaunches in the background when a new commit is available (custom fork URLs supported).

---

## Data Sources & Privacy

Every source and network behavior is transparently documented inside **Settings → Sources**:

- **Antigravity**: Read-only `~/.gemini/antigravity/brain/*/.system_generated/logs/transcript.jsonl` & `conversation_summaries.db`; runs `agy usage --json` only when enabled and installed.
- **Claude** reads `~/.claude/projects/**/*.jsonl` and checks the active organization in Claude Desktop’s `config.json` to select records from `plan-usage-history.json`. Only while Desktop is running with official sync enabled in Auto mode does the app query OAuth usage and read the organization ID from `~/.claude.json`. The local ID helps match the CLI reading to Desktop if the response omits it. Closing Desktop stops these reads.
- **Claude Ready**: Inspects local IPv6, DNS, proxy/TUN, shell env & timezone on-device with baseline history stored at `~/Library/Application Support/AIQuota/claude-ready-history.json`; zero third-party aggregator websites — probes only `claude.ai`, `api.anthropic.com`, `1.1.1.1`, `status.anthropic.com`, plus standard DNS & RIR RDAP.
- **Codex**: Read-only `~/.codex/sessions/**/*.jsonl` (tokens & `rate_limits`); optional read-only official sync.
- **DeepSeek**: Harness sessions & tokens read-only from `~/.dsh/sessions/` (supports `DSH_HOME`); API key stored in macOS Keychain (`com.local.aiquota.deepseek`) for read-only `GET https://api.deepseek.com/user/balance`; daily delta ledger stored locally at `~/Library/Application Support/AIQuota/deepseek-ledger.json`.
- **Grok Bot**: 100% local read-only `~/Library/Application Support/Grok Bot/sand-client-persistence/*.blob` (weekly cache, bot roster & transcripts). **Zero network requests; never reads credentials or cookies.**
- **Traffic**: URL saved locally in `~/Library/Application Support/AIQuota/settings.json`; sends read-only queries strictly to the URL you provide.

---

## Developer Tests & Offscreen Screenshot Self-Check

```bash
# Run all unit & regression suites (build.sh syntax check, Claude Ready, Grok Bot, DeepSeek Harness & regression tests)
./test.sh

# Offscreen visual checks (supports lang=zh-Hant|zh-Hans|en without touching real desktop/settings)
BIN="build/AI 額度.app/Contents/MacOS/AIQuota"
QUOTA_SHOT="out_desktop.png demo lang=en" "$BIN"
QUOTA_SHOT="out_sizes.png demo sizes=all lang=en" "$BIN"
QUOTA_SHOT="out_gallery.png demo gallery lang=en" "$BIN"
QUOTA_SHOT="out_summary.png demo summary=usage:30d lang=en" "$BIN"

# Scenario simulations: Low DeepSeek / Codex Plus / Codex Pro / Grok Bot Regular (no bonus)
QUOTA_SHOT="out_ds_low.png demo sizes=deepseek do=lowdeepseek lang=en" "$BIN"
QUOTA_SHOT="out_codex_plus.png demo sizes=codex do=codexplus lang=en" "$BIN"
QUOTA_SHOT="out_codex_pro.png demo sizes=codex do=codex1win lang=en" "$BIN"
QUOTA_SHOT="out_grokbot_regular.png demo sizes=grokbot do=grokbotregular lang=en" "$BIN"
```

## License

MIT
