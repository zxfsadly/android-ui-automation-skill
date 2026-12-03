#Requires -Version 7.0
# setup-autojs6.ps1 — 一键授予 AutoJs6 权限 + 打开系统服务（纯 adb，无需点屏幕）
#
# 覆盖 AutoJs6「权限申请向导」与「主页抽屉」里的全部可脚本化项目（见 docs/checklists.md）。
# 用法:
#   pwsh -File .\scripts\setup-autojs6.ps1
#   pwsh -File .\scripts\setup-autojs6.ps1 -Serial <serial> -VerifyOnly
#   pwsh -File .\scripts\setup-autojs6.ps1 -EnablePointerLocation   # 可选：打开指针位置覆盖层

param(
    [string]$Serial,
    [string]$AdbPath,
    [string]$Pkg = 'org.autojs.autojs6',
    [switch]$VerifyOnly,
    [switch]$EnablePointerLocation,
    [switch]$NoMcp
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

$PKG_MCP = 'io.github.supermonster003.autojs6.plugin.mcp.server'
$NLS_CLS = 'org.autojs.autojs.core.notification.NotificationListenerService'
$ACC_CLS = 'org.autojs.autojs.core.accessibility.AccessibilityServiceUsher'

function L($m)   { Write-Host ("[{0:HH:mm:ss}] {1}" -f (Get-Date), $m) }
function OK($m)  { Write-Host ("[{0:HH:mm:ss}] ✓ {1}" -f (Get-Date), $m) -ForegroundColor Green }
function BAD($m) { Write-Host ("[{0:HH:mm:ss}] ✗ {1}" -f (Get-Date), $m) -ForegroundColor Red }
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
    $cands += 'C:\platform-tools\adb.exe'
    foreach ($p in $cands) { if ($p -and (Test-Path $p)) { return $p } }
    throw "找不到 adb.exe"
}
$Adb = Resolve-Adb

if (-not $Serial) {
    $lines = @((& $Adb devices) -split "`r?`n" | Where-Object { $_ -match '\sdevice$' })
    if ($lines.Count -eq 0) { throw "没有在线设备" }
    $Serial = ($lines[0].Trim() -split '\s+')[0]
}
function Sh([string]$cmd) { (& $Adb -s $Serial shell $cmd 2>&1) -join "`n" }

L "设备: $Serial"

# 前置检查：包是否已安装
$pkgInstalled = (Sh "pm list packages $Pkg") -match ("(?m)^package:" + [regex]::Escape($Pkg) + "\s*$")
if (-not $pkgInstalled) {
    BAD "未检测到已安装 $Pkg，请先运行: pwsh -File .\scripts\install-autojs6.ps1"
    exit 1
}

$sdkVer = 0
$s = Sh "getprop ro.build.version.sdk"
if ($s -match '(\d+)') { $sdkVer = [int]$Matches[1] }
$rom = (Sh "getprop ro.product.brand").Trim()
L "SDK=$sdkVer  brand=$rom"

$results = New-Object System.Collections.ArrayList
function Add-Result($item, $ok, $detail) {
    [void]$results.Add([pscustomobject]@{ 项目 = $item; 结果 = if ($ok) { '✓' } else { '✗' }; 说明 = $detail })
}

$nl = "$Pkg/$NLS_CLS"
$acc = "$Pkg/$ACC_CLS"

