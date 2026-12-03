# mcp-client.ps1 — AutoJs6 MCP Server 客户端（Streamable HTTP）
#
# 用于「需要手机端执行」的场景: 跑 AutoJs6 脚本、截图、读设备信息。
# 注意: 小程序里的点按**不要**走这条路（无障碍手势会被过滤），用 adb-ui.ps1。
#
# 前置:
#   1. 手机装 AutoJs6 + MCP Server 插件，抽屉里打开开关
#   2. USB 连接后: adb forward tcp:9637 tcp:9637
#   3. 令牌: 插件设置页 → 访问令牌 → 显示/复制
#
# 用法:
#   $env:AUTOJS6_MCP_TOKEN = '<token>'
#   pwsh -File .\scripts\mcp-client.ps1 -List
#   pwsh -File .\scripts\mcp-client.ps1 -Tool device_ping
#   pwsh -File .\scripts\mcp-client.ps1 -Tool script_run -Args '{"source":"toast(\"hi\")"}'

param(
    [string]$Url   = "http://127.0.0.1:9637/mcp",
    [string]$Token = $env:AUTOJS6_MCP_TOKEN,
    [string]$ClientName = "adb-ui-skill",
    [string]$Tool  = "",
    [string]$Args  = "{}",
    [switch]$List,
    [switch]$Raw,
    [int]$TimeoutSec = 30
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

if (-not $Token) {
    throw "缺少令牌。设置环境变量 AUTOJS6_MCP_TOKEN，或用 -Token 传入（手机: MCP 插件设置 → 访问令牌 → 显示/复制）。"
}

$script:H = @{
    'Content-Type'  = 'application/json'
    'Accept'        = 'application/json, text/event-stream'
    'Authorization' = "Bearer $Token"
}
$script:Sid = $null
$script:Id  = 0

function Read-Sse($content) {
    $payloads = @()
    foreach ($line in ($content -split "`r?`n")) {
        if ($line -match '^data:\s*(.+)$') { $payloads += $Matches[1] }
    }
    foreach ($p in $payloads) {
        try { return ($p | ConvertFrom-Json) } catch { }
    }
    return $null
}

function Invoke-Mcp([string]$Method, $Params, [switch]$Notify) {
    $script:Id++
    $msg = @{ jsonrpc = '2.0'; method = $Method }
    if (-not $Notify) { $msg.id = $script:Id }
    if ($null -ne $Params) { $msg.params = $Params }
    $headers = @{} + $script:H
    if ($script:Sid) { $headers['Mcp-Session-Id'] = $script:Sid }

    $r = Invoke-WebRequest -Uri $Url -Method POST -Headers $headers `
        -Body ($msg | ConvertTo-Json -Depth 12 -Compress) `
        -TimeoutSec $TimeoutSec -SkipHttpErrorCheck

    if ($r.Headers['Mcp-Session-Id']) {
        $script:Sid = [string]($r.Headers['Mcp-Session-Id'] | Select-Object -First 1)
    }
    if ($r.StatusCode -ge 400) { throw "HTTP $($r.StatusCode): $($r.Content)" }
    if ($Notify) { return $null }
    return (Read-Sse $r.Content)
}

# ---- 建会话 ----
$init = Invoke-Mcp 'initialize' @{
    protocolVersion = '2025-06-18'
    capabilities    = @{}
    clientInfo      = @{ name = $ClientName; version = '1.0.0' }
}
Invoke-Mcp 'notifications/initialized' $null -Notify | Out-Null
Write-Host ("已连接 {0} v{1}" -f $init.result.serverInfo.name, $init.result.serverInfo.version) -ForegroundColor DarkGray

# ---- 列工具 ----
if ($List -or -not $Tool) {
    $tools = (Invoke-Mcp 'tools/list' @{}).result.tools
    Write-Host "`n工具数: $($tools.Count)`n" -ForegroundColor Cyan
    foreach ($t in $tools) {
        $desc = ($t.description -split '\.')[0]
        Write-Host ("  {0,-30} {1}" -f $t.name, $desc)
    }
    return
}

# ---- 调工具 ----
$argObj = if ($Args -and $Args.Trim() -ne '') { $Args | ConvertFrom-Json -AsHashtable } else { @{} }
$res = Invoke-Mcp 'tools/call' @{ name = $Tool; arguments = $argObj }

if ($Raw) { $res | ConvertTo-Json -Depth 20; return }
if ($res.error) { Write-Host "JSON-RPC 错误: $($res.error.message)" -ForegroundColor Red; return }

$isErr = $res.result.isError
$text  = ($res.result.content | ForEach-Object { $_.text }) -join "`n"
if ($isErr) { Write-Host "工具返回错误:" -ForegroundColor Red }
Write-Host $text

if ($res.result.structuredContent -and -not $isErr) {
    Write-Host "`n--- structuredContent ---" -ForegroundColor DarkGray
    $res.result.structuredContent | ConvertTo-Json -Depth 12
}
