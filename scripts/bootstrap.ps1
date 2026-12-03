#Requires -Version 7.0
# bootstrap.ps1 — 从「手机插上电脑」到「能跑自动化脚本」一条命令搞定
#
#   pwsh -File .\scripts\bootstrap.ps1                 # 全流程
#   pwsh -File .\scripts\bootstrap.ps1 -SkipInstall    # 已装 AutoJs6，只配权限+转发
#   pwsh -File .\scripts\bootstrap.ps1 -NoMcp          # 不装 MCP 插件
#   pwsh -File .\scripts\bootstrap.ps1 -EnablePointerLocation  # 同时打开指针位置覆盖层
#
# 前置：手机开启「开发者选项 → USB 调试」，插上数据线，手机弹窗点「允许」。

param(
    [string]$Serial,
    [string]$AdbPath,
    [switch]$SkipInstall,
    [switch]$NoMcp,
    [switch]$EnablePointerLocation,
    [int]$McpPort = 9637,
    [string]$GhToken = $env:GITHUB_TOKEN
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

function L($m)   { Write-Host ("`n[{0:HH:mm:ss}] === {1} ===" -f (Get-Date), $m) -ForegroundColor Cyan }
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
    throw "找不到 adb.exe。请安装 Android platform-tools，或把 adb 加入 PATH。"
}

$Adb = Resolve-Adb
$root = Split-Path $PSScriptRoot -Parent

# ---------- 0. 设备 ----------
L "0. 检查设备"
$lines = @((& $Adb devices) -split "`r?`n" | Where-Object { $_ -match '\sdevice$' })
if ($lines.Count -eq 0) {
    BAD "没有在线设备"
    Write-Host @"
排查：
  1) 手机上「开发者选项 → USB 调试」是否打开
  2) 数据线是否支持数据传输（不是纯充电线）
  3) 手机弹窗是否点了「允许 USB 调试」
  4) 国产机型额外开关：
     - 小米/红米：开启「USB 调试（安全设置）」和「USB 安装」
     - OPPO/一加/真我：开启「禁止权限监控」
     - vivo/iQOO：开启「USB 模拟点击」
     - 华为/荣耀：开启「仅充电模式下允许 ADB 调试」
"@ -ForegroundColor Yellow
    exit 1
}
if (-not $Serial) {
    if ($lines.Count -gt 1) { WARN "检测到 $($lines.Count) 台设备，默认使用第一台（可用 -Serial 指定）" }
    $Serial = ($lines[0].Trim() -split '\s+')[0]
}
OK "设备: $Serial"
$model = (& $Adb -s $Serial shell "getprop ro.product.model") -join ''
$sdk   = (& $Adb -s $Serial shell "getprop ro.build.version.sdk") -join ''
OK "型号=$($model.Trim())  SDK=$($sdk.Trim())"

# ---------- 1. 安装 ----------
if (-not $SkipInstall) {
    L "1. 安装 AutoJs6"
    $args1 = @('-NoProfile', '-File', (Join-Path $root 'scripts\install-autojs6.ps1'), '-Serial', $Serial, '-AdbPath', $Adb)
    if (-not $NoMcp) { $args1 += '-WithMcpPlugin' }
    if ($GhToken)    { $args1 += @('-GhToken', $GhToken) }
    & pwsh @args1
    if ($LASTEXITCODE -ne 0) {
        BAD "安装阶段失败（exit code $LASTEXITCODE），已中止后续步骤"
        exit 1
    }
}

# ---------- 2. 权限 ----------
L "2. 授予权限与开关"
$args2 = @('-NoProfile', '-File', (Join-Path $root 'scripts\setup-autojs6.ps1'), '-Serial', $Serial, '-AdbPath', $Adb)
if ($NoMcp)                 { $args2 += '-NoMcp' }
if ($EnablePointerLocation) { $args2 += '-EnablePointerLocation' }
& pwsh @args2
$setupExit = $LASTEXITCODE
if ($setupExit -ne 0) {
    WARN "权限阶段有未通过项（见上方验收表），可按提示手动补齐后用 -VerifyOnly 复检"
}

# ---------- 3. 转发与探测 ----------
if (-not $NoMcp) {
    L "3. 建立 MCP 端口转发"
    & $Adb -s $Serial forward --remove "tcp:$McpPort" 2>&1 | Out-Null
    $fwdOut = (& $Adb -s $Serial forward "tcp:$McpPort" "tcp:$McpPort" 2>&1) -join "`n"
    if ($LASTEXITCODE -ne 0) {
        BAD "adb forward 失败: $fwdOut"
        exit 1
    }
    OK "adb forward tcp:$McpPort -> tcp:$McpPort"

    L "4. MCP 服务连通性探测"
    # 注意：adb forward 后本地 127.0.0.1:$McpPort 始终接受 TCP 握手（Test-NetConnection 会假阳性），
    # 必须发一次实际 HTTP 请求（带 -NoProxy 避免走代理）验证手机端服务是否在响应。
    $mcpAlive = $false
    $httpStatus = $null
    try {
        $resp = Invoke-WebRequest -Uri "http://127.0.0.1:$McpPort/mcp" -Method GET `
            -TimeoutSec 3 -NoProxy -SkipHttpErrorCheck -ErrorAction Stop
        if ($resp.StatusCode -gt 0) {
            $mcpAlive = $true
            $httpStatus = $resp.StatusCode
        }
    } catch {
        $mcpAlive = $false
    }

    if ($mcpAlive) {
        OK "手机端 MCP 服务已响应（HTTP $httpStatus）"
        Write-Host "  取令牌验证: 插件 设置 → 访问令牌 → 显示/复制" -ForegroundColor Yellow
        Write-Host "  `$env:AUTOJS6_MCP_TOKEN='<token>'; pwsh -File .\scripts\mcp-client.ps1 -Tool device_ping" -ForegroundColor Yellow
    } else {
        WARN "adb forward 已建立，但手机端 MCP 服务暂无响应 —— 还差两步：① AutoJs6 插件中心启用 MCP Server ② 抽屉里打开「MCP 服务器」开关"
        Write-Host "  打开后再取令牌测试: `$env:AUTOJS6_MCP_TOKEN='<token>'; pwsh -File .\scripts\mcp-client.ps1 -Tool device_ping" -ForegroundColor Yellow
    }
}

# ---------- 5. 结论 ----------
L "完成"
Write-Host @"
接下来：
  · 防息屏（可选） adb -s $Serial shell svc power stayon usb
  · 读屏摸底      . .\scripts\adb-ui.ps1; Initialize-AdbUi -Serial $Serial; Get-Ui | Show-UiText
  · 跑现成案例    pwsh -File .\examples\popmart-order.ps1 -Serial $Serial -Record
  · 写自己的脚本  按 SKILL.md「五步法」，先看 docs/pitfalls.md
  · 清单对照      docs/checklists.md
"@ -ForegroundColor Gray

if ($setupExit -ne 0) { exit 1 }
