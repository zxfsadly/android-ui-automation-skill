# setup-autojs6.ps1 — 一键授予 AutoJs6 权限 + 打开各项开关（纯 adb，无需点屏幕）
#
# 覆盖「权限授予清单」「功能开启清单」两张截图里的全部可脚本化项目。
# 用法:
#   pwsh -File .\scripts\setup-autojs6.ps1
#   pwsh -File .\scripts\setup-autojs6.ps1 -Serial <serial> -VerifyOnly

param(
    [string]$Serial,
    [string]$AdbPath,
    [string]$Pkg = 'org.autojs.autojs6',
    [switch]$VerifyOnly
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

$PKG_MCP = 'io.github.supermonster003.autojs6.plugin.mcp.server'

function L($m)  { Write-Host ("[{0:HH:mm:ss}] {1}" -f (Get-Date), $m) }
function OK($m) { Write-Host ("[{0:HH:mm:ss}] ✓ {1}" -f (Get-Date), $m) -ForegroundColor Green }
function BAD($m){ Write-Host ("[{0:HH:mm:ss}] ✗ {1}" -f (Get-Date), $m) -ForegroundColor Red }
function WARN($m){ Write-Host ("[{0:HH:mm:ss}] ! {1}" -f (Get-Date), $m) -ForegroundColor Yellow }

function Resolve-Adb {
    if ($AdbPath) { return $AdbPath }
    $c = Get-Command adb -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    $cands = @()
    if ($env:ANDROID_HOME)     { $cands += (Join-Path $env:ANDROID_HOME 'platform-tools\adb.exe') }
    if ($env:ANDROID_SDK_ROOT) { $cands += (Join-Path $env:ANDROID_SDK_ROOT 'platform-tools\adb.exe') }
    if ($env:LOCALAPPDATA)     { $cands += (Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe') }
    $cands += 'C:\Android\platform-tools\adb.exe'
    foreach ($p in $cands) { if ($p -and (Test-Path $p)) { return $p } }
    throw "找不到 adb.exe"
}
$Adb = Resolve-Adb

if (-not $Serial) {
    $lines = (& $Adb devices) -split "`n" | Where-Object { $_ -match '\sdevice$' }
    if (-not $lines) { throw "没有在线设备" }
    $Serial = ($lines[0] -split '\s+')[0]
}
function Sh([string]$cmd) { (& $Adb -s $Serial shell $cmd 2>&1) -join "`n" }

L "设备: $Serial"

$sdkVer = 0
$s = Sh "getprop ro.build.version.sdk"
if ($s -match '(\d+)') { $sdkVer = [int]$Matches[1] }
$rom = (Sh "getprop ro.product.brand").Trim()
L "SDK=$sdkVer  brand=$rom"

$results = New-Object System.Collections.ArrayList
function Add-Result($item, $ok, $detail) {
    [void]$results.Add([pscustomobject]@{ 项目 = $item; 结果 = if ($ok) { '✓' } else { '✗' }; 说明 = $detail })
}

if (-not $VerifyOnly) {
    # ================= 1. 运行时权限 =================
    L "== 授予运行时权限 =="
    $perms = @(
        'android.permission.POST_NOTIFICATIONS',        # 发布通知权限
        'android.permission.WRITE_SECURE_SETTINGS',     # 修改安全设置（signature|privileged|development，adb 可授）
        'android.permission.ACCESS_LOCAL_NETWORK'       # 本地网络权限（Android 16+）
    )
    foreach ($p in $perms) {
        $o = Sh "pm grant $Pkg $p"
        if ($o -match 'Exception|Error|not a changeable') { WARN "$p : $($o.Trim())" } else { OK "grant $p" }
    }

    # ================= 2. AppOps =================
    L "== 设置 AppOps =="
    # 注意: IGNORE_BATTERY_OPTIMIZATIONS / BACKGROUND_START_ACTIVITY 不是合法 op 名,
    #       电池白名单走 deviceidle, 后台启动走 RUN_IN_BACKGROUND + ROM 专有开关
    $ops = [ordered]@{
        'MANAGE_EXTERNAL_STORAGE' = '所有文件管理权限'
        'GET_USAGE_STATS'         = '查看使用情况权限'
        'SYSTEM_ALERT_WINDOW'     = '显示在其他应用上层'
        'WRITE_SETTINGS'          = '修改系统设置'
        'RUN_IN_BACKGROUND'       = '后台运行'
    }
    foreach ($k in $ops.Keys) {
        $o = Sh "appops set $Pkg $k allow"
        if ($o -match 'Exception|Error|Unknown operation') { WARN "$k : $($o.Trim())" } else { OK "$k allow ($($ops[$k]))" }
    }

    # MIUI/HyperOS 专有：后台弹出界面
    if ($rom -match 'Xiaomi|Redmi|POCO|xiaomi') {
        foreach ($code in 10020, 10021) {
            Sh "appops set $Pkg MIUIOP($code) allow" | Out-Null
        }
        WARN "MIUI/HyperOS: 已尝试 MIUIOP 后台弹出界面；若仍被拦截，去 设置→应用→AutoJs6→其他权限 手动开「后台弹出界面」"
    }

    # ================= 3. 电池优化白名单 =================
    L "== 忽略电池优化 =="
    $o = Sh "dumpsys deviceidle whitelist +$Pkg"
    if ($o -match 'Exception|Error') { WARN "deviceidle: $($o.Trim())" } else { OK "已加入电池优化白名单" }

    # ================= 4. 通知读取 =================
    L "== 通知读取权限 =="
    $nl = "$Pkg/org.autojs.autojs.core.notification.NotificationListenerService"
    $cur = (Sh "settings get secure enabled_notification_listeners").Trim()
    if ($cur -notmatch [regex]::Escape($Pkg)) {
        $new = if ($cur -and $cur -ne 'null') { "$cur`:$nl" } else { $nl }
        Sh "settings put secure enabled_notification_listeners '$new'" | Out-Null
        OK "已加入通知监听列表"
    } else { OK "通知监听已启用" }

    # ================= 5. 无障碍服务 =================
    L "== 无障碍服务 =="
    $acc = "$Pkg/org.autojs.autojs.core.accessibility.AccessibilityServiceUsher"
    $curAcc = (Sh "settings get secure enabled_accessibility_services").Trim()
    if ($curAcc -notmatch [regex]::Escape($Pkg)) {
        $newAcc = if ($curAcc -and $curAcc -ne 'null') { "$curAcc`:$acc" } else { $acc }
        Sh "settings put secure enabled_accessibility_services '$newAcc'" | Out-Null
        OK "已追加到 enabled_accessibility_services（保留原有服务）"
    } else { OK "无障碍服务已在列表中" }
    Sh "settings put secure accessibility_enabled 1" | Out-Null

    # ================= 6. 指针位置 =================
    L "== 指针位置 =="
    Sh "settings put system pointer_location 1" | Out-Null
    OK "pointer_location = 1"

    # ================= 7. 悬浮窗（AutoJs6 自身） =================
    # 浮动按钮是 App 内开关，adb 无法写其私有配置；提示用户或后续用 adb-ui 点按
    WARN "「浮动按钮」是 App 内开关，需在 AutoJs6 抽屉里手动打开（或用 adb-ui.ps1 自动点按）"
}

# ================= 校验 =================
L "== 校验 =="

function Check-Perm([string]$perm) {
    $d = Sh "dumpsys package $Pkg | grep '$perm'"
    return ($d -match 'granted=true')
}
foreach ($p in 'android.permission.POST_NOTIFICATIONS', 'android.permission.WRITE_SECURE_SETTINGS') {
    Add-Result $p (Check-Perm $p) ''
}

$opsOut = Sh "appops get $Pkg"
foreach ($pair in @(
        @('MANAGE_EXTERNAL_STORAGE', '所有文件管理权限'),
        @('GET_USAGE_STATS', '查看使用情况权限'),
        @('SYSTEM_ALERT_WINDOW', '显示在其他应用上层'),
        @('WRITE_SETTINGS', '修改系统设置'))) {
    $ok = $opsOut -match ("(?m)^\s*" + $pair[0] + ":\s*allow")
    Add-Result $pair[1] $ok ''
}

$wl = Sh "dumpsys deviceidle whitelist"
Add-Result '忽略电池优化' ($wl -match [regex]::Escape($Pkg)) ''

$nlCur = Sh "settings get secure enabled_notification_listeners"
Add-Result '通知读取权限' ($nlCur -match [regex]::Escape($Pkg)) ''

$accCur = Sh "settings get secure enabled_accessibility_services"
Add-Result '无障碍服务' ($accCur -match [regex]::Escape($Pkg)) ''

$pl = Sh "settings get system pointer_location"
Add-Result '指针位置' ($pl.Trim() -eq '1') ''

$lnCur = Sh "settings get secure enabled_notification_listeners"
$mcpInstalled = (Sh "pm list packages $PKG_MCP") -match $PKG_MCP
Add-Result 'MCP Server 插件已安装' $mcpInstalled $(if (-not $mcpInstalled) { 'pwsh -File .\scripts\install-autojs6.ps1 -WithMcpPlugin' } else { '' })

$results | Format-Table -AutoSize

$bad = @($results | Where-Object { $_.结果 -eq '✗' })
if ($bad.Count -eq 0) { OK "全部通过" }
else {
    WARN "$($bad.Count) 项未通过，逐条处理："
    foreach ($b in $bad) { Write-Host ("   - {0} {1}" -f $b.项目, $b.说明) -ForegroundColor Yellow }
}

L "剩余需人工/半自动的项目见 docs/checklists.md「必须手动」一节"
