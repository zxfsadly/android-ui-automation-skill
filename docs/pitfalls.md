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

所以自动化脚本放在 **PC 端**跑，手机端 AutoJs6 只用来做「读设备信息 / 截图 / 执行纯逻辑脚本」。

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
adb shell dumpsys activity activities | findstr topResumedActivity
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
| `ERROR: could not get idle state` | 页面在持续动画/加载 | 等 1~2 秒重试 |
| 返回空 XML | 屏幕已息屏（`mWakefulness=Dozing`） | `adb shell input keyevent KEYCODE_WAKEUP` |
| 一直空 | 目标是安全窗口（支付、密码键盘） | 改判 Activity |

`scripts/adb-ui.ps1` 的 `Get-Ui` 已内置重试 + 唤醒。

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

## 7. 代理 TUN 会让所有 TCP 探测变成假阳性

**现象**：`Test-NetConnection` 对任意 IP:Port 都返回 `True`；端口扫描「全段都开着」。

**原因**：Clash/mihomo 的 TUN 模式在本地先完成 TCP 握手再决定出站，源地址是 `198.18.x.x`。

**解法**：探测前关 TUN，或看到源地址是 `198.18.*` 就直接判定为不可信。

```powershell
# mihomo 外部控制器
Invoke-WebRequest "http://127.0.0.1:9097/configs" -Method PATCH `
  -Headers @{Authorization="Bearer <secret>";'Content-Type'='application/json'} `
  -Body '{"tun":{"enable":false}}'
```

另外注意：PowerShell 的 `Invoke-WebRequest` 会读 `HTTP_PROXY` 环境变量，测内网前先 `$env:HTTP_PROXY=''`。

---

## 8. 同名控件

**现象**：`Find-UiNode '^确定$'` 点到了屏幕外的隐藏节点。

**解法**：加纵向区间，或取最后一个。

```powershell
Find-UiNode -Doc $d -Pattern '^确定$' -MinY ([int]($SC.h*0.5))
Find-UiNode -Doc $d -Pattern '^确定$' -Last
```

---

## 9. 规格弹窗里原地打转

**现象**：循环里每次读到「选择规格」就再点一次规格芯片，永远不点「确定」。

**原因**：选完规格弹窗**不会关闭**，页面特征不变，循环继续命中同一条件。

**解法**：状态位 + 明确下一步。

```powershell
if (-not $pickedSpec) { Tap-UiText ... '^单个'; $pickedSpec = $true }
if (Tap-UiText ... '^确定$') { Start-Sleep 2; continue }
```

---

## 10. `screenrecord` 限制

- `--time-limit` 上限 **180 秒**，长流程要分段录。
- 提前结束用 `adb shell pkill -INT screenrecord`，否则文件可能没有 `moov` 索引（播放器打不开）。
- 拉回 PC 后校验文件头：

```powershell
$t = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes('run.mp4'))
$t -match 'ftyp' -and $t -match 'moov'
```

---

## 11. 别把流程退过头

连续 `input keyevent 4`（返回）很容易从小程序一路退出微信、甚至切到别的 App。
返回前先确认当前界面特征，用「目标特征出现就停」的循环，而不是固定按 N 次。

---

## 12. 隐私

- 录屏里会出现**收货人姓名、手机号、地址**。分享/上传前必须检查。
- 脚本里不要硬编码设备序列号、令牌、个人路径；用参数 + 环境变量。
