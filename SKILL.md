---
name: android-ui-automation
description: 手机插上电脑并开启 USB 调试后，自动装好 AutoJs6（含 MCP 插件）、批量授予权限、打开无障碍等服务，再通过 adb 注入点击 + uiautomator 读屏驱动任意 App / 微信小程序界面，并据此为具体 App 现场开发可复用的自动化脚本。适用于下单、签到、领券、表单填写、批量点按等真实设备操作，尤其是 App 会过滤无障碍手势注入的情况。
---

# Android UI 自动化（装机 → 读屏 → 驱动 → 成稿）

## 环境要求与路径约定

- **运行环境**：Windows + **PowerShell 7 (`pwsh`)** + Android `platform-tools`（`adb`）。
- **路径约定**：下文 `scripts/...`、`examples/...`、`docs/...` 均**相对于本 `SKILL.md` 所在目录**。当在其它业务项目目录触发本技能时，先定位 `$SkillDir`（本文件所在目录）再拼接脚本路径，不要假设当前工作目录就是技能目录。

## 何时用

- 用户要把手机上的重复点按流程变成脚本（下单、签到、领券、填表、批量操作）。
- 目标在 **App 或微信/支付宝小程序**里，必须读屏找控件再点击。
- 试过 AutoJs6 / Appium / 无障碍点击但**点了没反应**（合成手势被过滤）。
- 需要一边跑一边**录屏**留证。

不适用：能直接调接口的（优先走接口）；需要 root 的系统级操作。

---

## 阶段 A：装机（0 → 1，全自动）

用户只做两件事：**插 USB**、**手机弹窗点「允许 USB 调试」**（国产机型额外开关见 [docs/checklists.md](./docs/checklists.md)：小米/红米需开「USB 调试（安全设置）」+「USB 安装」，OPPO/一加需开「禁止权限监控」，vivo 需开「USB 模拟点击」，华为/荣耀需开「仅充电模式下允许 ADB 调试」）。其余交给脚本：

```powershell
pwsh -File "$SkillDir\scripts\bootstrap.ps1"
```

它依次做：

1. [install-autojs6.ps1](./scripts/install-autojs6.ps1) —— 查 GitHub 最新 Release（支持 `-GhToken` 防限流或 `-ApkPath` 离线安装），按设备 ABI 选 APK，`adb install -r -g`，顺带装 MCP Server 插件
2. [setup-autojs6.ps1](./scripts/setup-autojs6.ps1) —— 按 Android SDK 版本批量授予权限 + 打开无障碍/通知监听等服务并输出验收表
3. `adb forward tcp:9637 tcp:9637` + HTTP 实测探测手机端 MCP 服务是否响应
4. 输出「还差哪两步」的提示

单独跑 / 只校验：

```powershell
pwsh -File "$SkillDir\scripts\install-autojs6.ps1" -WithMcpPlugin
pwsh -File "$SkillDir\scripts\setup-autojs6.ps1"                     # 授予 + 验收表
pwsh -File "$SkillDir\scripts\setup-autojs6.ps1" -VerifyOnly         # 只查不改
```

> 长时间跑自动化建议防息屏锁屏：`adb shell svc power stayon usb`（或调用 `Set-StayAwake usb`）。
> 完整权限/功能清单见 [docs/checklists.md](./docs/checklists.md)。其中 `WRITE_SECURE_SETTINGS` 是关键——它让 AutoJs6 能自己开关无障碍，不需要 root。

---

## 阶段 B：摸清界面（每次新目标都要做）

1. **读屏**（自动兼容 `text` 与 `content-desc`）
   ```powershell
   . "$SkillDir\scripts\adb-ui.ps1"; Initialize-AdbUi
   Get-Ui | Show-UiText          # 加 -ShowId 可同时打印 resource-id
   Save-Screenshot .\preview.png # 纯图标/视觉界面时截图辅助定位
   ```
