# AIQuota · AI 額度

Track AI quotas, token usage and remaining mobile data on your Mac. Away from your desk, get completion alerts on Android, answer questions or continue a coding session from your phone.

[繁體中文](README.md) · [简体中文](README.zh-CN.md) · **English**　｜　[Changelog](CHANGELOG.md) · [All releases](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases)

## Download v1.7.0

| Platform | Download | Requirements |
| --- | --- | --- |
| **Mac** | [DMG installer](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.7.0/AIQuota-v1.7.0-macOS-arm64.dmg) · [ZIP archive](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.7.0/AIQuota-v1.7.0-macOS-arm64.zip) | Apple Silicon, macOS 14 or later. Choose either format. |
| **Android** | [Release APK](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.7.0/AIQuota-v1.7.0-android.apk) | Android 10 or later, paired with a Mac. |
| **Server** | [Relay and web client ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.7.0/AIQuota-v1.7.0-server.zip) | Host your own HTTPS relay with Docker Compose or Ubuntu and systemd. |

[SHA-256 checksums](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.7.0/SHA256SUMS-v1.7.0.txt) · [Deployment, pairing and troubleshooting](Remote/README.md) · [Mac Task Capsule guide](Resources/Capsule/CapsuleGuide.md)

**For local widgets and reminders, the Mac app is all you need.** Quit the previous version from the menu bar and drag `AI 額度.app` into Applications. This build is locally signed and hasn't been notarized by Apple. Review permissions under **Settings → Access** if prompted after upgrading.

![AIQuota widgets on the Mac desktop](docs/images/en/overview-desktop.png)

## Task Capsule on your phone

Keep your Mac awake with AIQuota running. Android can show a capsule over other apps. Tap it to open the matching question or swipe up to dismiss it. You can also use a browser to receive alerts and answer questions.

<p align="center">
  <img src="docs/images/remote/sessions-light.png" width="23%" alt="Find conversations by tool or project" />
  <img src="docs/images/remote/tasks-dark.png" width="23%" alt="Pending questions and completion alerts" />
  <img src="docs/images/remote/chat-light.png" width="23%" alt="Continue a conversation" />
  <img src="docs/images/remote/settings-dark.png" width="23%" alt="Notification, overlay and background permission shortcuts" />
</p>

**Fully tested Android device**　Xiaomi 10S (M2102J2SC, Android 13, HyperOS 1.0.4.0). We verified pairing, reading and replying to conversations, background capsules, forms, completion alerts, reconnection and unpairing on this configuration. Other Android 10+ devices, including OPPO and vivo phones, support the standard Android features but haven't completed the same test run. The app draws its own capsule and requires overlay permission.

### First pairing

1. **Server**　Follow the [deployment guide](Remote/README.md) to configure a domain, HTTPS and WebSocket support. Have your relay URL and admin key ready.
2. **Mac**　Open **Settings → Task Capsule**, enable the capsule, then select **Remote phone → Enable remote sync**. Enter the relay URL and admin key and click **Generate Pairing QR**.
3. **Android**　Scan the QR code or enter the eight-character code within two minutes. Confirm the device name. Use the permission shortcuts in Settings to enable notifications, overlays and background activity as needed.
4. **Test**　Return to the phone's home screen. On the Mac, choose **Pending & demos → One question**. Tap the capsule on your phone, answer and check that the pending task disappears on both devices.

**Using a browser**　On the Mac, set a password of at least 12 characters under **Remote phone → Web access password**. The site stays locked until you set it. Sign in, pair and keep the page open. Sessions last 12 hours. Changing the password signs out all browsers and preserves the pairing.

A Mac pairs with one client at a time. **Generating a new code replaces the existing pairing.** If you're switching from an Android test build, save any drafts you need and unpair first. The release APK uses a different signature, so uninstall the test build before installing the release. This clears the app's local data on the phone. The Mac release and Dev builds keep separate settings.

<details>
<summary>Preview web pairing and a question in dark mode</summary>
<p align="center">
  <img src="docs/images/remote/web-pair.png" width="35%" alt="Web pairing" />
  <img src="docs/images/remote/web-task-dark.png" width="35%" alt="Web form in dark mode" />
</p>
</details>

