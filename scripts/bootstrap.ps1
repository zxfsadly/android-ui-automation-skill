# bootstrap.ps1 — 从「手机插上电脑」到「能跑自动化脚本」一条命令搞定
#
#   pwsh -File .\scripts\bootstrap.ps1                 # 全流程
#   pwsh -File .\scripts\bootstrap.ps1 -SkipInstall    # 已装 AutoJs6，只配权限+转发
#   pwsh -File .\scripts\bootstrap.ps1 -NoMcp          # 不装 MCP 插件
#
# 前置：手机开启「开发者选项 → USB 调试」，插上数据线，电脑上点「允许」。

param(
    [string]$Serial,
    [string]$AdbPath,
    [switch]$SkipInstall,
    [switch]$NoMcp,
    [int]$McpPort = 9637
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

function L($m)  { Write-Host ("`n[{0:HH:mm:ss}] === {1} ===" -f (Get-Date), $m) -ForegroundColor Cyan }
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
    throw "找不到 adb.exe。装 Android platform-tools，或把 adb 放进 PATH。"
}

$Adb = Resolve-Adb
$root = Split-Path $PSScriptRoot -Parent

# ---------- 0. 设备 ----------
L "0. 检查设备"
$lines = (& $Adb devices) -split "`n" | Where-Object { $_ -match '\sdevice$' }
if (-not $lines) {
    BAD "没有在线设备"
    Write-Host @"
排查：
  1) 手机上「开发者选项 → USB 调试」是否打开
  2) 数据线是否支持数据传输（不是纯充电线）
  3) 手机弹窗是否点了「允许 USB 调试」
  4) 若是小米/红米：还要打开「USB 调试（安全设置）」
"@ -ForegroundColor Yellow
    exit 1
}
if (-not $Serial) { $Serial = ($lines[0] -split '\s+')[0] }
OK "设备: $Serial"
$model = (& $Adb -s $Serial shell "getprop ro.product.model") -join ''
$sdk   = (& $Adb -s $Serial shell "getprop ro.build.version.sdk") -join ''
OK "型号=$($model.Trim())  SDK=$($sdk.Trim())"

# ---------- 1. 安装 ----------
if (-not $SkipInstall) {
    L "1. 安装 AutoJs6"
    $args1 = @('-File', (Join-Path $root 'scripts\install-autojs6.ps1'), '-Serial', $Serial, '-AdbPath', $Adb)
    if (-not $NoMcp) { $args1 += '-WithMcpPlugin' }
    & pwsh -NoProfile @args1
}

# ---------- 2. 权限 ----------
L "2. 授予权限与开关"
& pwsh -NoProfile -File (Join-Path $root 'scripts\setup-autojs6.ps1') -Serial $Serial -AdbPath $Adb

# ---------- 3. 转发 ----------
if (-not $NoMcp) {
    L "3. 建立 MCP 端口转发"
    & $Adb -s $Serial forward --remove "tcp:$McpPort" 2>&1 | Out-Null
    $fwd = (& $Adb -s $Serial forward "tcp:$McpPort" "tcp:$McpPort") -join ''
    OK "adb forward tcp:$McpPort -> tcp:$McpPort"

    L "4. 连通性"
    $probe = Test-NetConnection -ComputerName 127.0.0.1 -Port $McpPort -WarningAction SilentlyContinue
    if ($probe.TcpTestSucceeded) {
        OK "127.0.0.1:$McpPort 可连接"
        WARN "还需要两步才能用 MCP：① AutoJs6 插件中心启用 MCP Server ② 抽屉里打开「MCP 服务器」开关"
        Write-Host "  然后取令牌: 插件 设置 → 访问令牌 → 显示/复制" -ForegroundColor Yellow
        Write-Host "  `$env:AUTOJS6_MCP_TOKEN='<token>'; pwsh -File .\scripts\mcp-client.ps1 -Tool device_ping" -ForegroundColor Yellow
    } else {
        WARN "127.0.0.1:$McpPort 不通 —— 通常是 MCP 插件没装/没启用，或抽屉开关没开"
    }
}

# ---------- 5. 结论 ----------
L "完成"
Write-Host @"
接下来：
  · 读屏摸底      . .\scripts\adb-ui.ps1; Initialize-AdbUi; Get-Ui | Show-UiText
  · 跑现成案例    pwsh -File .\examples\popmart-order.ps1 -Record
  · 写自己的脚本  按 SKILL.md「五步法」，先看 docs/pitfalls.md
  · 清单对照      docs/checklists.md
"@ -ForegroundColor Gray
