#Requires -Version 7.0
# mcp-client.ps1 — AutoJs6 MCP Server 客户端（Streamable HTTP）
#
# 用于「需要手机端执行」的场景: 跑 AutoJs6 脚本、截图、读设备信息、剪贴板/输入辅助。
# 注意: 小程序里的点按**不要**走这条路（无障碍手势会被过滤），用 adb-ui.ps1。
#
# 前置:
#   1. 手机装 AutoJs6 + MCP Server 插件，插件中心启用并在抽屉里打开「MCP 服务器」开关
#   2. USB 连接后: adb forward tcp:9637 tcp:9637
#   3. 令牌: 插件设置页 → 访问令牌 → 显示/复制
#
# 用法:
#   $env:AUTOJS6_MCP_TOKEN = '<token>'
#   pwsh -File .\scripts\mcp-client.ps1 -List
#   pwsh -File .\scripts\mcp-client.ps1 -Tool device_ping
#   pwsh -File .\scripts\mcp-client.ps1 -Tool script_run -ToolArgs '{"source":"toast(\"hi\")"}'

[CmdletBinding()]
param(
    [string]$Url        = "http://127.0.0.1:9637/mcp",
    [string]$Token      = $env:AUTOJS6_MCP_TOKEN,
    [string]$ClientName = "adb-ui-skill",
    [string]$Tool       = "",
    [Alias('Arguments')]
    [string]$ToolArgs   = "{}",
    [switch]$List,
    [switch]$Raw,
    [switch]$UseProxy,
    [int]$TimeoutSec    = 30
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

if (-not $Token) {
    throw "缺少令牌。设置环境变量 AUTOJS6_MCP_TOKEN，或用 -Token 传入（手机: MCP 插件设置 → 访问令牌 → 显示/复制）。"
}

$script:H = @{
    'Content-Type'  = 'application/json; charset=utf-8'
    'Accept'        = 'application/json, text/event-stream'
    'Authorization' = "Bearer $Token"
}
$script:Sid = $null
$script:Id  = 0

function Get-Utf8Content($resp) {
    if ($resp.RawContentStream -and $resp.RawContentStream.Length -gt 0) {
        $resp.RawContentStream.Position = 0
        $ms = [IO.MemoryStream]::new()
        $resp.RawContentStream.CopyTo($ms)
        return [Text.Encoding]::UTF8.GetString($ms.ToArray())
    }
    return [string]$resp.Content
}

function Read-McpResponse($resp, [int]$ExpectedId) {
    $text = (Get-Utf8Content $resp).Trim()
    if (-not $text) { return $null }

    $ct = [string]($resp.Headers['Content-Type'] | Select-Object -First 1)
    # 1) 服务端直接返回 application/json
    if ($ct -match 'application/json' -or $text.StartsWith('{')) {
        try { return ($text | ConvertFrom-Json) } catch { }
    }

    # 2) 服务端返回 text/event-stream（按空行拆事件，支持多行 data:，并按 id 匹配真正的结果）
    $parsed = @()
    foreach ($block in ($text -split "`r?`n`r?`n")) {
        $dataLines = @()
        foreach ($line in ($block -split "`r?`n")) {
            if ($line -match '^data:\s?(.*)$') { $dataLines += $Matches[1] }
        }
        if ($dataLines.Count -eq 0) { continue }
        $payload = ($dataLines -join "`n").Trim()
        if (-not $payload) { continue }
        try { $parsed += ($payload | ConvertFrom-Json) } catch { }
    }

    if ($parsed.Count -eq 0) { return $null }
    if ($ExpectedId -gt 0) {
        $matched = $parsed | Where-Object { $null -ne $_.id -and [int]$_.id -eq $ExpectedId } | Select-Object -Last 1
        if ($matched) { return $matched }
    }
    return $parsed[$parsed.Count - 1]
}

function Invoke-Mcp([string]$Method, $Params, [switch]$Notify) {
    $reqId = 0
    $msg = @{ jsonrpc = '2.0'; method = $Method }
    if (-not $Notify) {
        $script:Id++
        $reqId = $script:Id
        $msg.id = $reqId
    }
    if ($null -ne $Params) { $msg.params = $Params }

    $headers = @{} + $script:H
    if ($script:Sid) { $headers['Mcp-Session-Id'] = $script:Sid }

    $jsonBytes = [Text.Encoding]::UTF8.GetBytes(($msg | ConvertTo-Json -Depth 12 -Compress))
    $iwrParams = @{
        Uri                = $Url
        Method             = 'POST'
        Headers            = $headers
        Body               = $jsonBytes
        TimeoutSec         = $TimeoutSec
        SkipHttpErrorCheck = $true
    }
    if (-not $UseProxy) { $iwrParams['NoProxy'] = $true }

    $r = Invoke-WebRequest @iwrParams

    if ($r.Headers['Mcp-Session-Id']) {
        $script:Sid = [string]($r.Headers['Mcp-Session-Id'] | Select-Object -First 1)
    }
    if ($r.StatusCode -ge 400) {
        $errBody = Get-Utf8Content $r
        throw "HTTP $($r.StatusCode): $errBody"
    }
    if ($Notify) { return $null }
    return (Read-McpResponse -resp $r -ExpectedId $reqId)
}

function Close-McpSession {
    if (-not $script:Sid) { return }
    try {
        $headers = @{
            'Authorization'  = "Bearer $Token"
            'Mcp-Session-Id' = $script:Sid
        }
        $iwrParams = @{
            Uri                = $Url
            Method             = 'DELETE'
            Headers            = $headers
            TimeoutSec         = 5
            SkipHttpErrorCheck = $true
        }
        if (-not $UseProxy) { $iwrParams['NoProxy'] = $true }
        Invoke-WebRequest @iwrParams | Out-Null
    } catch { }
}

try {
    # ---- 建会话 ----
    $init = Invoke-Mcp 'initialize' @{
        protocolVersion = '2025-06-18'
        capabilities    = @{}
        clientInfo      = @{ name = $ClientName; version = '1.0.0' }
    }
    if (-not $init -or -not $init.result) {
        throw "MCP 初始化失败：未收到有效的 initialize 响应（请检查服务是否开启及 URL 是否正确: $Url）。"
    }
    Invoke-Mcp 'notifications/initialized' $null -Notify | Out-Null
    Write-Host ("已连接 {0} v{1}" -f $init.result.serverInfo.name, $init.result.serverInfo.version) -ForegroundColor DarkGray

    # ---- 列工具 ----
    if ($List -or -not $Tool) {
        $listRes = Invoke-Mcp 'tools/list' @{}
        if (-not $listRes -or -not $listRes.result) { throw "获取工具列表失败。" }
        $tools = @($listRes.result.tools)
        Write-Host "`n工具数: $($tools.Count)`n" -ForegroundColor Cyan
        foreach ($t in $tools) {
            $firstLine = (($t.description -split "`r?`n")[0]).Trim()
            if ($firstLine.Length -gt 72) { $firstLine = $firstLine.Substring(0, 72) + '…' }
            Write-Host ("  {0,-30} {1}" -f $t.name, $firstLine)
        }
        return
    }

    # ---- 调工具 ----
    $argObj = if ($ToolArgs -and $ToolArgs.Trim() -ne '') { $ToolArgs | ConvertFrom-Json -AsHashtable } else { @{} }
    $res = Invoke-Mcp 'tools/call' @{ name = $Tool; arguments = $argObj }

    if ($Raw) {
        $res | ConvertTo-Json -Depth 20
        if (-not $res -or $res.error -or $res.result.isError) { exit 1 }
        return
    }
    if (-not $res) {
        Write-Host "未收到有效响应" -ForegroundColor Red
        exit 1
    }
    if ($res.error) {
        Write-Host "JSON-RPC 错误: $($res.error.message)" -ForegroundColor Red
        exit 1
    }

    $isErr = [bool]$res.result.isError
    $text  = ($res.result.content | ForEach-Object { $_.text }) -join "`n"
    if ($isErr) { Write-Host "工具返回错误:" -ForegroundColor Red }
    if ($text)  { Write-Host $text }

    if ($res.result.structuredContent -and -not $isErr) {
        Write-Host "`n--- structuredContent ---" -ForegroundColor DarkGray
        $res.result.structuredContent | ConvertTo-Json -Depth 12
    }
    if ($isErr) { exit 1 }
}
finally {
    Close-McpSession
}