if (-not $VerifyOnly) {
    # ================= 1. 运行时 / 特殊开发权限 =================
    L "== 授予运行时权限 =="
    $perms = @('android.permission.WRITE_SECURE_SETTINGS')
    if ($sdkVer -ge 33) { $perms += 'android.permission.POST_NOTIFICATIONS' }
    if ($sdkVer -ge 36) { $perms += 'android.permission.ACCESS_LOCAL_NETWORK' }

    foreach ($p in $perms) {
        $o = Sh "pm grant $Pkg $p"
        if ($o -match 'Exception|Error|not a changeable|Unknown permission') { WARN "$p : $($o.Trim())" } else { OK "grant $p" }
    }

    # ================= 2. AppOps =================
    L "== 设置 AppOps =="
    # 注意: IGNORE_BATTERY_OPTIMIZATIONS / BACKGROUND_START_ACTIVITY 不是合法标准 op 名，
    #       电池白名单走 deviceidle，后台启动走 RUN_IN_BACKGROUND + ROM 专有开关
    $ops = [ordered]@{
        'GET_USAGE_STATS'     = '查看使用情况权限'
        'SYSTEM_ALERT_WINDOW' = '显示在其他应用上层'
        'WRITE_SETTINGS'      = '修改系统设置'
        'RUN_IN_BACKGROUND'   = '后台运行'
    }
    if ($sdkVer -ge 30) {
        $ops['MANAGE_EXTERNAL_STORAGE'] = '所有文件管理权限'
    }
    if ($sdkVer -ge 33) {
        # Android 13+ 侧载受限设置：放行无障碍与通知读取
        $ops['ACCESS_RESTRICTED_SETTINGS'] = '允许受限设置（Android 13+）'
    }

    foreach ($k in $ops.Keys) {
        $o = Sh "appops set $Pkg $k allow"
        if ($k -eq 'MANAGE_EXTERNAL_STORAGE') {
            # 部分 Android 11+ ROM 必须设置 UID 级模式才能生效
            Sh "appops set --uid $Pkg $k allow" | Out-Null
        }
        if ($o -match 'Exception|Error|Unknown operation') { WARN "$k : $($o.Trim())" } else { OK "$k allow ($($ops[$k]))" }
    }

    # MIUI/HyperOS 专有：后台弹出界面（必须传纯数字 op code，避免 sh 括号语法错误）
    if ($rom -match 'Xiaomi|Redmi|POCO') {
        foreach ($code in 10021, 10020) {
            Sh "cmd appops set $Pkg $code allow" | Out-Null
        }
        WARN "MIUI/HyperOS: 已尝试开启后台弹出界面（op 10021/10020）；若仍被拦截，请到 设置→应用→AutoJs6→其他权限 手动开启「后台弹出界面」"
    }

    # ================= 3. 电池优化白名单 =================
    L "== 忽略电池优化 =="
    $o = Sh "dumpsys deviceidle whitelist +$Pkg"
    if ($o -match 'Exception|Error') { WARN "deviceidle: $($o.Trim())" } else { OK "已加入电池优化白名单" }

    # ================= 4. 通知读取 =================
    L "== 通知读取权限 =="
    $oNl = Sh "cmd notification allow_listener $nl"
    if ($oNl -notmatch 'Exception|Error|Unknown command|not found') {
        OK "已通过 cmd notification allow_listener 授权"
    } else {
        # 旧版 Android (< 10) 回退到 secure settings
        $cur = (Sh "settings get secure enabled_notification_listeners").Trim()
        if ($cur -match 'Exception|Error') {
            WARN "读取 enabled_notification_listeners 失败: $cur"
        } elseif ($cur -notmatch [regex]::Escape($Pkg)) {
            $new = if ($cur -and $cur -ne 'null') { "$cur`:$nl" } else { $nl }
            Sh "settings put secure enabled_notification_listeners '$new'" | Out-Null
            OK "已加入通知监听列表（settings 回退方式）"
        } else {
            OK "通知监听已启用"
        }
    }

    # ================= 5. 无障碍服务 =================
    L "== 无障碍服务 =="
    $curAcc = (Sh "settings get secure enabled_accessibility_services").Trim()
    if ($curAcc -match 'Exception|Error') {
        WARN "读取 enabled_accessibility_services 失败: $curAcc"
    } elseif ($curAcc -notmatch [regex]::Escape($Pkg)) {
        $newAcc = if ($curAcc -and $curAcc -ne 'null') { "$curAcc`:$acc" } else { $acc }
        Sh "settings put secure enabled_accessibility_services '$newAcc'" | Out-Null
        OK "已追加到 enabled_accessibility_services（保留原有服务）"
    } else {
        OK "无障碍服务已在列表中"
    }
    Sh "settings put secure accessibility_enabled 1" | Out-Null

    # ================= 6. 指针位置（可选） =================
    if ($EnablePointerLocation) {
        L "== 指针位置 =="
        Sh "settings put system pointer_location 1" | Out-Null
        OK "pointer_location = 1（如需关闭：adb -s $Serial shell settings put system pointer_location 0）"
    }

    # ================= 7. 悬浮窗（AutoJs6 自身） =================
    WARN "「浮动按钮」是 App 内私有开关，需在 AutoJs6 抽屉里手动打开（或用 adb-ui.ps1 点按）"
}

