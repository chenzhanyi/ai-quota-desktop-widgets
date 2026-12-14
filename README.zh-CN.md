<div align="center">

# AI 额度 · AIQuota

**原生 macOS 桌面小组件 — 一眼看清 AI 额度、账户余额、eSIM 流量与本地 Token 统计**

![macOS 14+](https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-111827?style=flat-square&logo=apple&logoColor=white)
![SwiftUI + AppKit](https://img.shields.io/badge/SwiftUI%20%2B%20AppKit-免%20Xcode%20编译-F05138?style=flat-square&logo=swift&logoColor=white)
![Version](https://img.shields.io/badge/version-v1.6.8-4D6BFE?style=flat-square)
![Languages](https://img.shields.io/badge/i18n-%E7%B9%81%E9%AB%94%20%7C%20%E7%AE%80%E4%BD%93%20%7C%20English-10A37F?style=flat-square)
![License: MIT](https://img.shields.io/badge/license-MIT-10A37F?style=flat-square)

[繁體中文](README.md) · **简体中文** · [English](README.en.md)

<a href="https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/download/v1.6.8/AIQuota-v1.6.8-macOS-arm64.dmg"><img src="https://img.shields.io/badge/%E7%AB%8B%E5%8D%B3%E4%B8%8B%E8%BD%BD-v1.6.8%20%C2%B7%20DMG-4D6BFE?style=for-the-badge&logo=apple&logoColor=white" alt="立即下载" /></a>

[历史版本](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases) · [功能总览](#支持项目一览) · [效果截图](#效果截图) · [快速安装](#安装方式) · [隐私与数据来源](#数据来源与隐私原则) · [更新日志](CHANGELOG.md)

<br/>

<img src="docs/images/zh-CN/overview-desktop.png" alt="AI 额度桌面总览" width="92%" />

</div>

---

## ✦ 任务胶囊：AI 干完活，从刘海弹给你看

<p align="center">
  <img src="docs/images/capsule/capsule-demo.gif" alt="任务胶囊动效：完成提醒、胶囊作答、单次拒绝" width="720" />
</p>

<p align="center"><sub>动画由 App 自身的 SwiftUI 视图离屏逐帧渲染，全部为合成演示数据，没有录到任何真实对话或桌面。</sub></p>

同时开着 Claude、Codex、DeepSeek、Antigravity、Grok 跑任务？不用再挨个切窗口盯进度。任务胶囊住在刘海下方，哪个 AI 有动静就从屏幕顶端“吸”出来：

- **⚡ 完成即弹**：任务完成时黑色胶囊从刘海滑出并响一声，约 3.5 秒后被吸回刘海。不抢焦点、不打断输入。开启“监听所有对话”后，Codex 每轮只在主对话发出最终回复时提醒一次。子代理和后台审查结束时不会提示完成。
- **📝 胶囊里直接作答**：AI 提问（单选、多选、自由输入）时胶囊展开成问卷卡，点完提交，答案送回原对话。推荐选项只标注，不替你预选。
- **🛡 权限只拒不放**：遇到命令审批，胶囊只提供“拒绝本次操作”或回到原程序，**永远不会自动批准**。锁屏、超时、重放或桌面已处理，一律停止提交。
- **🎬 精修动效**：弹出、展开、提交收起、取消吸回，每段都是逐帧调过的“精灵”动画，60 fps；系统开启“减弱动态效果”时自动改为淡入淡出。
- **🔊 四种提示音**：完成、需要审核、等待作答、已提交，可分别开关、试听、调节音量，不改系统音量。
- **🔒 纯本机**：只走同一用户的本机 Unix socket，不用官方 Remote Control、不上云、不读凭据、不上传对话。

所有设置集中在“偏好设置 → 任务胶囊”。

---

## 核心亮点

- **原生桌面体验**：纯 SwiftUI + AppKit 打造，直接贴附在 macOS 桌面图标层之上、常驻顶部菜单栏（无 Dock 图标），支持双屏幕指定放置、跨屏幕自由拖拽与 `16pt` 磁吸对齐（触控板震动反馈）。
- **液态玻璃＋分段方格美学**：默认采用原生 `.behindWindow` 深色毛玻璃（亮色壁纸不染色、单一微光细框），亦可一键切换为纯黑深色；全套卡片统一使用分段 LED 方格进度条（亦支持连续条），达 **85% 以上**自动转警示红。
- **隐私优先、默认只读**：多数数据均由本地日志与缓存直接只读解析；DeepSeek API Key 加密存于 macOS 钥匙串；Claude 桌面版关闭即刻停止一切读取并冻结变暗。
- **三语即时切换（繁體中文／简体中文／English）**：内置完整多语言引擎，可在「偏好设置 → 界面语言」选择跟随系统或手动切换，全套小组件、弹窗、汇总、菜单栏与日期倒计时即时生效免重启。
- **免 Xcode 编译＆内置在线更新**：可下载 DMG 直接拖拽安装，亦可用系统 `swiftc` 一键编译，并内置 GitHub 版本比对与后台热更新。

---

## 支持项目一览

| 卡片 | 监控重点 | 数据方式 |
|---|---|---|
| **Antigravity（反重力）** | **Gemini / Claude & GPT** 四项每周与 5 小时剩余额度、重置时间，以及本地近 7 天／今日 Token、活跃会话与模型分布 | 本地日志 + 官方 `agy usage --json` |
| **Claude** | **5 小时限额**、**每周限额**与模型专属周限额（Opus / Sonnet / Fable）、重置倒计时、消耗速度预估与近 7 天 Token。<br>**安全规则**：Claude 桌面版一关闭即停止一切读取并冻结变暗，重开自动恢复 | 本地记录 + 可选官方 OAuth 同步 |
| **Claude Ready** | **本地网络安全体检（不依赖第三方检测站）**：0–100 安全评分、出口地区合规、住宅／机房 ASN 识别、Cloudflare 盾预检、Web/API 分流一致性、本机 IPv6/DNS 防泄露、出口漂移哨兵与 `NWPathMonitor` 切网自动自检 | 直测 `claude.ai` + 标准 DNS (Team Cymru / DNSBL) / RDAP + 本机系统诊断 |
| **Codex** | **按套餐自动切换版面**：Plus 显示 **5 小时＋每周**双列限额（与 Claude 一致）；Pro 单列每周限额时自动补齐近 7 天迷你趋势图与三段式底栏 | 本地 `~/.codex/sessions` + 可选官方同步 |
| **DeepSeek** | 按币种显示可用余额及花费（`CNY ¥` / `USD $`），旧账本会自动迁移、**充值／赠送双色分段水位**、自定义低余额预警，并在本地自动记录每日余额差值绘制**近 30 天花费趋势图**（大号可点击单日明细）；同时收录 **DeepSeek Harness** 本地会话与 Token | 钥匙串密钥查官方 `/user/balance` + 本地账本与 Harness 日志 |
| **Grok Bot** | 显示与 Cursor 共用的 **Premium 每周限额**、重置倒计时、消耗速度预估，以及**近 7 天每日互动趋势与活跃 Bot 排行**；**赠送试用余额自动检测**（有有效余额时显示进度与到期日，过期／用完／无赠送时自动切回常态指标） | **纯本地免联网**只读解析 `sand-client-persistence` |
| **流量使用（eSIM）** | 粘贴自定义查询网址即自动监控（原生支持 BillionConnect / Trip 格式如 `flow-consumer-center.billionconnect.com/usageq/trip/...`，兼容通用 JSON／网页 GB 数值），显示已用／总量上限、剩余有效期与地区每日明细 | 仅查询用户自填网址 |
| **Token 用量总览** | 汇总 Antigravity、Claude、Codex 与 DeepSeek Harness 近 7 天 Token、多色占比与圆环图；点左上角图标打开完整 **Agent HUD 用量汇总窗口** | 纯本地汇总 |

---

## 效果截图

### Claude Ready 网络安全体检（本地标准协议・免第三方检测站）

直测 `claude.ai/cdn-cgi/trace` 与 Cloudflare 盾响应头，结合标准 DNS（Team Cymru ASN / DNSBL）、本机 `getifaddrs` IPv6/TUN、系统 DNS 与历史出口漂移基准，提供三档安全分级（安全／谨慎／高危）与切网自动巡检。

<p align="center">
  <img src="docs/images/zh-CN/claude-ready-sizes.png" alt="Claude Ready 三尺寸实样" width="88%" />
</p>

### DeepSeek 余额与 30 天花费趋势

小号呈现可用余额与预警门槛；中号整合 30 天花费柱状图与双色水位条（初次绑定尚无扣费记录时自动切换为精简构成版面）；大号列出今日／7 天／30 天花费并支持点击任一天柱子查看单日花费与结余。

<p align="center">
  <img src="docs/images/zh-CN/deepseek-sizes.png" alt="DeepSeek 余额三尺寸实样" width="88%" />
</p>

### Grok Bot 共用周额度与互动趋势（纯本地免联网）

纯本地读取 Grok Bot 缓存，自动呈现每周共用限额、重置倒计时与近 7 天互动排行；若账户当下有未过期的赠送试用余额，小／中／大号皆会自动切换显示赠送余额与到期日，过期或用完后自动收合回常态版面。

<p align="center">
  <img src="docs/images/zh-CN/grokbot-sizes.png" alt="Grok Bot 三尺寸实样" width="88%" />
</p>

### 全系列小组件三尺寸总览（小 `164×164` · 中 `344×164` · 大 `344×自适应`）

<details>
<summary>展开查看 8 款小组件 × 3 种尺寸完整实样</summary>
<br/>
<p align="center">
  <img src="docs/images/zh-CN/all-sizes.png" alt="全尺寸小组件实样" width="92%" />
</p>
</details>

### 添加小组件、编辑模式与用量汇总窗口

| 添加小组件（多屏幕指定放置） | 桌面编辑模式（磁吸对齐＋尺寸切换） |
| :---: | :---: |
| <img src="docs/images/zh-CN/gallery.png" alt="添加小组件窗口" width="100%" /> | <img src="docs/images/zh-CN/edit-mode.png" alt="桌面编辑模式" width="100%" /> |

| 用量汇总（年度热力图＋堆叠柱状图） | 会话查看与 Token 拆解 |
| :---: | :---: |
| <img src="docs/images/zh-CN/summary-usage.png" alt="用量汇总页" width="100%" /> | <img src="docs/images/zh-CN/summary-sessions.png" alt="会话查看与 Token 拆解" width="100%" /> |

### 偏好设置与 GitHub 在线热更新

设置窗口切换分页时会按内容高度平滑伸缩；切入「版本更新」时会先比对本地 `GitCommitSHA` 与远端 `main` 分支，确认有新 Commit 才触发增量拉取、后台编译与原子替换重启。

<p align="center">
  <img src="docs/images/zh-CN/settings-update.png" alt="版本更新设置页" width="76%" />
</p>

---

## 安装方式

### 方式一：DMG 直接安装（推荐）

1. 前往 [Releases 发行页](https://github.com/chenzhanyi/ai-quota-desktop-widgets/releases/latest) 下载最新的 `AIQuota-v1.6.8-macOS-arm64.dmg`（支持 Apple Silicon M 系列、macOS 14+）。
2. 打开 DMG，将 **`AI 額度.app`** 拖拽至「应用程序」文件夹后启动即可（升级前请先从顶部菜单栏退出旧版）。

### 方式二：从源码一键编译（免 Xcode）

需要 macOS 14+（Apple Silicon）与 Command Line Tools（系统内置 `swiftc` 与 `git`）：

```bash
git clone https://github.com/chenzhanyi/ai-quota-desktop-widgets.git
cd ai-quota-desktop-widgets
chmod +x build.sh

# 编译并自动安装至 /Applications/AI 額度.app 后启动
./build.sh --install
```

如需固定本机签名，请将登录钥匙串中的代码签名证书指纹（40 位十六进制 SHA-1）保存到 `~/Library/Application Support/AIQuota/signing-identity.sha1`。文件只保存公开指纹。已指定的身份缺失或不符时会停止构建。内置更新会核对新版和暂存副本的签名身份。

---

## 常用设置与操作

- **桌面交互**：无需进入编辑模式即可直接拖拽小组件；靠近其他小组件或屏幕边缘会自动磁吸（按住 `⌥` 暂时取消）；在任意卡片按右键可切换尺寸、移至另一屏幕、切换「分段方格／连续条」或「液态玻璃／纯黑深色」。
- **接入助手**　在「偏好设置 → 任务胶囊 → 接入助手」中勾选客户端，点击「安装所选」，再重新加载客户端并审阅 Codex Hook。助手也能还原。可用 `"/Applications/AI 額度.app/Contents/MacOS/AIQuota" --setup install all` 预览，加 `--yes` 才会写入。
- **任务胶囊**　进入「偏好设置 → 任务胶囊」，启用任务胶囊并打开「监听所有对话」，即可接收 Claude Code、Codex、DeepSeek Harness、Antigravity 和 Grok Bot 可提供的事件。重启后会保留选择。Codex 原生问卷、原对话定位、Grok Bot 和原生权限窗口识别需要辅助功能授权。Codex 需能在单一窗口核对唯一侧栏对话和原生题目。截图与远程桌面默认关闭，开启后会记住选择，屏幕共享也可能显示草稿。能否直接回复取决于接入方式，部分提示会打开原程序。[接入说明与平台差异](Resources/Capsule/CapsuleGuide.md)
- **官方额度授权（可选）**：点菜单栏 → **「偏好设置 → 授权中心」** 开启官方额度查询（默认关闭，严格只读不保存凭证、不自动续登）。
  - **Claude** 在「官方额度与钥匙串」选择「自动」后，后台优先读取当前组织的 Desktop 记录。5 小时和每周额度都齐全且未满 20 分钟时，会跳过 Claude Code 查询。记录过期、缺少数据或早于已确认的每周重置时间时，才会自动补查。Claude Code 查询成功后 15 分钟内，定时刷新不会重复查询。点击 Claude 卡片的 `↻` 可手动查询。限流期间只重读本地记录，详情会显示限制结束时间。「仅 Desktop」不读 Claude Code 钥匙串，也不查询线上额度。Desktop 写入可能延迟，可在 Claude「设置 → 使用量」核对。
  - **Antigravity**：安装并登录官方 CLI（`curl -fsSL https://antigravity.google/cli/install.sh | bash && agy`）即可自动显示四项模型剩余额度。
- **钥匙串授权** 启动和后台查询不会弹出验证框。授权中心可分别查询或点击「一起检查两项」。优先沿用已有授权。若系统询问，确认 App 和项目名称后可选「始终允许」（Always Allow）。Claude Code 和 DeepSeek 分开授权。临时签名的新版可能需要重新授权。
- **DeepSeek 密钥**：到 **「偏好设置 → DeepSeek」** 粘贴 `sk-...`（安全存于 macOS 钥匙串），可选填满格基准金额与低余额预警门槛。
- **流量链接**：到 **「偏好设置 → 流量链接」** 粘贴 eSIM／漫游查询网址，并可选填套餐总量（GB）。
- **语言切换**：在「偏好设置 → 常规 → 界面语言」选择 **跟随系统 / 简体中文 / 繁體中文 / English**，立即生效免重启。
- **在线自动更新**：菜单栏 → **「检查在线更新…」**，自动比对 GitHub `main` 最新 Commit，有新版时一键后台编译并重启（亦支持自定义 Fork 仓库地址）。

---

## 数据来源与隐私原则

App 内置 **「偏好设置 → 数据来源」** 完整列出每项来源与网络行为：

- **Antigravity**：只读 `~/.gemini/antigravity/brain/*/.system_generated/logs/transcript.jsonl`、`conversation_summaries.db`；开启授权且已装 `agy` 时调用 `agy usage --json`。
- **Claude** 只读 `~/.claude/projects/**/*.jsonl`，并按 Claude 桌面版 `config.json` 中的组织读取 `plan-usage-history.json`。仅在开启官方同步、选择自动模式且桌面版运行时查询 OAuth 用量，并读取 `~/.claude.json` 的组织 ID。若官方响应未提供组织 ID，会用这项本地数据核对来源。关闭桌面版即停止读取。
- **Claude Ready**：本机系统检查公网 IPv6、DNS、代理／TUN、终端变量与时区，历史基准仅存于 `~/Library/Application Support/AIQuota/claude-ready-history.json`；网络层不依赖第三方商业检测站，仅直测 `claude.ai`／`api.anthropic.com`／`1.1.1.1`／`status.anthropic.com` 与标准 DNS／RIR RDAP。
- **Codex**：只读 `~/.codex/sessions/**/*.jsonl`（含 Token 与 `rate_limits`）；开启授权时只读同步官方接口。
- **DeepSeek**：会话与 Token 只读自 `~/.dsh/sessions/`（支持 `DSH_HOME`）；API Key 存于系统钥匙串（`com.local.aiquota.deepseek`），仅查 `GET https://api.deepseek.com/user/balance`；本地每日差值账本存于 `~/Library/Application Support/AIQuota/deepseek-ledger.json`。
- **Grok Bot**：纯本地只读 `~/Library/Application Support/Grok Bot/sand-client-persistence/*.blob`（周额度缓存、Bot 名册与对话副本）；**完全不联网、不读凭证或 Cookie**。
- **流量使用**：链接仅存于 `~/Library/Application Support/AIQuota/settings.json`，仅向用户自填网址发出只读查询。

---

## 开发者测试与截图自检

```bash
# 一键运行全部单元与回归测试（含 build.sh 语法检查、Claude Ready、Grok Bot、DeepSeek Harness 与回归套件）
./test.sh

# 离屏截图自检（支持 lang=zh-Hant|zh-Hans|en，不影响真实桌面与个人设置）
BIN="build/AI 額度.app/Contents/MacOS/AIQuota"
QUOTA_SHOT="out_desktop.png demo lang=zh-Hans" "$BIN"
QUOTA_SHOT="out_sizes.png demo sizes=all lang=zh-Hans" "$BIN"
QUOTA_SHOT="out_gallery.png demo gallery lang=zh-Hans" "$BIN"
QUOTA_SHOT="out_summary.png demo summary=usage:30d lang=zh-Hans" "$BIN"

# 场景模拟：DeepSeek 低余额无扣费 / Codex Plus / Codex Pro / Grok Bot 常态无赠送
QUOTA_SHOT="out_ds_low.png demo sizes=deepseek do=lowdeepseek lang=zh-Hans" "$BIN"
QUOTA_SHOT="out_codex_plus.png demo sizes=codex do=codexplus lang=zh-Hans" "$BIN"
QUOTA_SHOT="out_codex_pro.png demo sizes=codex do=codex1win lang=zh-Hans" "$BIN"
QUOTA_SHOT="out_grokbot_regular.png demo sizes=grokbot do=grokbotregular lang=zh-Hans" "$BIN"
```

## License

MIT
