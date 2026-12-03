# 踩坑清单

这些都是实际调试中撞出来的，按「会浪费你最多时间」排序。

---

## 1. AutoJs6 的无障碍手势在微信小程序里全部失效

**现象**：`click(x,y)`、`press(x,y,duration)`、`gesture(...)` 都返回成功，界面纹丝不动；`text("立即购买").click()` 也无效，因为 WebView 里的节点普遍 `clickable=false`。

**原因**：小程序（微信 XWeb）过滤合成触摸事件。

**解法**：改用 `adb shell input tap x y`（系统级注入，小程序接受）。

```powershell
adb shell input tap 950 2488
```

所以自动化脚本放在 **PC 端**跑，手机端 AutoJs6 只用来做「读设备信息 / 剪贴板输入辅助 / 执行纯逻辑脚本」。

---

## 2. AutoJs6 的 `textMatches()` 是整串匹配

**现象**：`textMatches(/[¥￥]\s*\d/).find()` 在明明有 `¥129` 的页面上返回空。

**原因**：AutoJs6/Auto.js 的 `textMatches` 等价于 Java `String.matches()`，要求**整个字符串**匹配。

**解法**：正则两端补 `.*`。

```javascript
// ❌ 匹配不到 "¥129"
textMatches(/[¥￥]\s*\d/)
// ✅
textMatches(/^[¥￥]\s*\d+(?:\.\d+)?.*$/)
```

`textContains()` 是子串匹配，不受影响。

---

## 3. 微信支付弹层无障碍读不到

**现象**：走到支付页后 `uiautomator dump` 返回空，找不到任何文本。

**原因**：支付是原生覆盖层，`topResumedActivity` 变成
`com.tencent.mm/.plugin.lite.ui.WxaLiteAppTransparentLiteUI`，内容不暴露给无障碍。

**解法**：用 **Activity 名**做停止信号，不要指望读屏。

```powershell
adb shell dumpsys activity activities | Select-String 'topResumedActivity|mResumedActivity'
```

---

## 4. 判定锚点必须「该界面独有」

**现象**：脚本以为进了小程序，其实还在微信搜索结果页，然后开始乱点。

**原因**：用「泡泡玛特」当锚点——搜索结果页、聊天记录、公众号文章里都有；甚至连价格 `¥129` 都撞车。

**解法**：选只在目标界面出现的文案。本例用小程序底部导航的 **`在线抽盒`**（微信任何其它页面都不会有）。

```powershell
Test-UiText -Doc $d -Pattern '^在线抽盒$'
```

---

## 5. `uiautomator dump` 失败 / 返回空

**三个常见原因**：

| 现象 | 原因 | 处理 |
|---|---|---|
| `ERROR: could not get idle state` | 页面在持续动画/加载，或与无障碍服务冲突 | 改用 `Get-Ui -Compressed` 或等 1~2 秒重试 |
| 返回空 XML | 屏幕已息屏（`mWakefulness=Dozing`） | `adb shell input keyevent KEYCODE_WAKEUP`；更推荐 `Set-StayAwake usb` |
| 一直空 | 目标是安全窗口（支付、密码键盘） | 改判 Activity（`Get-TopActivity`） |

`scripts/adb-ui.ps1` 的 `Get-Ui` 已内置重试、UTF-8 安全读取与唤醒。

---

## 6. adb 传输层半挂

**现象**：`adb devices` 正常、`adb forward --list` 正常，但 `adb shell` 永远不返回。

**解法**：

```powershell
adb kill-server
adb start-server
adb -s <serial> forward tcp:9637 tcp:9637   # 转发会被清空，必须重建
```

**推论**：任何依赖 `adb forward` 的工具（含 AutoJs6 MCP over USB）在 adb 重启后都会 `ECONNREFUSED`，要重建转发。

---

## 7. 代理 TUN 与 `adb forward` 会让纯 TCP 探测假阳性

**现象**：
1. 开着 Clash/mihomo 的 TUN 模式时，`Test-NetConnection` 对任意 IP:Port 都返回 `True`（本地先完成 TCP 握手，源地址常为 `198.18.x.x`）。
2. 建立 `adb forward tcp:9637 tcp:9637` 后，**本机 adb 进程**会监听 9637 端口，`Test-NetConnection 127.0.0.1 9637` 即使手机端 MCP 没开也会返回 `True`。

**解法**：
- 测服务是否真通，必须发一次**实际应用层 HTTP 请求**并加 `-NoProxy`（`scripts/bootstrap.ps1` 和 `scripts/mcp-client.ps1` 均已默认使用 `-NoProxy`）。
- 测局域网 IP 前若开着 TUN，先关闭 TUN 或检查源地址是否为 `198.18.*`：

```powershell
# mihomo 外部控制器关闭 TUN
Invoke-WebRequest "http://127.0.0.1:9097/configs" -Method PATCH -NoProxy `
  -Headers @{Authorization="Bearer <secret>";'Content-Type'='application/json'} `
  -Body '{"tun":{"enable":false}}'
```

---

## 8. 同名控件

**现象**：`Find-UiNode '^确定$'` 点到了屏幕外的隐藏节点。

**解法**：加纵向区间，或取最后一个（`Find-UiNode` 与 `Tap-UiText` 均支持 `-MinY/-MaxY` 和 `-Last`）。

