#Requires -Version 7.0
# popmart-order.ps1 — 示例: 小程序内随机挑商品 → 下单 → 停在支付页
#
# 这是「五步法」的完整示范，换成别的 App/小程序时按同样结构改写即可。
# 只操作自己的账号与设备；支付环节由人完成，脚本不碰密码。
#
# 用法（脚本会自动载入并初始化 scripts/adb-ui.ps1）:
#   pwsh -File .\examples\popmart-order.ps1                 # 停在支付页
#   pwsh -File .\examples\popmart-order.ps1 -StopAt confirm # 停在确认订单页
#   pwsh -File .\examples\popmart-order.ps1 -Record         # 顺带录屏

param(
    [ValidateSet('pay', 'confirm')][string]$StopAt = 'pay',
    [string]$Serial,
    [switch]$Record,
    [int]$DetectTimeoutSec = 300
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

# 载入并初始化通用库
. (Join-Path $PSScriptRoot '..\scripts\adb-ui.ps1')
Initialize-AdbUi -Serial $Serial

$SC = Get-AdbScreenSize
$lo = [int]($SC.h * 0.15)
$hi = [int]($SC.h * 0.90)

function L($m)   { Write-Host ("[{0:HH:mm:ss}] {1}" -f (Get-Date), $m) }
function OK($m)  { Write-Host ("[{0:HH:mm:ss}] ✓ {1}" -f (Get-Date), $m) -ForegroundColor Green }
function BAD($m) { Write-Host ("[{0:HH:mm:ss}] ✗ {1}" -f (Get-Date), $m) -ForegroundColor Red }

# ---------- 1. 等入口 ----------
# 锚点必须「该界面独有」: 底部导航里的「在线抽盒」只在小程序内出现，
# 微信搜索结果页/聊天里都不会有。
function Wait-Entry {
    L "等待进入小程序（锚点: 底部导航「在线抽盒」）…"
    $deadline = (Get-Date).AddSeconds($DetectTimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $d = Get-Ui -Retry 1
        if ($d -and (Test-UiText -Doc $d -Pattern '^在线抽盒$')) { OK '已进入小程序'; return $d }
        Start-Sleep -Milliseconds 1200
    }
    return $null
}

# ---------- 2. 商品列表 ----------
function Get-ProductCards {
    param($Doc)
    $out = @()
    foreach ($n in (Get-UiNodes -Doc $Doc)) {
        $label = Get-NodeLabel $n
        if ($label -notmatch '^[¥￥]\s*\d+(?:\.\d+)?') { continue }
        $b = $n.GetAttribute('bounds')
        if ($b -notmatch '\[(\d+),(\d+)\]\[(\d+),(\d+)\]') { continue }
        $l = [int]$Matches[1]; $t = [int]$Matches[2]; $r = [int]$Matches[3]; $bot = [int]$Matches[4]
        $cy = [int](($t + $bot) / 2)
        if ($cy -lt $lo -or $cy -gt $hi) { continue }
        $out += [pscustomobject]@{ text = $label; x = [int](($l + $r) / 2); y = $cy }
    }
    return ,$out
}

function Ensure-ProductList {
    for ($i = 0; $i -lt 8; $i++) {
        $d = Get-Ui
        $cards = @(Get-ProductCards -Doc $d)
        if ($cards.Count -gt 0) { OK "商品列表就绪（可见 $($cards.Count) 个）"; return $d }
        L '没看到商品，点底部「商品」'
        Tap-UiText -Doc $d -Pattern '^商品$' -MinY ([int]($SC.h * 0.88)) | Out-Null
        Start-Sleep -Seconds 2
    }
    return $null
}

# ---------- 3. 进详情 ----------
function Enter-Detail {
    for ($i = 0; $i -lt 6; $i++) {
        Start-Sleep -Seconds 2
        $d = Get-Ui
        if (-not $d) { continue }
        if (Test-UiText -Doc $d -Pattern '^(立即购买|加入购物车)$') { OK '已进入详情页'; return $d }
        if (Tap-UiText -Doc $d -Pattern '^取消$') { continue }   # 关掉偶发弹窗
        L "详情页未就绪，重试 $i"
    }
    return $null
}

# ---------- 4. 规格 + 确认订单 ----------
function Do-Sku {
    $pickedSpec = $false
    for ($i = 0; $i -lt 12; $i++) {
        $d = Get-Ui
        if (-not $d) { continue }
        if (Test-UiText -Doc $d -Pattern '确认信息并支付|提交订单|立即支付') { OK '已到确认订单页'; return $d }

        if (Test-UiText -Doc $d -Pattern '选择规格|购买方式') {
            # 规格只选一次，选完后必须重新读屏再点「确定」，避免坐标漂移或原地打转
            if (-not $pickedSpec) {
                if (Tap-UiText -Doc $d -Pattern '^单个') {
                    $pickedSpec = $true
                    Start-Sleep -Milliseconds 700
                    $d = Get-Ui -Retry 1
                    if (-not $d) { continue }
                }
            }
            if (Tap-UiText -Doc $d -Pattern '^确定$' -MinY ([int]($SC.h * 0.5)) -Last) {
                Start-Sleep -Seconds 2
                continue
            }
        }
        Start-Sleep -Milliseconds 900
    }
    return $null
}

# ---------- 5. 停止条件 ----------
function Do-Confirm {
    param($Doc)
    if ($StopAt -eq 'confirm') { OK '按 -StopAt confirm 停在确认订单页'; return 'confirm' }

    if (Tap-UiText -Doc $Doc -Pattern '^确认信息并支付$') { }
    elseif (Tap-UiText -Doc $Doc -Pattern '^提交订单$') { }
    elseif (Tap-UiText -Doc $Doc -Pattern '^立即支付$') { }
    else { BAD '没找到提交按钮'; return $null }

    for ($i = 0; $i -lt 25; $i++) {
        Start-Sleep -Milliseconds 900

        # 支付弹层通常是无障碍读不到的原生覆盖层，只能靠 Activity 判定
        $act = Get-TopActivity
        if ($act -match 'WxaLiteAppTransparentLiteUI|PayUI|Wallet') {
            OK "★ 已到支付页面（Activity: $act），停止，不付款"
            return 'pay'
        }

        $d = Get-Ui -Retry 1
        if (-not $d) { continue }
        if (Test-UiText -Doc $d -Pattern '请确认收货信息') {
            Tap-UiText -Doc $d -Pattern '^确定$' -Last | Out-Null
            continue
        }
        if (Test-UiText -Doc $d -Pattern '请输入支付密码|确认付款|验证指纹') {
            OK '★ 已到支付页面（密码/生物识别），停止，不付款'
            return 'pay'
        }
    }
    BAD "支付页未识别（当前 Activity: $(Get-TopActivity)）"
    return $null
}

# ---------- 主流程 ----------
$rec = $null

try {
    $doc = Wait-Entry
    if (-not $doc) { BAD '入口未出现，退出'; Save-UiDump -Prefix '.\fail_entry' | Out-Null; exit 1 }

    # 确认进入小程序后再开录屏，避免 Wait-Entry 等待耗时把 180s 录屏上限耗尽
    if ($Record) { $rec = Start-Recording -DevicePath '/sdcard/order_run.mp4' -TimeLimitSec 180 }

    $doc = Ensure-ProductList
    if (-not $doc) { BAD '进不到商品列表，退出'; Save-UiDump -Prefix '.\fail_list' | Out-Null; exit 1 }

    $cards = @(Get-ProductCards -Doc $doc)
    $pick = $cards[(Get-Random -Minimum 0 -Maximum $cards.Count)]
    OK "随机选中 '$($pick.text)' @($($pick.x),$($pick.y))"
    Tap-Ui -X $pick.x -Y $pick.y

    $doc = Enter-Detail
    if (-not $doc) { BAD '详情页没打开，退出'; Save-UiDump -Prefix '.\fail_detail' | Out-Null; exit 1 }

    if (-not (Tap-UiText -Doc $doc -Pattern '^立即购买$')) {
        BAD '当前商品详情页未找到「立即购买」（可能售罄或仅支持加购），退出'
        Save-UiDump -Prefix '.\fail_buy_btn' -Doc $doc | Out-Null
        exit 1
    }
    Start-Sleep -Seconds 2

    $doc = Do-Sku
    if (-not $doc) { BAD '规格/确认订单页没走通，退出'; Save-UiDump -Prefix '.\fail_sku' | Out-Null; exit 1 }

    $r = Do-Confirm -Doc $doc
    if ($r) {
        OK "流程结束: $r"
    } else {
        BAD '流程中断'
        Save-UiDump -Prefix '.\fail_confirm' | Out-Null
        exit 1
    }
}
finally {
    if ($rec) { Stop-Recording -Job $rec -DevicePath '/sdcard/order_run.mp4' -LocalPath '.\order_run.mp4' | Out-Null }
}
