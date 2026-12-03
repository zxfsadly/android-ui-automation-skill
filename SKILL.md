---
name: android-ui-automation
description: 手机插上电脑并开启 USB 调试后，自动装好 AutoJs6（含 MCP 插件）、批量授予权限、打开无障碍等服务，再通过 adb 注入点击 + uiautomator 读屏驱动任意 App / 微信小程序界面，并据此为具体 App 现场开发可复用的自动化脚本。适用于下单、签到、领券、表单填写、批量点按等真实设备操作，尤其是 App 会过滤无障碍手势注入的情况。
---

# Android UI 自动化（装机 → 读屏 → 驱动 → 成稿）

## 何时用

- 用户要把手机上的重复点按流程变成脚本（下单、签到、领券、填表、批量操作）。
- 目标在 **App 或微信/支付宝小程序**里，必须读屏找控件再点击。
- 试过 AutoJs6 / Appium / 无障碍点击但**点了没反应**（合成手势被过滤）。
- 需要一边跑一边**录屏**留证。

不适用：能直接调接口的（优先走接口）；需要 root 的系统级操作。

---

## 阶段 A：装机（0 → 1，全自动）

用户只做两件事：**插 USB**、**手机弹窗点「允许 USB 调试」**（小米/红米还要开「USB 调试（安全设置）」）。其余交给脚本：

```powershell
pwsh -File .\scripts\bootstrap.ps1
```

它依次做：

1. `install-autojs6.ps1` —— 查 GitHub 最新 Release，按设备 ABI 选 APK，`adb install -r -g`，顺带装 MCP Server 插件
2. `setup-autojs6.ps1` —— 批量授予权限 + 打开服务（见 docs/checklists.md 对照表）
3. `adb forward tcp:9637 tcp:9637` + 连通性探测
4. 输出「还差哪两步」的提示

单独跑：

```powershell
pwsh -File .\scripts\install-autojs6.ps1 -WithMcpPlugin
pwsh -File .\scripts\setup-autojs6.ps1            # 授予 + 校验表格
pwsh -File .\scripts\setup-autojs6.ps1 -VerifyOnly # 只查不改
```

**装完必须确认的 9+1 项**（截图清单的脚本化版本）在 `docs/checklists.md`。其中 `WRITE_SECURE_SETTINGS` 是关键——它让 AutoJs6 能自己开关无障碍，不需要 root。

---

## 阶段 B：摸清界面（每次新目标都要做）

1. **读屏**
   ```powershell
   . .\scripts\adb-ui.ps1; Initialize-AdbUi
   Get-Ui | Show-UiText
   ```
2. **选锚点**：挑该界面**独有**的文案。反例：「泡泡玛特」在微信搜索结果页、聊天、公众号里都有；正例：小程序底部导航的「在线抽盒」。
3. **记录结构**：每屏有哪些文本、大致纵向位置、哪些是按钮。写成一张临时表。
4. **验证点击**：`Tap-UiText '^目标文案$'` 之后立刻读屏，确认页面变了。**没变就是点击被过滤或选错了节点**。

> 探索期一律用 `adb shell input tap`，不要用 AutoJs6 的 `click()/gesture()`——小程序会过滤合成手势。

---

## 阶段 C：成稿（五步法）

1. 锁定入口特征 → `Wait-UiText`
2. 定位用「文案 + 纵向区间」双条件 → `Find-UiNode -MinY/-MaxY`
3. 每步点击后**必须**校验下一步特征，等不到就回退并 dump 现场
4. 设明确停止条件（涉及钱：停在支付页之前或支付页本身）
5. 坐标全部实时从无障碍树取，不硬编码

骨架参考 `examples/popmart-order.ps1`（含随机选择、规格弹窗、支付页判定）。

---

## 决策表

| 情况 | 做法 |
|---|---|
| 无障碍点击无效 | 改 `adb shell input tap x y`（系统级注入） |
| 同名控件 | `-MinY/-MaxY` 或 `-Last` |
| 纯图标无文本 | 用相邻文本推算坐标，或 `content-desc` |
| 需要滚动 | `adb shell input swipe x1 y1 x2 y2 300` |
| 读屏空 / `could not get idle state` | 息屏或动画中：`input keyevent KEYCODE_WAKEUP` + 重试 |
| 支付/密码类弹层读不到 | 用 **Activity 名**判定（微信支付 = `WxaLiteAppTransparentLiteUI`） |
| 需要手机端执行 | `scripts/mcp-client.ps1 -Tool script_run` |

---

## 交付物

```
装机结果表（哪些权限 ✓ / ✗）
脚本 + 一次成功运行日志 + 录屏 + 停止条件一句话
```

## 坑（详见 docs/pitfalls.md）

1. AutoJs6 `click/press/gesture` 在微信小程序内全部失效
2. AutoJs6 `textMatches()` 是整串匹配，正则两端要补 `.*`
3. 微信支付弹层无障碍读不到，只能靠 Activity
4. Clash/mihomo 开 TUN 时所有 TCP 探测假阳性
5. `adb forward` 会被 `adb kill-server` 清空
6. `screenrecord` 上限 180s，提前结束要 `pkill -INT` 否则没有 moov
