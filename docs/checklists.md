# 三张清单 → adb 命令对照

从三张截图整理，逐项给出「能不能脚本化」以及对应命令。`setup-autojs6.ps1` 已实现能自动化的部分。

---

## 一、权限授予清单（AutoJs6「权限申请向导」）

App 内显示 `授予(9)`，即 9 项可在向导里一键申请；第 10 项需要 Root/Shizuku。

| # | 权限 | adb 命令 | 自动 |
|---|---|---|---|
| 1 | 发布通知权限 | `pm grant <pkg> android.permission.POST_NOTIFICATIONS` | ✅ |
| 2 | 通知读取权限 | `cmd notification allow_listener <pkg>/<NLS>` 或 `settings put secure enabled_notification_listeners` | ✅ |
| 3 | 本地网络权限 | `pm grant <pkg> android.permission.ACCESS_LOCAL_NETWORK`（Android 16+） | ✅ |
| 4 | 所有文件管理权限 | `appops set <pkg> MANAGE_EXTERNAL_STORAGE allow` | ✅ |
| 5 | 查看使用情况权限 | `appops set <pkg> GET_USAGE_STATS allow` | ✅ |
| 6 | 忽略电池优化 | `dumpsys deviceidle whitelist +<pkg>` | ✅ |
| 7 | 显示在其他应用上层 | `appops set <pkg> SYSTEM_ALERT_WINDOW allow` | ✅ |
| 8 | 后台弹出界面 | `appops set <pkg> RUN_IN_BACKGROUND allow`；MIUI/HyperOS 另有私有 `MIUIOP(...)` 开关 | ⚠️ |
| 9 | 修改系统设置 | `appops set <pkg> WRITE_SETTINGS allow` | ✅ |
| 10 | 修改安全设置 | `pm grant <pkg> android.permission.WRITE_SECURE_SETTINGS`（**不需要 root**，adb 可授） | ✅ |

其中：
- `<pkg>` = `org.autojs.autojs6`
- `<NLS>` = `org.autojs.autojs.core.notification.NotificationListenerService`

> 第 10 项是 Shizuku 免 root 方案的关键：`WRITE_SECURE_SETTINGS` 属于 `signature|privileged|development`，adb 可以授予。授了它，AutoJs6 才能自己开关无障碍/系统设置。

---

## 二、功能开启清单（AutoJs6 主页抽屉）

| 分区 | 项目 | 对应操作 | 自动 |
|---|---|---|---|
| 服务 | 无障碍服务 | `settings put secure enabled_accessibility_services <追加>` + `accessibility_enabled 1` | ✅ |
| 服务 | 前台服务 | App 自动常驻通知，无需设置 | — |
| 工具 | 浮动按钮 | App 内开关（抽屉里打开） | ❌ 手动 / 用 adb-ui 点按 |
| 工具 | 指针位置 | `settings put system pointer_location 1` | ✅ |
| 工具 | 终端 | 需装 `3-Shell Terminal` 插件 | ⚠️ 按需 |
| 远程连接 | 客户端模式 / 服务端模式 | App 内开关；服务端模式监听 7347，给 VS Code 扩展用 | ❌ 手动 |
| 服务 | **MCP 服务器** | 装 MCP Server 插件 → 抽屉里打开开关 | ⚠️ 见下 |
| 权限 | 9 项同清单 1 | 见上表 | ✅ |

---

## 三、MCP 插件安装

1. 装 APK：`install-autojs6.ps1 -WithMcpPlugin`（自动拉 `AutoJs6-Plugin-Mcp-Server` 最新 Release）
2. 在 AutoJs6 **插件中心**里启用它（首次启用 Android 17 需先给「附近的设备」权限）
3. 打开抽屉里的「MCP 服务器」开关
4. 取令牌：插件 **设置 → 访问令牌 → 显示 / 复制**
5. USB 方式连接：

```powershell
adb forward tcp:9637 tcp:9637
$env:AUTOJS6_MCP_TOKEN = '<token>'
pwsh -File .\scripts\mcp-client.ps1 -Tool device_ping
```

> 令牌存在 Android Keystore 里（AES-GCM 封装、私有且不备份），设置页只显示末 4 位，完整令牌对话框禁截屏。
> 想走局域网：插件设置里开「允许局域网连接」，再让 PC 与手机同网段访问 `http://<手机IP>:9637/mcp`。

---

## 必须手动（adb 写不进去的）

| 项目 | 原因 |
|---|---|
| 浮动按钮 | AutoJs6 私有 SharedPreferences，非系统设置 |
| 远程连接（客户端/服务端模式） | 同上 |
| MIUI「后台弹出界面」 | 小米私有权限，`MIUIOP` 编号随 ROM 变化 |
| 首次无障碍授权确认 | 部分 ROM 即使写入 settings 也会弹二次确认 |
| MCP 插件「启用」与配对确认 | 需要点击 App 界面（可用 `adb-ui.ps1` 自动点按，但要先读屏定位） |

这些项可以用 `scripts/adb-ui.ps1` 半自动完成：读屏找到对应开关 → `input tap`。

---

## 一次性验收

```powershell
pwsh -File .\scripts\setup-autojs6.ps1 -VerifyOnly     # 只查不改，输出通过/未通过表格
adb shell dumpsys package org.autojs.autojs6 | findstr granted=true
```
