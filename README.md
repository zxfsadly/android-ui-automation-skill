# Android UI 自动化技能（adb + AutoJs6 MCP）

**手机插上电脑、开好 USB 调试，剩下的交给脚本**：装 AutoJs6 → 批量授予权限 → 打开无障碍等服务 → 装上 MCP 插件 → 然后就能让 AI 读屏、点按、输入、截图、录屏，并针对任意 App / 微信小程序现场写脚本。

核心结论先说：**微信小程序会过滤无障碍注入的手势**（AutoJs6 的 `click()/press()/gesture()` 全部无效），所以驱动放在 PC 端，用 `adb shell input tap`（系统级注入）+ `uiautomator dump`（读屏）来做。

---

## 环境要求

- **操作系统**：Windows（脚本依赖 PowerShell 7 及 Windows `adb.exe`）
- **PowerShell**：**PowerShell 7+ (`pwsh`)**（Windows 自带 5.1 不兼容）
- **ADB**：Android `platform-tools`（加入 `PATH` 或通过 `-AdbPath` 指定）

---

## 作为 AI Agent Skill 安装

将本仓库克隆到对应 Agent 的技能目录即可自动发现：

```powershell
# Claude Code（全局）
git clone https://github.com/zxfsadly/android-ui-automation-skill.git "$HOME\.claude\skills\android-ui-automation"

# Antigravity / 通用工作区（项目级）
git clone https://github.com/zxfsadly/android-ui-automation-skill.git ".agents\skills\android-ui-automation"
```

---

## 一条命令装机

```powershell
# 手机：开发者选项 → USB 调试 打开，插线，手机弹窗点「允许」
# 国产机型额外开关见 docs/checklists.md（如小米还需开「USB 调试（安全设置）」+「USB 安装」）
pwsh -File .\scripts\bootstrap.ps1
```

它会：

| 步骤 | 内容 |
|---|---|
| 1 | 查 GitHub 最新 Release（支持 `-GhToken` / `-ApkPath`），按设备 ABI 选 APK，`adb install -r -g` 装 AutoJs6（+ MCP Server 插件） |
| 2 | 按设备 SDK 版本批量授予权限 + `WRITE_SECURE_SETTINGS`，开无障碍、通知监听（`cmd notification allow_listener`）、电池白名单并输出验收表 |
| 3 | `adb forward tcp:9637 tcp:9637` 并发 HTTP 请求实测手机端 MCP 服务是否响应 |
| 4 | 打印「还差哪两步」（插件中心启用 + 抽屉开关 + 取令牌） |

分步执行 / 只校验 / 离线安装：

```powershell
pwsh -File .\scripts\install-autojs6.ps1 -WithMcpPlugin
pwsh -File .\scripts\install-autojs6.ps1 -ApkPath .\autojs6.apk   # 本地 APK 离线安装
pwsh -File .\scripts\setup-autojs6.ps1                            # 授予 + 输出验收表
pwsh -File .\scripts\setup-autojs6.ps1 -VerifyOnly                # 只查不改
pwsh -File .\scripts\setup-autojs6.ps1 -EnablePointerLocation     # 可选：同时开指针位置覆盖层
```

---

## 目录

```text
.
├── SKILL.md                      # 技能定义（AI 代理入口）
├── scripts/
│   ├── bootstrap.ps1             # 一键装机（装 App + 授权限 + 转发 + HTTP 探测）
│   ├── install-autojs6.ps1       # 从 GitHub Releases 或本地 APK 安装 AutoJs6 / MCP 插件
│   ├── setup-autojs6.ps1         # 批量授予权限、开无障碍/通知监听等（含 SDK 适配与验收表）
│   ├── adb-ui.ps1                # 通用 UI 驱动库（读屏/查找/点击/滑动/输入/截图/Dump/录屏）
│   └── mcp-client.ps1            # AutoJs6 MCP 客户端（Streamable HTTP，默认绕过代理）
├── examples/
│   ├── popmart-order.ps1         # 完整案例：随机挑商品 → 下单 → 停在支付页
│   └── autojs6-template.js       # 手机端 AutoJs6 脚本模板
└── docs/
    ├── checklists.md             # 权限、功能、国产 ROM 开关与 MCP 配置对照表
    └── pitfalls.md               # 15 条实战踩坑
```

---

## 装好之后：让 AI 读屏与写脚本

```powershell
. .\scripts\adb-ui.ps1
Initialize-AdbUi                       # 自动选设备 + 读逻辑屏幕尺寸（优先 Override size）
Set-StayAwake usb                      # 可选：插 USB 时保持屏幕常亮不锁屏

Get-Ui | Show-UiText                   # 读屏：列出 text 与 content-desc 及中心坐标
Find-UiNode '^立即购买$'                # 定位控件（省略 -Doc 时自动读屏，支持 -ResourceId / -Last）
Tap-UiText '^立即购买$'                 # 点击（走 adb input tap）
Wait-UiText '^确认订单$' -TimeoutSec 15 # 等待页面特征出现
Swipe-UiDirection Up                   # 按屏幕比例上滑（不硬编码像素）
Scroll-ToText '^收货地址$'              # 滚动查找目标文案
Save-Screenshot .\now.png              # 截图（给视觉模型看图或留档）
Save-UiDump .\fail_scene               # 失败时一键保存 XML + PNG 现场
```

写新脚本按 **五步法**（`SKILL.md` 阶段 C）：

1. 锁定该界面**独有**的锚点文案
2. 读屏摸底，记录 `text` / `content-desc` 与纵向位置
3. 用「文案 + 纵向区间」双条件定位
4. 每步点击后校验下一步特征，失败就 `Save-UiDump` 留现场
5. 设明确停止条件；坐标全部实时取，不硬编码

跑现成案例：

```powershell
pwsh -File .\examples\popmart-order.ps1 -Record            # 带录屏
pwsh -File .\examples\popmart-order.ps1 -StopAt confirm    # 停在确认订单页
```

---

## 使用 AutoJs6 MCP 客户端（手机端执行）

适用于跑 AutoJs6 JS 脚本、写剪贴板辅助中文输入、读设备信息等无需点击小程序的场景：

```powershell
adb forward tcp:9637 tcp:9637
$env:AUTOJS6_MCP_TOKEN = '<token>'

pwsh -File .\scripts\mcp-client.ps1 -List
pwsh -File .\scripts\mcp-client.ps1 -Tool device_ping
pwsh -File .\scripts\mcp-client.ps1 -Tool script_run -ToolArgs '{"source":"toast(\"hi\")"}'
```

---

## 权限清单的脚本化

[docs/checklists.md](./docs/checklists.md) 把 AutoJs6 的「权限申请向导」「功能开启清单」「MCP 插件安装」和「国产机型 USB 调试开关」逐项翻成 adb 命令，并标出哪些必须手动（浮动按钮、远程连接、部分 ROM 后台弹出界面等）。

关键一条：

```powershell
adb shell pm grant org.autojs.autojs6 android.permission.WRITE_SECURE_SETTINGS
```

授了它，AutoJs6 才能自己开关无障碍等系统设置——**不需要 root**。

---

## 安全边界

- 只操作自己的账号与设备。
- 涉及支付的流程停在支付页，不代替人输入密码/指纹。
- 录屏可能含姓名、手机号、地址，分享前检查。

## License

MIT
