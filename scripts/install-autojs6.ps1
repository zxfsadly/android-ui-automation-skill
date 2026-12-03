#Requires -Version 7.0
# install-autojs6.ps1 — 从 GitHub Releases（或本地 APK）安装 AutoJs6 及可选 MCP 插件
#
# 用法:
#   pwsh -File .\scripts\install-autojs6.ps1                  # 装 AutoJs6（自动匹配 ABI）
#   pwsh -File .\scripts\install-autojs6.ps1 -WithMcpPlugin    # 顺带装 MCP Server 插件
#   pwsh -File .\scripts\install-autojs6.ps1 -Version v6.8.0   # 指定版本
#   pwsh -File .\scripts\install-autojs6.ps1 -ApkPath .\a.apk  # 离线安装本地 APK
#   pwsh -File .\scripts\install-autojs6.ps1 -Uninstall        # 卸载

param(
    [string]$Serial,
    [string]$AdbPath,
    [string]$Version = "latest",
    [string]$ApkPath,
    [string]$McpApkPath,
    [switch]$WithMcpPlugin,
    [switch]$Uninstall,
    [string]$GhToken = $env:GITHUB_TOKEN
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

$PKG_AUTOJS  = 'org.autojs.autojs6'
$PKG_MCP     = 'io.github.supermonster003.autojs6.plugin.mcp.server'
$REPO_AUTOJS = 'SuperMonster003/AutoJs6'
$REPO_MCP    = 'SuperMonster003/AutoJs6-Plugin-Mcp-Server'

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

function Adb {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$AdbArgs)
    & $Adb -s $Serial @AdbArgs
}

# ---------- 设备 ----------
if (-not $Serial) {
    $lines = @((& $Adb devices) -split "`r?`n" | Where-Object { $_ -match '\sdevice$' })
    if ($lines.Count -eq 0) { throw "没有在线设备。插上 USB，打开「USB 调试」并授权。" }
    $Serial = ($lines[0].Trim() -split '\s+')[0]
}
L "设备: $Serial"

$abi = ((Adb shell "getprop ro.product.cpu.abi") -join '').Trim()
$sdk = ((Adb shell "getprop ro.build.version.sdk") -join '').Trim()
L "ABI=$abi  SDK=$sdk"

if ($Uninstall) {
    $anyErr = $false
    foreach ($pkg in @($PKG_AUTOJS, $PKG_MCP)) {
        $installed = ((Adb shell "pm list packages $pkg" 2>&1) -join "`n") -match ("(?m)^package:" + [regex]::Escape($pkg) + "\s*$")
        if (-not $installed) {
            L "未安装，跳过卸载: $pkg"
            continue
        }
        $uOut = (Adb uninstall $pkg 2>&1) -join "`n"
        if ($LASTEXITCODE -eq 0 -and $uOut -match 'Success') {
            OK "已卸载 $pkg"
        } else {
            BAD "卸载失败 $pkg : $($uOut.Trim())"
            $anyErr = $true
        }
    }
    if ($anyErr) { exit 1 }
    return
}

# ---------- GitHub API ----------
function Get-GhHeaders {
    $h = @{ 'User-Agent' = 'adb-ui-skill'; 'Accept' = 'application/vnd.github+json' }
    if ($GhToken) { $h['Authorization'] = "Bearer $GhToken" }
    return $h
}

function Get-Release([string]$repo, [string]$ver) {
    $url = if ($ver -eq 'latest') {
        "https://api.github.com/repos/$repo/releases/latest"
    } else {
        "https://api.github.com/repos/$repo/releases/tags/$ver"
    }
    try {
        return Invoke-RestMethod -Uri $url -Headers (Get-GhHeaders) -TimeoutSec 40
    } catch {
        $msg = $_.Exception.Message
        if ($msg -match '403|rate limit') {
            throw "GitHub API 触发限流（匿名 60 次/小时）。请设置环境变量 GITHUB_TOKEN 或传 -GhToken，也可下载 APK 后用 -ApkPath 本地安装。"
        }
        throw "查询 GitHub Release 失败 ($repo @ $ver): $msg"
    }
}

function Select-ApkAsset($assets, [string]$deviceAbi) {
    $apks = @($assets | Where-Object { $_.name -like '*.apk' })
    if ($apks.Count -eq 0) { return $null }
    $hit = $apks | Where-Object { $_.name -like "*$deviceAbi*" } | Select-Object -First 1
    if ($hit) { return $hit }
    $hit = $apks | Where-Object { $_.name -like '*universal*' } | Select-Object -First 1
    if ($hit) { return $hit }
    # 若仅有一个不含特定 ABI 标识的通用 APK，则选用它
    $generic = $apks | Where-Object { $_.name -notmatch 'arm64-v8a|armeabi-v7a|x86_64|x86' } | Select-Object -First 1
    if ($generic) { return $generic }
    if ($apks.Count -eq 1) { return $apks[0] }
    return $null
}

function Save-Asset($asset, [string]$dir) {
    $out = Join-Path $dir $asset.name
    if (Test-Path $out) { Remove-Item $out -Force }
    L "下载 $($asset.name) ($([math]::Round($asset.size / 1MB, 1)) MB)…"
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $out -TimeoutSec 600
    if (-not (Test-Path $out)) { throw "下载失败: $($asset.name)" }
    return $out
}

function Install-Apk([string]$path, [string]$label) {
    if (-not (Test-Path $path)) { throw "找不到 APK: $path" }
    L "安装 $label ($(Split-Path $path -Leaf))"
    $out = (Adb install -r -g $path 2>&1) -join "`n"
    if ($LASTEXITCODE -eq 0 -and $out -match 'Success') {
        OK "$label 安装成功"
        return
    }
    BAD "$label 安装失败: $($out.Trim())"
    if ($out -match 'INSTALL_FAILED_USER_RESTRICTED') {
        WARN "提示：小米/红米手机需在「开发者选项」同时开启「USB 安装」和「USB 调试（安全设置）」。"
    }
    throw "$label 安装失败"
}

$tmp = Join-Path $env:TEMP ("autojs6_" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

try {
    # ---------- AutoJs6 ----------
    if ($ApkPath) {
        Install-Apk -path $ApkPath -label 'AutoJs6'
    } else {
        $rel = Get-Release $REPO_AUTOJS $Version
        L "AutoJs6 版本: $($rel.tag_name)"
        $asset = Select-ApkAsset -assets $rel.assets -deviceAbi $abi
        if (-not $asset) { throw "该 Release 里找不到匹配 $abi 的 APK" }
        $apk = Save-Asset $asset $tmp
        Install-Apk -path $apk -label 'AutoJs6'
    }

    # ---------- MCP 插件 ----------
    if ($WithMcpPlugin -or $McpApkPath) {
        if ($McpApkPath) {
            Install-Apk -path $McpApkPath -label 'MCP Server 插件'
        } else {
            $relM = Get-Release $REPO_MCP 'latest'
            L "MCP 插件版本: $($relM.tag_name)"
            $assetM = Select-ApkAsset -assets $relM.assets -deviceAbi $abi
            if (-not $assetM) { throw "MCP 插件 Release 里找不到匹配 $abi 的 APK" }
            $apkM = Save-Asset $assetM $tmp
            Install-Apk -path $apkM -label 'MCP Server 插件'
        }
    }

    # ---------- 启动 ----------
    Adb shell "monkey -p $PKG_AUTOJS -c android.intent.category.LAUNCHER 1" 2>&1 | Out-Null
    OK "已启动 AutoJs6"
    L "下一步: pwsh -File .\scripts\setup-autojs6.ps1 -Serial $Serial"
}
finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
