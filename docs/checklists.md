# AutoJs6 装机与权限清单 → adb 命令对照

将 AutoJs6 的「权限申请向导」「主页抽屉功能」「MCP 插件配置」以及「国产 ROM 开发者选项」逐项整理为「能否脚本化」及对应 adb 命令。`scripts/setup-autojs6.ps1` 已自动覆盖所有可脚本化项，并按设备 SDK 版本自适应校验。

---

## 零、手机端前置（国产机型 USB 调试开关）

插线并允许 USB 调试授权弹窗之外，常见国产 ROM 需在「开发者选项」额外开启以下开关，否则 `adb install` / `pm grant` / `input tap` 会被拦截：

| 品牌 / 系统 | 需开启的选项 | 不开的典型报错 |
|---|---|---|
| 小米 / 红米（MIUI / HyperOS） | **USB 调试（安全设置）** + **USB 安装** | `INSTALL_FAILED_USER_RESTRICTED`、`input tap` 无响应、`SecurityException` |
| OPPO / 一加 / 真我（ColorOS） | **禁止权限监控** | `pm grant` / `appops set` 报 `SecurityException` |
| vivo / iQOO（OriginOS） | **USB 模拟点击** | `input tap` 无响应 |
| 华为 / 荣耀（HarmonyOS / MagicOS） | **仅充电模式下允许 ADB 调试** | 仅充电模式无法识别设备 |

> 长时间跑脚本建议同时防息屏锁屏：`adb shell svc power stayon usb`（插 USB 时保持亮屏；恢复：`adb shell svc power stayon false`）。

---

## 一、权限授予清单（AutoJs6「权限申请向导」）

App 内向导通常显示 9 项基础权限；第 10 项（修改安全设置）在 App 内标注需 Root/Shizuku，但实际通过 PC 端 adb 即可免 root 授予；Android 13+ 侧载还涉及第 11 项受限设置。

| # | 权限 | adb 命令 | 适用版本 | 自动 |
|---|---|---|---|---|
| 1 | 发布通知权限 | `pm grant <pkg> android.permission.POST_NOTIFICATIONS` | Android 13+ (SDK 33+) | ✅ |
| 2 | 通知读取权限 | `cmd notification allow_listener <pkg>/<NLS>`（Android < 10 回退 `settings put secure enabled_notification_listeners`） | 全版本 | ✅ |
| 3 | 本地网络权限 | `pm grant <pkg> android.permission.ACCESS_LOCAL_NETWORK` | Android 16+ (SDK 36+) | ✅ |
| 4 | 所有文件管理权限 | `appops set <pkg> MANAGE_EXTERNAL_STORAGE allow` + `appops set --uid <pkg> MANAGE_EXTERNAL_STORAGE allow` | Android 11+ (SDK 30+) | ✅ |
| 5 | 查看使用情况权限 | `appops set <pkg> GET_USAGE_STATS allow` | 全版本 | ✅ |
| 6 | 忽略电池优化 | `dumpsys deviceidle whitelist +<pkg>` | 全版本 | ✅ |
| 7 | 显示在其他应用上层 | `appops set <pkg> SYSTEM_ALERT_WINDOW allow` | 全版本 | ✅ |
| 8 | 后台运行 / 后台弹出界面 | `appops set <pkg> RUN_IN_BACKGROUND allow`；MIUI/HyperOS 额外尝试 `cmd appops set <pkg> 10021 allow` | 全版本 | ⚠️ |
| 9 | 修改系统设置 | `appops set <pkg> WRITE_SETTINGS allow` | 全版本 | ✅ |
| 10 | 修改安全设置 | `pm grant <pkg> android.permission.WRITE_SECURE_SETTINGS`（**不需要 root**，adb 可授） | 全版本 | ✅ |
| 11 | 允许受限设置 | `appops set <pkg> ACCESS_RESTRICTED_SETTINGS allow`（解除侧载对无障碍/通知监听的禁用） | Android 13+ (SDK 33+) | ✅ |