2. **选锚点**：挑该界面**独有**的文案。反例：「泡泡玛特」在微信搜索结果页、聊天、公众号里都有；正例：小程序底部导航的「在线抽盒」。
3. **记录结构**：每屏有哪些文本、`content-desc`、大致纵向位置、哪些是按钮。写成一张临时表。
4. **验证点击**：`Tap-UiText '^目标文案$'` 之后立刻读屏，确认页面变了。**没变就是点击被过滤或选错了节点**。

> 探索期一律用 `adb shell input tap`（即 `Tap-Ui` / `Tap-UiText`），不要用 AutoJs6 的 `click()/gesture()`——小程序会过滤合成手势。

---

## 阶段 C：成稿（五步法）

1. 锁定入口特征 → `Wait-UiText '^入口锚点$'`
2. 定位用「文案 + 纵向区间」双条件 → `Find-UiNode '^确定$' -Doc $d -MinY ... -MaxY ...`（或 `-Last` / `-ResourceId`）
3. 每步点击后**必须**校验下一步特征，等不到就 `Save-UiDump` 保留现场（XML + 截图）并回退/中止
4. 设明确停止条件（涉及钱：停在支付页之前或支付页本身，严禁自动输入密码/生物识别）
5. 坐标全部实时从无障碍树取，滚动用 `Swipe-UiDirection` / `Scroll-ToText`，不硬编码像素坐标

骨架参考 [examples/popmart-order.ps1](./examples/popmart-order.ps1)（含随机选择、规格弹窗、失败 dump、支付页判定）。

---

## 决策表

| 情况 | 做法 |
|---|---|
| 无障碍点击无效 | 改用 `Tap-Ui` / `Tap-UiText`（底层 `adb shell input tap`，系统级注入） |
| 同名控件 | `-MinY/-MaxY` 或 `-Last` |
| 纯图标无文本 | `adb-ui.ps1` 已自动读 `content-desc`；也可用 `-ResourceId`、相邻文本推算或 `Save-Screenshot` |
| 需要滚动 | `Swipe-UiDirection Up` 或 `Scroll-ToText '^目标$'`（按屏幕比例，不硬编码像素） |
| 文本 / 中文输入 | 纯 ASCII 用 `Input-UiText`；中文/特殊字符用 `mcp-client.ps1 -Tool script_run` 写剪贴板（`setClip`）+ `Press-Key 279` 粘贴，或 AutoJs6 `setText()` |
| 读屏空 / `could not get idle state` | 息屏/动画/与 AutoJs6 无障碍冲突：`Set-StayAwake usb` + `Get-Ui -Compressed` 重试 |
| 支付/密码类弹层读不到 | 用 **Activity 名**判定（`Get-TopActivity`，微信支付 = `WxaLiteAppTransparentLiteUI`） |
| 需要手机端执行 | `pwsh -File "$SkillDir\scripts\mcp-client.ps1" -Tool script_run -ToolArgs '{"source":"..."}'` |

---

## 交付物

```text
装机验收表（哪些权限 ✓ / ✗）
脚本 + 一次成功运行日志 + 录屏（如需）+ 停止条件一句话
```

## 高频坑（完整 15 条见 [docs/pitfalls.md](./docs/pitfalls.md)）

1. AutoJs6 `click/press/gesture` 在微信小程序内全部失效
2. AutoJs6 `textMatches()` 是整串匹配，正则两端要补 `.*`
3. 微信支付弹层无障碍读不到，只能靠 Activity
4. Clash/mihomo 开 TUN 时 TCP 探测假阳性（`adb forward` 本身也会让纯 TCP 探测假阳性）
5. `adb forward` 会被 `adb kill-server` 清空
6. `screenrecord` 上限 180s，提前结束要 `pkill -INT` 否则缺 `moov`
7. `adb shell input text` 不支持中文与特殊字符，中文输入走剪贴板粘贴或 AutoJs6 `setText()`
8. `uiautomator dump` 与 AutoJs6 无障碍服务同时高频运行会抢占冲突，可加 `-Compressed` 缓解
