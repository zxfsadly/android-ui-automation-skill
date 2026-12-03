# Android 小程序自动化技能（adb + AutoJs6 MCP）

一套可直接复用的方法论 + 工具库，用来把「手机上重复点按的流程」变成脚本：
读屏 → 找控件 → 注入点击 → 校验结果 → 录屏。

最初用于微信小程序里的下单流程，但**核心能力是通用的**：任何能在无障碍树里读到文本的 Android 界面都能驱动。

---

## 为什么是这套方案

| 方案 | 结论 |
|---|---|
| AutoJs6 `click()/press()/gesture()` | ❌ 微信小程序会过滤无障碍注入的手势，点了没反应 |
| AutoJs6 `text().click()` | ❌ 小程序 WebView 里节点普遍 `clickable=false`，无障碍 ACTION_CLICK 无效 |
| **`adb shell input tap`** | ✅ 系统级注入，小程序接受 |
| `uiautomator dump` 读屏 | ✅ 比 AutoJs6/MCP 的 ui_dump 信息更全（含 `content-desc`） |

所以：**驱动放在 PC，用 adb 注入 + uiautomator 读屏**；AutoJs6 MCP 用于需要「手机端执行」的场景（跑脚本、截图、拿设备信息）。

---

## 目录

```
.
├── SKILL.md                     # 技能定义（给 AI 代理读的）
├── scripts/
│   ├── adb-ui.ps1               # 通用 UI 驱动库（读屏/查找/点击/等待）
│   └── mcp-client.ps1           # AutoJs6 MCP 客户端
├── examples/
│   ├── popmart-order.ps1        # 完整案例：随机挑商品 → 下单 → 停在支付页
│   └── autojs6-template.js      # 手机端 AutoJs6 脚本模板
└── docs/
    └── pitfalls.md              # 踩坑清单（强烈建议先看）
```

---

## 快速开始

```powershell
# 0. 准备
adb devices                       # 确认设备在线（USB 调试已授权）

# 1. 载入工具库
. .\scripts\adb-ui.ps1
Initialize-AdbUi                  # 自动选第一台设备，读屏幕尺寸

# 2. 读屏
Get-Ui | Show-UiText              # 打印当前界面所有文本
Find-UiNode -Pattern '^立即购买$'  # 定位控件（返回 text/x/y）

# 3. 点击
Tap-UiText '^立即购买$'
Tap-UiText '^确定$' -MinY 1300    # 限定屏幕下半部，避开同名控件

# 4. 等待
Wait-UiText -Pattern '^确认订单$' -TimeoutSec 15
```

跑现成案例：

```powershell
pwsh -File .\examples\popmart-order.ps1 -Record      # 带录屏
pwsh -File .\examples\popmart-order.ps1 -StopAt confirm   # 停在确认订单页，不提交
```

---

## 写自己的脚本：五步法

1. **锁定入口特征**：找一段**该界面独有**的文案作为判定锚点（例：小程序底部导航的「在线抽盒」）。别用「泡泡玛特」这种到处都有的词——搜索结果页、聊天记录都会命中。
2. **读屏摸底**：`Get-Ui | Show-UiText` 看清每屏有哪些文本、在什么位置。位置比控件 id 可靠（小程序 WebView 基本没有 id）。
3. **用位置 + 文案双条件定位**：`Find-UiNode -Pattern '^确定$' -MinY 1300`，避免命中页面上同名的隐藏节点。
4. **每一步都校验**：点完必须等一个「下一步才有的特征」，等不到就重试/退出，不要盲目连点。
5. **设置停止条件**：涉及钱的流程，明确「停在哪一页」，并给出可识别的信号（见 pitfalls 里的支付页判定）。

---

## 安全边界

- 只操作自己的账号与设备。
- 涉及支付的流程，脚本应**停在支付页之前或支付页本身**，不代替人输入密码/指纹。
- 录屏文件可能包含个人信息（地址、手机号），分享前先检查。

---

## License

MIT