# ================= 校验 =================
L "== 校验 =="

$pkgDump = Sh "dumpsys package $Pkg"
function Test-PermGranted([string]$perm) {
    return ($pkgDump -match ([regex]::Escape($perm) + ':\s*granted=true'))
}

Add-Result 'WRITE_SECURE_SETTINGS（修改安全设置）' (Test-PermGranted 'android.permission.WRITE_SECURE_SETTINGS') ''
if ($sdkVer -ge 33) {
    Add-Result 'POST_NOTIFICATIONS（发布通知）' (Test-PermGranted 'android.permission.POST_NOTIFICATIONS') ''
}
if ($sdkVer -ge 36) {
    Add-Result 'ACCESS_LOCAL_NETWORK（本地网络）' (Test-PermGranted 'android.permission.ACCESS_LOCAL_NETWORK') ''
}

$opsOut = Sh "appops get $Pkg"
$opsToCheck = @(
    @('GET_USAGE_STATS',     '查看使用情况权限'),
    @('SYSTEM_ALERT_WINDOW', '显示在其他应用上层'),
    @('WRITE_SETTINGS',      '修改系统设置'),
    @('RUN_IN_BACKGROUND',   '后台运行')
)
if ($sdkVer -ge 30) {
    $opsToCheck = ,@('MANAGE_EXTERNAL_STORAGE', '所有文件管理权限') + $opsToCheck
}
foreach ($pair in $opsToCheck) {
    # 兼容 "OP: allow" 和 Android 11+ 的 "Uid mode: OP: allow"
    $ok = $opsOut -match ("(?m)^\s*(?:Uid mode:\s*)?" + [regex]::Escape($pair[0]) + ":\s*allow\b")
    Add-Result $pair[1] $ok ''
}

$wl = Sh "dumpsys deviceidle whitelist"
Add-Result '忽略电池优化' ($wl -match [regex]::Escape($Pkg)) ''

# 通知读取：优先在 dumpsys notification 的 Notification listeners 区段校验，兼容旧版 settings
$notifDump = Sh "dumpsys notification"
$nlSection = if ($notifDump -match '(?s)Notification listeners:(.*?)(?:\r?\n\S|\z)') { $Matches[1] } else { '' }
$nlCur = Sh "settings get secure enabled_notification_listeners"
$nlOk = ($nlSection -match [regex]::Escape($NLS_CLS)) -or ($sdkVer -lt 29 -and $nlCur -match [regex]::Escape($Pkg))
Add-Result '通知读取权限' $nlOk $(if (-not $nlOk) { "可尝试: adb -s $Serial shell cmd notification allow_listener $nl" } else { '' })

# 无障碍服务：同时校验服务列表与总开关 accessibility_enabled == 1
$accCur = Sh "settings get secure enabled_accessibility_services"
$accOn  = (Sh "settings get secure accessibility_enabled").Trim()
$accOk  = ($accCur -match [regex]::Escape($Pkg)) -and ($accOn -eq '1')
$accNote = if (-not ($accCur -match [regex]::Escape($Pkg))) { '未在服务列表中' } elseif ($accOn -ne '1') { 'accessibility_enabled != 1' } else { '' }
Add-Result '无障碍服务' $accOk $accNote

if ($EnablePointerLocation) {
    $pl = (Sh "settings get system pointer_location").Trim()
    Add-Result '指针位置' ($pl -eq '1') ''
}

if (-not $NoMcp) {
    $mcpInstalled = (Sh "pm list packages $PKG_MCP") -match ("(?m)^package:" + [regex]::Escape($PKG_MCP) + "\s*$")
    Add-Result 'MCP Server 插件已安装' $mcpInstalled $(if (-not $mcpInstalled) { 'pwsh -File .\scripts\install-autojs6.ps1 -WithMcpPlugin' } else { '' })
}

$results | Format-Table -AutoSize

$bad = @($results | Where-Object { $_.结果 -eq '✗' })
if ($bad.Count -eq 0) {
    OK "全部通过"
} else {
    WARN "$($bad.Count) 项未通过，逐条处理："
    foreach ($b in $bad) { Write-Host ("   - {0} {1}" -f $b.项目, $b.说明) -ForegroundColor Yellow }
}

L "剩余需人工/半自动的项目见 docs/checklists.md「必须手动」一节"
if ($bad.Count -gt 0) { exit 1 }
