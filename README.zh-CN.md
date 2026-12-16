# AI 额度 · AIQuota

在 Mac 桌面查看 AI 额度、Token 用量与剩余流量。在 Android 手机上，可以从桌面查看用量、接收完成提醒、回答问卷，或继续 Mac 上的开发对话。

[繁體中文](README.md) · **简体中文** · [English](README.en.md)　｜　[更新日志](CHANGELOG.md) · [历史版本](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases)

## 下载 · Mac v1.8.2

| 平台 | 下载 | 使用条件 |
| --- | --- | --- |
| **Mac** | [v1.8.2 源代码 ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.2/AIQuota-v1.8.2-macOS-source.zip) · [安装指南](docs/macos-signing.md) | Apple Silicon、macOS 14 及以上，需要 Apple Command Line Tools。 |
| **Android v1.8.1** | [正式版 APK](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.1/AIQuota-v1.8.1-android.apk) | Android 10 及以上，需要与 Mac 配对。 |
| **服务端 v1.8.1** | [中继服务与网页 ZIP](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.1/AIQuota-v1.8.1-server.zip) | 自建 HTTPS 中继。支持 Docker Compose 或 Ubuntu 搭配 systemd。 |

[Mac 源代码 SHA-256](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.2/SHA256SUMS-v1.8.2.txt) · [Android 与服务端 SHA-256](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.8.1/SHA256SUMS-v1.8.1.txt) · [部署、配对与故障排查](Remote/README.md) · [Mac 任务胶囊指南](Resources/Capsule/CapsuleGuide.md)

**Mac v1.8.2 只提供源代码。** 暂停提供预编译的 DMG 和 App ZIP，等 Developer ID 签名和 Apple 公证完成后再恢复。请保留 Gatekeeper 的安全检查。

**在自己的 Mac 上安装**　解压后，在「终端」进入源代码目录，确认来源可信后执行 `bash build.sh`。无需付费开发者账号。若已有自己的代码签名证书，第一次可以改用 `bash build.sh --choose-signing`。退出旧版后，将 `build/AI 額度.app` 拖到「应用程序」。从旧安装包切换时，macOS 可能要求重新确认权限。

**手机与中继**　Android 和服务端维持 v1.8.1。已经在使用这两个版本的用户无需重装或重新配对。

![Mac 桌面上的 AI 额度小组件](docs/images/zh-CN/overview-desktop.png)

## 手机远程胶囊

让 Mac 保持唤醒并运行「AI 额度」。手机可以在其他 App 上方显示胶囊，点按即可打开对应问题，上滑收起。没有安装 Android App 时，可用浏览器登录处理提醒和问卷。

<p align="center">
  <img src="docs/images/remote/sessions-light.png" width="23%" alt="按平台或项目查找对话" />
  <img src="docs/images/remote/tasks-dark.png" width="23%" alt="待处理问卷与完成提醒" />
  <img src="docs/images/remote/chat-light.png" width="23%" alt="接续现有对话" />
  <img src="docs/images/remote/settings-dark.png" width="23%" alt="通知、悬浮与后台权限快捷设置" />
</p>

### 适配机型与实测范围

