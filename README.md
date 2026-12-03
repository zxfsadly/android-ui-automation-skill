# Android UI 自动化技能（adb + AutoJs6 MCP）

**手机插上电脑、开好 USB 调试，剩下的交给脚本**：装 AutoJs6 → 批量授予权限 → 打开无障碍等服务 → 装上 MCP 插件 → 然后就能让 AI 读屏、点按、录屏，并针对任意 App / 微信小程序现场写脚本。

核心结论先说：**微信小程序会过滤无障碍注入的手势**（AutoJs6 的 `click()/press()/gesture()` 全部无效），所以驱动放在 PC 端，用 `adb shell input tap`（系统级注入）+ `uiautomator dump`（读屏）来做。

---

## 一条命令装机

```powershell
# 手机：开发者选项 → USB 调试 打开，插线，弹窗点「允许」
pwsh -File .\scripts\bootstrap.ps1
```

它会：

| 步骤 | 内容 |
|---|---|
| 1 | 查 GitHub 最新 Release，按设备 ABI 选 APK，`adb install -r -g` 装 AutoJs6（+ MCP Server 插件） |
| 2 | 批量授予 9 项权限 + `WRITE_SECURE_SETTINGS`，开无障碍、通知监听、指针位置、电池白名单 |
| 3 | `adb forward tcp:9637 tcp:9637` 并探测连通性 |
| 4 | 打印「还差哪两步」（插件中心启用 + 抽屉开关 + 取令牌） |

分步执行 / 只校验：

```powershell
pwsh -File .\scripts\install-autojs6.ps1 -WithMcpPlugin
pwsh -File .\scripts\setup-autojs6.ps1              # 授予 + 输出通过表
pwsh -File .\scripts\setup-autojs6.ps1 -VerifyOnly  # 只查不改
```

---

## 目录

```
.
├── SKILL.md                      # 技能定义（AI 代理入口）
├── scripts/
│   ├── bootstrap.ps1             # 一键装机（装 App + 授权限 + 转发）
│   ├── install-autojs6.ps1       # 从 GitHub Releases 下载安装 AutoJs6 / MCP 插件
│   ├── setup-autojs6.ps1         # 批量授予权限、开无障碍等（含校验表格）
│   ├── adb-ui.ps1                # 通用 UI 驱动库（读屏/查找/点击/等待/录屏）
│   └── mcp-client.ps1            # AutoJs6 MCP 客户端（令牌走参数或环境变量）
├── examples/
│   ├── popmart-order.ps1         # 完整案例：随机挑商品 → 下单 → 停在支付页
│   └── autojs6-template.js       # 手机端 AutoJs6 脚本模板
└── docs/
    ├── checklists.md             # 三张清单 → adb 命令对照（含「必须手动」项）
    └── pitfalls.md               # 12 条实战踩坑
```

---

## 装好之后：让 AI 写脚本

```powershell
. .\scripts\adb-ui.ps1
Initialize-AdbUi                    # 自动选设备 + 读屏幕尺寸

Get-Ui | Show-UiText                # 读屏：这屏有哪些文本、在什么位置
Find-UiNode -Pattern '^立即购买$'    # 定位控件
Tap-UiText '^立即购买$'              # 点击（走 adb input tap）
Wait-UiText -Pattern '^确认订单$' -TimeoutSec 15
```

写新脚本按 **五步法**（SKILL.md 阶段 C）：

1. 锁定该界面**独有**的锚点文案
2. 读屏摸底，记录文本与位置
3. 用「文案 + 纵向区间」双条件定位
4. 每步点击后校验下一步特征，失败就 dump 现场
5. 设明确停止条件；坐标全部实时取，不硬编码

跑现成案例：

```powershell
pwsh -File .\examples\popmart-order.ps1 -Record            # 带录屏
pwsh -File .\examples\popmart-order.ps1 -StopAt confirm    # 停在确认订单页
```

---

## 权限清单的脚本化

`docs/checklists.md` 把 AutoJs6 的「权限授予清单」「功能开启清单」「MCP 插件安装」逐项翻成 adb 命令，并标出哪些必须手动（浮动按钮、远程连接、MIUI 后台弹出界面等）。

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
