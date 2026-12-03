---
name: android-ui-automation
description: 把 Android 手机上的重复点按流程做成脚本——通过 adb 注入点击 + uiautomator 读屏驱动任意 App/小程序界面，配合 AutoJs6 MCP 做设备侧执行与录屏。适用于微信小程序下单/签到/领券/表单填写等需要在真实设备上自动操作的场景，尤其是 App 会过滤无障碍手势注入的情况。
---

# Android UI 自动化（adb 驱动）

## 何时用这个技能

- 用户要在**真实手机**上自动化一段 UI 流程（点按、滑动、填表、下单、领券）。
- 目标是 **App 或微信/支付宝小程序**，需要读屏找控件再点击。
- 已经试过 AutoJs6 / Appium / 无障碍点击但**点了没反应**（合成手势被过滤）。
- 需要一边跑流程一边**录屏**留证。

不适用：纯 HTTP 接口能完成的（优先走接口）、需要 root 才能做的系统级操作。

## 前置检查（每次开工先做）

```powershell
adb devices                     # 必须有一台 device 状态
adb shell wm size               # 拿屏幕尺寸，后面算相对坐标
adb shell dumpsys window | findstr mCurrentFocus   # 当前前台是谁
```

三条都正常再往下；`adb shell` 卡住但 `adb devices` 正常 = adb 传输层半挂，`adb kill-server && adb start-server` 后重建 forward。

## 核心工作流

1. **读屏**：`Get-Ui` 拿 `uiautomator dump` 的 XML，`Show-UiText` 列出全部文本 + 坐标。
2. **选锚点**：挑一段该界面**独有**的文案做判定（避免同名误判）。
3. **定位**：`Find-UiNode -Pattern <正则> -MinY/-MaxY` 用「文案 + 纵向位置」双条件。
4. **点击**：`Tap-UiText`（内部走 `adb shell input tap`）。
5. **校验**：`Wait-UiText` 等下一步特征出现；等不到就回退，不要连点。
6. **收尾**：`Stop-Recording` 并 `adb pull` 视频。

## 关键决策表

| 情况 | 做法 |
|---|---|
| 无障碍点击无效 | 一律改 `adb shell input tap x y`（系统级注入） |
| 界面有同名控件 | 加 `-MinY/-MaxY` 或取 `-Last` |
| 目标控件无文本（纯图标） | 用相邻文本推算坐标，或 `content-desc` |
| 页面在 WebView 里滚动 | `adb shell input swipe x1 y1 x2 y2 300` |
| 读屏返回空 / `could not get idle state` | 息屏或页面在动画中：`input keyevent KEYCODE_WAKEUP`，等 2 秒重试 |
| 需要停止条件（支付/提交） | 优先用 **Activity 名**判定，其次用文案；支付类弹层通常读不到内容 |
| 需要设备侧执行 | AutoJs6 MCP：`scripts/mcp-client.ps1 -Tool script_run` |

## 输出要求

- 脚本必须**可重跑**：每一步带校验和超时，失败给出当前界面文本便于排查。
- 所有坐标从 `Get-Ui` 实时取，不硬编码绝对坐标（换机型即失效）。
- 涉及金额/提交的流程，明确 `-StopAt` 参数，默认停在最靠前的安全页。
- 日志每步一行，带时间戳，方便和录屏对齐。

## 交付物

```
脚本 + 一次成功运行的日志 + 录屏文件 + 一句话说明停止条件
```

## 常见坑（详见 docs/pitfalls.md）

1. AutoJs6 的 `click()/press()/gesture()` 在微信小程序内**全部无效** → 必须用 adb。
2. AutoJs6 的 `textMatches()` 是**整串匹配**，`/[¥￥]\s*\d/` 匹配不到 `¥129`。
3. 微信支付弹层 Activity = `WxaLiteAppTransparentLiteUI`，无障碍读不到，只能靠 Activity 判定。
4. Clash/mihomo 开 TUN 时**任何 TCP 连接都会假握手成功**，端口扫描结果全假。
5. `adb forward` 会被 `adb kill-server` 清空，重建后要重新转发。
6. `screenrecord --time-limit` 上限 180 秒，长流程要分段。
