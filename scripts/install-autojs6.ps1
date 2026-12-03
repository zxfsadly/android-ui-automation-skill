# install-autojs6.ps1 — 从 GitHub Releases 下载并安装 AutoJs6（可选连 MCP 插件一起装）
#
# 用法:
#   pwsh -File .\scripts\install-autojs6.ps1                  # 装 AutoJs6（自动匹配 ABI）
#   pwsh -File .\scripts\install-autojs6.ps1 -WithMcpPlugin    # 顺带装 MCP Server 插件
#   pwsh -File .\scripts\install-autojs6.ps1 -Version v6.8.0   # 指定版本
#   pwsh -File .\scripts\install-autojs6.ps1 -Uninstall        # 卸载

param(
    [string]$Serial,
    [string]$AdbPath,
    [string]$Version = "latest",
    [switch]$WithMcpPlugin,
    [switch]$Uninstall,
    [string]$GhToken = $env:GITHUB_TOKEN
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$PKG_AUTOJS = 'org.autojs.autojs6'
$PKG_MCP    = 'io.github.supermonster003.autojs6.plugin.mcp.server'
$REPO_AUTOJS = 'SuperMonster003/AutoJs6'
$REPO_MCP    = 'SuperMonster003/AutoJs6-Plugin-Mcp-Server'

function L($m)  { Write-Host ("[{0:HH:mm:ss}] {1}" -f (Get-Date), $m) }
function OK($m) { Write-Host ("[{0:HH:mm:ss}] ✓ {1}" -f (Get-Date), $m) -ForegroundColor Green }
function BAD($m){ Write-Host ("[{0:HH:mm:ss}] ✗ {1}" -f (Get-Date), $m) -ForegroundColor Red }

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

function Adb { param([Parameter(ValueFromRemainingArguments = $true)][string[]]$a) & $Adb -s $Serial @a }

# ---------- 设备 ----------
if (-not $Serial) {
    $lines = (& $Adb devices) -split "`n" | Where-Object { $_ -match '\sdevice$' }
    if (-not $lines) { throw "没有在线设备。插上 USB，打开「USB 调试」并授权。" }
    $Serial = ($lines[0] -split '\s+')[0]
}
L "设备: $Serial"

$abi = (Adb shell "getprop ro.product.cpu.abi") -join ''
$abi = $abi.Trim()
$sdk = (Adb shell "getprop ro.build.version.sdk") -join ''
L "ABI=$abi  SDK=$($sdk.Trim())"

if ($Uninstall) {
    Adb uninstall $PKG_AUTOJS | Out-Null
    Adb uninstall $PKG_MCP | Out-Null
    OK "已卸载"
    return
}

# ---------- GitHub API ----------
function Get-GhHeaders {
    $h = @{ 'User-Agent' = 'adb-ui-skill'; 'Accept' = 'application/vnd.github+json' }
    if ($GhToken) { $h['Authorization'] = "token $GhToken" }
    return $h
}

function Get-Release([string]$repo, [string]$ver) {
    $url = if ($ver -eq 'latest') {
        "https://api.github.com/repos/$repo/releases/latest"
    } else {
        "https://api.github.com/repos/$repo/releases/tags/$ver"
    }
    Invoke-RestMethod -Uri $url -Headers (Get-GhHeaders) -TimeoutSec 40
}

function Save-Asset($asset, [string]$dir) {
    $out = Join-Path $dir $asset.name
    if (Test-Path $out) { Remove-Item $out -Force }
    L "下载 $($asset.name) ($([math]::Round($asset.size/1MB,1)) MB)…"
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $out -TimeoutSec 600
    if (-not (Test-Path $out)) { throw "下载失败: $($asset.name)" }
    return $out
}

$tmp = Join-Path $env:TEMP ("autojs6_" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

try {
    # ---------- AutoJs6 ----------
    $rel = Get-Release $REPO_AUTOJS $Version
    L "AutoJs6 版本: $($rel.tag_name)"

    $asset = $rel.assets | Where-Object { $_.name -like "*$abi*.apk" } | Select-Object -First 1
    if (-not $asset) { $asset = $rel.assets | Where-Object { $_.name -like '*universal*.apk' } | Select-Object -First 1 }
    if (-not $asset) { throw "该 Release 里找不到匹配 $abi 的 APK" }

    $apk = Save-Asset $asset $tmp
    L "安装 $($asset.name)"
    $out = (Adb install -r -g $apk) -join "`n"
    if ($out -match 'Success') { OK "AutoJs6 安装成功" } else { BAD "安装输出: $out" }

    # ---------- MCP 插件 ----------
    if ($WithMcpPlugin) {
        $relM = Get-Release $REPO_MCP 'latest'
        L "MCP 插件版本: $($relM.tag_name)"
        $assetM = $relM.assets | Where-Object { $_.name -like '*.apk' } | Select-Object -First 1
        if ($assetM) {
            $apkM = Save-Asset $assetM $tmp
            $outM = (Adb install -r -g $apkM) -join "`n"
            if ($outM -match 'Success') { OK "MCP Server 插件安装成功" } else { BAD "插件安装输出: $outM" }
        } else { BAD "MCP 插件 Release 里没有 APK" }
    }

    # ---------- 启动 ----------
    Adb shell "monkey -p $PKG_AUTOJS -c android.intent.category.LAUNCHER 1" 2>&1 | Out-Null
    OK "已启动 AutoJs6"
    L "下一步: pwsh -File .\scripts\setup-autojs6.ps1   # 批量授予权限与开关"
}
finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