### Supported tools on Android

| Tool | Conversations and actions |
| --- | --- |
| Codex, Claude Code | Search existing conversations and load earlier messages. Enable text commands to resume through the corresponding CLI. |
| Antigravity | Browse local conversations. To resume a session, `agy` must recognize it. Some desktop-only sessions are read-only. |
| DeepSeek Harness | Read local history. To send a message, unlock the Mac, grant Accessibility permission and bring the signed-in Harness window to the foreground with the same chat open and the input empty. No extra API key is required. |
| Grok Bot | Receive alerts and answer supported forms. Private chats and bot conversations stay off the remote conversation list. |

**Allow phone to send text commands** is off by default. Enabling it may allow commands to change files on your Mac. The lock-screen reply setting only controls eligible MCP and hook tasks. It doesn't restrict conversation access or CLI commands. Pair only trusted devices. See the [protocol and command requirements](Remote/PROTOCOL-chat.md).

## Task Capsule on Mac

![Task Capsule notifications and replies](docs/images/capsule/capsule-demo.gif)

- **Final answers only**　Enable **Settings → Task Capsule → Watch all conversations** for a single Codex alert per turn when the main conversation receives its final answer. Subagents, background reviews, interrupted turns and empty replies finish silently.
- **Answer in place**　Choose one or more options or enter text. Collapsing the capsule preserves the draft. Press `⌘↩` to submit. You can deny an approval request once. To grant permission, return to the original app.
- **Connect apps**　Preview and install hooks or MCP configuration. For native forms, grant Accessibility permission under **Access**. See [platform differences and command-line examples](Resources/Capsule/CapsuleGuide.md).

## Desktop widgets and data sources

Add widgets from the menu bar. In edit mode, move or resize them and choose a display. Open the token overview to explore usage by date, tool or session. See **Settings → Sources** for details.

| Widget | Readings and sources |
| --- | --- |
| Claude | Five-hour, weekly and model limits. Uses the Desktop cache first, with optional official sync. |
| Codex | Plan-specific five-hour and weekly limits, reset times and recent token usage. Reads local sessions with optional official sync. |
| Antigravity | Quotas, reset times, models and token distribution from local records and `agy usage --json`. |
| DeepSeek | Balance, low-balance alerts and 30-day spending. Balance queries use an API key in Keychain. Harness usage comes from local records. |
| Grok Bot | Shared weekly quota, reset times, bonus credits and activity trends from the local cache. |
| Claude Ready | Checks outbound routing, DNS, IPv6 and proxies. Contacts relevant services and network diagnostic endpoints. |
| eSIM data | Usage, remaining validity and regional breakdown from a URL you supply. |
| Token overview | Local usage across Claude, Codex, Antigravity and DeepSeek Harness. |

<details>
<summary>View three widget sizes, desktop editing and usage reports</summary>

![All eight widgets in three sizes](docs/images/en/all-sizes.png)

| Edit mode | Usage summary | Session details |
| --- | --- | --- |
| ![Edit mode](docs/images/en/edit-mode.png) | ![Usage summary](docs/images/en/summary-usage.png) | ![Session details](docs/images/en/summary-sessions.png) |

</details>

## Privacy and updates

Remote sync is off by default. When enabled, the Mac and phone use X25519, HKDF-SHA256 and AES-256-GCM to encrypt tasks and conversations. The relay sees device names, public keys, pairing and connection metadata, and briefly buffers encrypted messages. Browsers store pairing credentials locally. On shared devices, unpair before signing out.

**Settings → Updates** compares your build with GitHub `main` and compiles updates locally. For custom signing, see the [signing and verification guide](docs/AI額度-1.6.4-簽章與原生問卷驗收.md).

## Build from source

On a Mac with Command Line Tools installed, run these commands from the repository root.

```bash
bash build.sh
open "build/AI 額度.app"
bash test.sh
```

Use `AIQUOTA_VARIANT=dev bash build.sh` for a separate development build. Android requires JDK 17, Gradle 8.11.1 or a compatible later version, and Android SDK 36. Relay tests use Node.js 26.

```bash
(cd Remote/android && gradle testDebugUnitTest assembleDebug)
node --test Remote/server/*.test.mjs
```

## License

MIT