```powershell
Find-UiNode -Doc $d -Pattern '^确定$' -MinY ([int]($SC.h * 0.5))
Tap-UiText  -Doc $d -Pattern '^确定$' -Last
```

---

## 9. 规格弹窗里原地打转

**现象**：循环里每次读到「选择规格」就再点一次规格芯片，永远不点「确定」。

**原因**：选完规格弹窗**不会关闭**，页面特征不变，循环继续命中同一条件；或者点完规格没重新读屏，拿旧坐标去点「确定」。

**解法**：状态位 + 点完规格后**重新读屏**再点「确定」。

```powershell
if (-not $pickedSpec) {
    if (Tap-UiText -Doc $d -Pattern '^单个') {
        $pickedSpec = $true
        Start-Sleep -Milliseconds 700
        $d = Get-Ui -Retry 1
        if (-not $d) { continue }
    }
}
if (Tap-UiText -Doc $d -Pattern '^确定$' -MinY ([int]($SC.h * 0.5)) -Last) {
    Start-Sleep 2; continue
}
```

---

## 10. `screenrecord` 限制

- `--time-limit` 上限 **180 秒**，长流程要分段录；且不要在长时间等待入口之前就开录屏，避免预算提前耗尽。
- 提前结束用 `adb shell pkill -INT screenrecord`，否则文件可能没有 `moov` 索引（播放器打不开）。
- `scripts/adb-ui.ps1` 的 `Stop-Recording` 已内置 `ftyp` + `moov` 校验并在拉回后自动清理手机端临时 mp4。

---

## 11. 别把流程退过头

连续 `input keyevent 4`（返回）很容易从小程序一路退出微信、甚至切到别的 App。
返回前先确认当前界面特征，用「目标特征出现就停」的循环，而不是固定按 N 次。

---

## 12. 隐私

- 录屏与 `Save-UiDump` 截图里会出现**收货人姓名、手机号、地址**。分享/上传前必须检查。
- 脚本里不要硬编码设备序列号、令牌、个人路径；用参数 + 环境变量。

---

## 13. `adb shell input text` 不支持中文与特殊字符

**现象**：用 `adb shell input text "泡泡玛特"` 输入框毫无反应，或者空格与符号被截断。

**原因**：Android 原生 `input text` 只接受 ASCII 键值事件，非 ASCII 字符（中文、emoji）会被直接丢弃；空格需要转成 `%s`。

**解法**：
- 纯英文/数字/ASCII：直接用 `Input-UiText`（已自动转义空格与 shell 特殊字符）。
- 中文/表单填写：先点击输入框聚焦，再通过 AutoJs6 MCP 写剪贴板后粘贴，或直接用 AutoJs6 `setText()`：

```powershell
# 1) 手机端写入剪贴板
pwsh -File .\scripts\mcp-client.ps1 -Tool script_run -ToolArgs '{"source":"setClip(\"泡泡玛特\")"}'
# 2) PC 端注入系统粘贴键（KEYCODE_PASTE = 279）
Press-Key 279
```

（若不装 AutoJs6，也可在手机端装 ADBKeyboard 并通过广播输入中文。）

---

## 14. `uiautomator dump` 与 AutoJs6 无障碍服务冲突

**现象**：装机阶段刚把 AutoJs6 无障碍打开，PC 端高频调用 `Get-Ui` 时频繁报 `ERROR: could not get idle state`，或者 AutoJs6 无障碍突然掉线。

**原因**：`uiautomator` 底层注册自己的 `UiAutomation` 连接，与常驻的 `AccessibilityService` 共享系统无障碍通道；如果手机端同时有脚本在高频监听或页面有持续动画，很容易超时或互相抢占。

**解法**：
- 读屏时尝试压缩模式：`Get-Ui -Compressed`；
- 不要在同一时间既在手机端跑 AutoJs6 高频轮询读屏，又在 PC 端轮询 `Get-Ui`；
- 纯 PC 端 `adb-ui.ps1` 驱动期间，若不需要 AutoJs6 读屏，可先停掉手机端常驻轮询脚本。

---

## 15. 锁屏密码、分辨率缩放与国产 ROM 限制

- **息屏锁屏**：`KEYCODE_WAKEUP` 只能点亮屏幕，解不了 PIN/指纹锁屏；运行前执行 `Set-StayAwake usb`（`adb shell svc power stayon usb`）防止自动息屏。
- **2K 切 1080P / 折叠屏**：`wm size` 会同时输出 `Physical size` 和 `Override size`，点击与读屏坐标一律以 `Override size` 为准（`Initialize-AdbUi` 已优先解析 `Override size`）。
- **国产 ROM 额外拦截**：
  - 小米/红米：除了「USB 调试（安全设置）」，还必须开「**USB 安装**」，否则 `adb install` 报 `INSTALL_FAILED_USER_RESTRICTED`；
  - OPPO/一加/真我：开发者选项需开「**禁止权限监控**」，否则 `pm grant` / `appops set` 报 `SecurityException`；
  - vivo/iQOO：需开「**USB 模拟点击**」；
  - Android 13+ 侧载：无障碍/通知监听灰掉时，需放行 `appops set <pkg> ACCESS_RESTRICTED_SETTINGS allow`（`setup-autojs6.ps1` 已自动处理）。
