# adb-ui.ps1 — 通用 Android UI 驱动库（读屏 / 查找 / 点击 / 等待 / 录屏）
#
# 用法:
#   . .\scripts\adb-ui.ps1
#   Initialize-AdbUi                      # 自动选第一台在线设备
#   Initialize-AdbUi -Serial <serial>     # 指定设备
#
# 设计要点: 点击一律走 `adb shell input tap`（系统级注入），
#          因为无障碍注入的手势会被微信小程序等 App 过滤掉。

$script:AdbExe   = $null
$script:Serial   = $null
$script:ScreenW  = 1220
$script:ScreenH  = 2656
$script:DumpSeq  = 0

function Resolve-AdbPath {
    $c = Get-Command adb -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }

    $cands = @()
    if ($env:ANDROID_HOME)      { $cands += (Join-Path $env:ANDROID_HOME 'platform-tools\adb.exe') }
    if ($env:ANDROID_SDK_ROOT)  { $cands += (Join-Path $env:ANDROID_SDK_ROOT 'platform-tools\adb.exe') }
    if ($env:LOCALAPPDATA)      { $cands += (Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe') }
    $cands += 'C:\Android\platform-tools\adb.exe'
    $cands += 'C:\platform-tools\adb.exe'
    foreach ($p in $cands) { if ($p -and (Test-Path $p)) { return $p } }

    throw "找不到 adb.exe。请安装 Android platform-tools，或把 adb 加入 PATH，或显式传 -AdbPath。"
}

function Initialize-AdbUi {
    param(
        [string]$Serial,
        [string]$AdbPath
    )
    $script:AdbExe = if ($AdbPath) { $AdbPath } else { Resolve-AdbPath }

    if (-not $Serial) {
        $out = (& $script:AdbExe devices) -join "`n"
        $lines = $out -split "`n" | Where-Object { $_ -match '\sdevice$' }
        if (-not $lines) { throw "没有在线设备。检查 USB 连接与「USB 调试」授权。" }
        $Serial = ($lines[0] -split '\s+')[0]
    }
    $script:Serial = $Serial

    $size = (& $script:AdbExe -s $script:Serial shell "wm size") -join ''
    if ($size -match '(\d+)x(\d+)') {
        $script:ScreenW = [int]$Matches[1]
        $script:ScreenH = [int]$Matches[2]
    }

    Write-Host ("adb-ui 就绪: adb={0} device={1} screen={2}x{3}" -f `
        $script:AdbExe, $script:Serial, $script:ScreenW, $script:ScreenH) -ForegroundColor DarkGray
}

function Invoke-Adb {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Args)
    & $script:AdbExe -s $script:Serial @Args
}

function Get-AdbScreenSize { return @{ w = $script:ScreenW; h = $script:ScreenH } }

# ---------- 读屏 ----------

function Get-Ui {
    param([int]$Retry = 3)
    for ($i = 0; $i -lt $Retry; $i++) {
        $script:DumpSeq++
        $tmp = "/sdcard/_ui_$($script:DumpSeq).xml"
        Invoke-Adb shell "uiautomator dump $tmp" 2>&1 | Out-Null
        $raw = (Invoke-Adb shell "cat $tmp") -join ''
        Invoke-Adb shell "rm -f $tmp" 2>&1 | Out-Null
        if ($raw -and $raw.Length -gt 100) {
            try { return [xml]$raw } catch { }
        }
        # 息屏或动画中 dump 会失败
        Invoke-Adb shell "input keyevent KEYCODE_WAKEUP" 2>&1 | Out-Null
        Start-Sleep -Milliseconds 1200
    }
    return $null
}

function Get-UiNodes {
    param($Doc)
    if (-not $Doc) { return @() }
    $Doc.SelectNodes("//node[@text!='']")
}

function Show-UiText {
    param($Doc)
    if (-not $Doc) { Write-Host "(读屏失败)" -ForegroundColor Red; return }
    Get-UiNodes $Doc | ForEach-Object {
        $b = $_.bounds
        if ($b -match '\[(\d+),(\d+)\]\[(\d+),(\d+)\]') {
            $cx = [int](([int]$Matches[1] + [int]$Matches[3]) / 2)
            $cy = [int](([int]$Matches[2] + [int]$Matches[4]) / 2)
            Write-Host ("{0,-40} @({1},{2})" -f $_.text, $cx, $cy)
        }
    }
}

function Get-UiText {
    param($Doc)
    if (-not $Doc) { return '' }
    (Get-UiNodes $Doc | ForEach-Object { $_.text }) -join ' | '
}

# ---------- 查找 ----------

function Find-UiNode {
    param(
        $Doc,
        [Parameter(Mandatory = $true)][string]$Pattern,
        [int]$MinY = -1,
        [int]$MaxY = -1,
        [switch]$Last
    )
    if (-not $Doc) { return $null }
    $items = @()
    foreach ($n in (Get-UiNodes $Doc)) {
        if ($n.text -notmatch $Pattern) { continue }
        if ($n.bounds -notmatch '\[(\d+),(\d+)\]\[(\d+),(\d+)\]') { continue }
        $l = [int]$Matches[1]; $t = [int]$Matches[2]; $r = [int]$Matches[3]; $b = [int]$Matches[4]
        $cy = [int](($t + $b) / 2)
        if ($MinY -ge 0 -and $cy -lt $MinY) { continue }
        if ($MaxY -ge 0 -and $cy -gt $MaxY) { continue }
        $items += [pscustomobject]@{
            text = $n.text; x = [int](($l + $r) / 2); y = $cy
            left = $l; top = $t; right = $r; bottom = $b
        }
    }
    if ($items.Count -eq 0) { return $null }
    if ($Last) { return $items[$items.Count - 1] }
    return $items[0]
}

function Test-UiText {
    param($Doc, [string]$Pattern)
    return [bool](Find-UiNode -Doc $Doc -Pattern $Pattern)
}

# ---------- 动作 ----------

function Tap-Ui {
    param([int]$X, [int]$Y)
    Invoke-Adb shell "input tap $X $Y" 2>&1 | Out-Null
}

function Tap-UiText {
    param(
        $Doc,
        [Parameter(Mandatory = $true)][string]$Pattern,
        [int]$MinY = -1,
        [int]$MaxY = -1,
        [int]$WaitMs = 900
    )
    $n = Find-UiNode -Doc $Doc -Pattern $Pattern -MinY $MinY -MaxY $MaxY
    if (-not $n) { return $false }
    Tap-Ui -X $n.x -Y $n.y
    Start-Sleep -Milliseconds $WaitMs
    return $true
}

function Swipe-Ui {
    param([int]$X1, [int]$Y1, [int]$X2, [int]$Y2, [int]$DurationMs = 300)
    Invoke-Adb shell "input swipe $X1 $Y1 $X2 $Y2 $DurationMs" 2>&1 | Out-Null
}

function Press-Back { Invoke-Adb shell "input keyevent 4" 2>&1 | Out-Null }

# ---------- 等待 ----------

function Wait-UiText {
    param(
        [Parameter(Mandatory = $true)][string]$Pattern,
        [int]$TimeoutSec = 15,
        [int]$IntervalMs = 800
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $d = Get-Ui -Retry 1
        if ($d -and (Test-UiText -Doc $d -Pattern $Pattern)) { return $d }
        Start-Sleep -Milliseconds $IntervalMs
    }
    return $null
}

function Get-TopActivity {
    $o = (Invoke-Adb shell "dumpsys activity activities") -join "`n"
    if ($o -match 'topResumedActivity=ActivityRecord\{\S+\s+\S+\s+([A-Za-z0-9_\.]+/[A-Za-z0-9_\.\$]+)') {
        return $Matches[1]
    }
    return ''
}

# ---------- 录屏 ----------

function Start-Recording {
    param(
        [string]$DevicePath = "/sdcard/ui_run.mp4",
        [int]$TimeLimitSec = 180,
        [int]$BitRate = 8000000
    )
    $job = Start-Job -ArgumentList $script:AdbExe, $script:Serial, $DevicePath, $TimeLimitSec, $BitRate {
        param($a, $s, $p, $t, $b)
        & $a -s $s shell "screenrecord --bit-rate $b --time-limit $t $p"
    }
    Start-Sleep -Milliseconds 800
    Write-Host "录屏开始 → $DevicePath (上限 ${TimeLimitSec}s)" -ForegroundColor DarkGray
    return $job
}

function Stop-Recording {
    param($Job, [string]$DevicePath = "/sdcard/ui_run.mp4", [string]$LocalPath = ".\ui_run.mp4")
    Invoke-Adb shell "pkill -INT screenrecord" 2>&1 | Out-Null
    if ($Job) {
        Wait-Job $Job -Timeout 10 | Out-Null
        Stop-Job $Job -ErrorAction SilentlyContinue
        Remove-Job $Job -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Milliseconds 800
    & $script:AdbExe -s $script:Serial pull $DevicePath $LocalPath 2>&1 | Out-Null
    if (Test-Path $LocalPath) {
        $mb = [math]::Round((Get-Item $LocalPath).Length / 1MB, 2)
        Write-Host "录屏完成 → $LocalPath ($mb MB)" -ForegroundColor DarkGray
        return $LocalPath
    }
    return $null
}