其中：
- `<pkg>` = `org.autojs.autojs6`
- `<NLS>` = `org.autojs.autojs.core.notification.NotificationListenerService`

> 第 10 项是免 root 方案的关键：`WRITE_SECURE_SETTINGS` 属于 `signature|privileged|development`，adb 可以直接授予。授了它，AutoJs6 才能自己开关无障碍与系统设置。

---

## 二、功能开启清单（AutoJs6 主页抽屉）

| 分区 | 项目 | 对应操作 | 自动 |
|---|---|---|---|
| 服务 | 无障碍服务 | `settings put secure enabled_accessibility_services <追加>` + `settings put secure accessibility_enabled 1` | ✅ |
| 服务 | 前台服务 | App 自动常驻通知，无需设置 | — |
| 工具 | 浮动按钮 | App 内私有开关（抽屉里打开） | ❌ 手动 / 用 adb-ui 点按 |
| 工具 | 指针位置 | 可选：`setup-autojs6.ps1 -EnablePointerLocation`（`settings put system pointer_location 1`，默认关闭以免污染录屏） | ✅ 可选 |
| 工具 | 终端 | 需装 `3-Shell Terminal` 插件 | ⚠️ 按需 |
| 远程连接 | 客户端模式 / 服务端模式 | App 内开关；服务端模式监听 7347，给 VS Code 扩展用 | ❌ 手动 |
| 服务 | **MCP 服务器** | 装 MCP Server 插件 → 插件中心启用 → 抽屉里打开开关 | ⚠️ 见下 |
| 权限 | 权限项同清单 1 | 见上表 | ✅ |

---

## 三、MCP 插件安装

1. 装 APK：`pwsh -File .\scripts\install-autojs6.ps1 -WithMcpPlugin`（自动拉 `AutoJs6-Plugin-Mcp-Server` 最新 Release；也可 `-McpApkPath` 离线安装）
2. 在 AutoJs6 **插件中心**里启用它（Android 17+ 首次启用需授予「附近的设备」/ 本地网络权限）
3. 打开抽屉里的「MCP 服务器」开关
4. 取令牌：插件 **设置 → 访问令牌 → 显示 / 复制**
5. USB 方式连接与测试：

```powershell
adb forward tcp:9637 tcp:9637
$env:AUTOJS6_MCP_TOKEN = '<token>'
pwsh -File .\scripts\mcp-client.ps1 -Tool device_ping
pwsh -File .\scripts\mcp-client.ps1 -Tool script_run -ToolArgs '{"source":"toast(\"ok\")"}'
```

> 令牌存在 Android Keystore 里（AES-GCM 封装、私有且不备份），设置页只显示末 4 位，完整令牌对话框禁截屏。
> 想走局域网：插件设置里开「允许局域网连接」，再让 PC 与手机同网段访问 `http://<手机IP>:9637/mcp`。

---

## 四、必须手动（adb 写不进去的）

| 项目 | 原因 |
|---|---|
| 浮动按钮 | AutoJs6 私有 SharedPreferences，非系统设置 |
| 远程连接（客户端/服务端模式） | 同上 |
| 部分 MIUI/HyperOS「后台弹出界面」 | 小米私有权限，部分版本 `cmd appops set <pkg> 10021 allow` 会被系统忽略，需进「应用信息 → 其他权限」手动开 |
| 首次无障碍授权确认 | 部分国产 ROM 即使写入 settings 也会弹二次确认 |
| MCP 插件「启用」与「MCP 服务器」开关 | 属于 App 内状态（可用 `adb-ui.ps1` 读屏定位后半自动点按） |

---

## 五、一次性验收

```powershell
pwsh -File .\scripts\setup-autojs6.ps1 -VerifyOnly
adb shell dumpsys package org.autojs.autojs6 | Select-String 'granted=true'
```