| 机型 | 实测功能与限制 |
| --- | --- |
| **vivo X300 Pro**（V2502A，Android 17，OriginOS 7） | v1.8.1 已实测后台问卷、主对话只提醒一次、Mac 锁屏时接收问卷、Codex 发送、Claude 列表滚动及八款挂件预览。前版已验证配对、额度同步、撤销授权、重连和挂件缩放。若后台提醒延迟，请检查[两处电池设置](Remote/README.md#android-app)。 |
| **小米 10S**（M2102J2SC，Android 13，HyperOS 1.0.4.0） | v1.7.0 已实测配对、查看和回复对话、后台胶囊、问卷、完成提醒、断线重连及解除配对。新桌面挂件尚未在此机型上验证。 |

其他 Android 10 及以上机型（包括 OPPO）尚未完成同等实机验证。后台胶囊由 App 绘制，需要悬浮窗权限。

### 手机额度与 Android 桌面挂件

配对后，打开手机上的「額度」即可查看 Codex、Claude、Antigravity、DeepSeek、eSIM 流量、Grok Bot 和 Token 总览。读数和工具图标来自 Mac。遇到权限不足时，请在 Mac 上授权，手机无需填写各平台的 API 密钥。

长按桌面空白处，在小组件列表中找到「AI 額度膠囊」，选择总览或七张独立卡片之一。深色挂件以 4×2 和 2×2 为主，支持调整大小的桌面可以拉高卡片查看更多信息。点按卡片打开完整额度页。桌面上的用量信息对旁人可见。

<p align="center">
  <img src="docs/images/remote/widget-antigravity.png" width="49%" alt="Antigravity 4×2" />
  <img src="docs/images/remote/widget-esim.png" width="22%" alt="eSIM 2×2" />
  <img src="docs/images/remote/widget-tokens.png" width="22%" alt="Token 2×2" />
  <br/><em>桌面挂件示例，使用测试数据</em>
</p>

**OriginOS 7**　长按桌面空白处，选择「添加 → 原子组件」，滑到底部的「应用挂件」，找到「AI 額度膠囊」。要隐藏挂件下方的应用名称，在 App 内选择「額度 → 桌面掛件 → 開啟桌面設定」，关闭「优化三方组件显示效果」。该设置会影响整个桌面，其他挂件的大小和间距也可能改变，重新开启即可恢复。

### 首次配对

1. **服务端**　依照[部署指南](Remote/README.md)配置域名、HTTPS 和 WebSocket。准备好中继网址与管理密钥。
2. **Mac**　在「偏好设置 → 任务胶囊」启用胶囊及「手机远程胶囊 → 启用远程同步」。填入中继网址和管理密钥，点击「生成配对 QR Code」。
3. **Android**　扫码或输入 8 位配对码，有效期两分钟，确认设备名称。从「设置 → 权限快捷设置」开启通知、悬浮胶囊与必要的后台权限。
4. **测试**　让手机返回桌面，在 Mac 的「待处理与示范」中点击「单题」。点按手机胶囊作答，确认两端的待处理项目都消失。

**改用网页**　在 Mac「手机远程胶囊 → 网页访问密码」设置至少 12 个字符的密码，在浏览器中登录后再配对。未设置前，公开网址只会显示锁定页。登录有效期为 12 小时。修改密码会让所有浏览器退出登录，保留现有配对。请保持网页打开。

一台 Mac 一次只能配对一个客户端。**生成新配对码会替换旧配对**。Android v1.7.0 和 v1.8.0 正式版可直接覆盖安装。如果 Android 测试版和正式版包名相同、签名不同，请先保存草稿并解除配对，再卸载测试版。卸载会清除该应用的本地数据。Mac 正式版和 Dev 的设置各自独立。

<details>
<summary>查看网页配对与深色问卷</summary>
<p align="center">
  <img src="docs/images/remote/web-pair.png" width="35%" alt="网页配对" />
  <img src="docs/images/remote/web-task-dark.png" width="35%" alt="网页问卷" />
</p>
</details>

### 在手机上继续对话

| 工具 | Android 对话与操作 |
| --- | --- |
| Codex、Claude Code | 查找现有对话、加载更早的消息。开启文字指令后可通过对应的 CLI 继续对话。 |
| Antigravity | 可读取本地对话。只有 `agy` 能识别的会话才支持继续对话，部分桌面版独有的记录仅供查看。 |
| DeepSeek Harness | 读取本地会话。发送时请解锁 Mac，授予辅助功能权限，将已登录的 Harness 切到前台，打开同一对话并保持输入框为空。无需额外的 API 密钥。 |
| Grok Bot | 接收任务提醒，处理可识别的问卷。私人聊天与 Bot 对话不列入远程对话列表。 |

「允许手机发送文字指令」默认关闭。启用后，指令可能修改 Mac 上的文件。锁屏回复开关仅控制符合条件的 MCP 与 Hook 任务，无法限制对话读取或 CLI 指令。请只配对信任的设备。详见[指令条件与通信协议](Remote/PROTOCOL-chat.md)。

## Mac 任务胶囊

![任务胶囊提醒与作答示范](docs/images/capsule/capsule-demo.gif)

- **只看最终结果**　开启「偏好设置 → 任务胶囊 → 监听所有对话」后，Codex 每轮只在主对话发出最终回复时提醒一次。子代理、后台审查、中止和空回复均不触发完成提醒。
- **直接作答**　问卷支持单选、多选和自由输入。收起后会保留草稿，按 `⌘↩` 提交。权限请求只能拒绝本次操作，需要允许时请回到原程序。
- **设置来源**　「接入助手」可预览与安装 Hook 或 MCP 设置。需要读取原生问卷时，在「授权中心」授予辅助功能权限。详见[平台差异与命令行示例](Resources/Capsule/CapsuleGuide.md)。

## Mac 桌面小组件与数据来源

在菜单栏添加小组件，再用编辑模式移动、调整尺寸或指定屏幕。点击 Token 用量总览可按日期、平台及会话查看消耗。更多细节请见「偏好设置 → 数据来源」。

| 小组件 | 显示内容与来源 |
| --- | --- |
| Claude | 5 小时、每周和模型限额。优先使用 Desktop 缓存，可选择官方同步。 |
| Codex | 按套餐显示 5 小时与每周限额、重置时间及近期 Token。读取本地会话，可选择官方同步。 |
| Antigravity | 额度、重置时间、模型与 Token 分布。使用本地记录及 `agy usage --json`。 |
| DeepSeek | 余额、低余额预警与 30 天花费。余额查询使用钥匙串中的 API 密钥，Harness 用量取自本地记录。 |
| Grok Bot | 共用周额度、重置时间、加赠余额与互动趋势。只读解析本地缓存。 |
| Claude Ready | 检查网络出口、DNS、IPv6 与代理状态。会向相关服务及网络查询端点发出请求。 |
| eSIM 流量 | 使用自行提供的查询网址显示用量、剩余有效期及地区明细。 |
| Token 用量总览 | 汇总 Claude、Codex、Antigravity 和 DeepSeek Harness 的本地用量。 |

<details>
<summary>查看三种尺寸、桌面编辑与用量统计</summary>

![八款小组件的三种尺寸](docs/images/zh-CN/all-sizes.png)

| 桌面编辑 | 用量汇总 | 会话明细 |
| --- | --- | --- |
| ![桌面编辑](docs/images/zh-CN/edit-mode.png) | ![用量汇总](docs/images/zh-CN/summary-usage.png) | ![会话明细](docs/images/zh-CN/summary-sessions.png) |

</details>

## 隐私与更新

手机远程同步默认关闭。启用后，Mac 与手机使用 X25519、HKDF-SHA256 和 AES-256-GCM 加密传输任务、对话、额度读数与工具图标。中继可见设备名称、公钥、配对和连接信息，会短暂缓存密文。浏览器在本地保存配对凭证，公用设备用完请先解除配对再退出登录。

源代码版的「偏好设置 → 版本更新」会对比 GitHub `main`。确认后会执行所选仓库的构建脚本，请只使用可信来源。如果已选择本地证书，更新时会核对原有身份。[本地签名与发布说明](docs/macos-signing.md)

## 从源码构建

Mac 需要 Command Line Tools。在项目根目录运行以下命令。

```bash
bash build.sh
open "build/AI 額度.app"
bash test.sh
```

使用 `AIQUOTA_VARIANT=dev bash build.sh` 可建立独立的开发版。Android 需要 JDK 17、Gradle 8.11.1 或更高的兼容版本及 Android SDK 36。中继测试使用 Node.js 26。

```bash
(cd Remote/android && gradle testDebugUnitTest assembleDebug)
node --test Remote/server/*.test.mjs
```

## License

MIT
