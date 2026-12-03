#Requires -Version 7.0
# adb-ui.ps1 — 通用 Android UI 驱动库（读屏 / 查找 / 点击 / 滑动 / 输入 / 截图 / 录屏）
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
$script:ScreenW  = 1080
$script:ScreenH  = 2400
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
        $lines = @((& $script:AdbExe devices) -split "`r?`n" | Where-Object { $_ -match '\sdevice$' })
        if ($lines.Count -eq 0) { throw "没有在线设备。检查 USB 连接与「USB 调试」授权。" }
        $Serial = ($lines[0].Trim() -split '\s+')[0]
    }
    $script:Serial = $Serial

    # 优先读取 Override size（切换分辨率/折叠屏时 uiautomator 与 input tap 均基于逻辑尺寸）
    $size = (& $script:AdbExe -s $script:Serial shell "wm size") -join "`n"
    if ($size -match 'Override size:\s*(\d+)x(\d+)') {
        $script:ScreenW = [int]$Matches[1]
        $script:ScreenH = [int]$Matches[2]
    } elseif ($size -match 'Physical size:\s*(\d+)x(\d+)' -or $size -match '(\d+)x(\d+)') {
        $script:ScreenW = [int]$Matches[1]
        $script:ScreenH = [int]$Matches[2]
    }

    Write-Host ("adb-ui 就绪: adb={0} device={1} screen={2}x{3}" -f `
        $script:AdbExe, $script:Serial, $script:ScreenW, $script:ScreenH) -ForegroundColor DarkGray
}

function Invoke-Adb {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$AdbArgs)
    if (-not $script:AdbExe -or -not $script:Serial) {
        throw "adb-ui 尚未初始化，请先调用 Initialize-AdbUi。"
    }
    & $script:AdbExe -s $script:Serial @AdbArgs
}

function Get-AdbScreenSize { return @{ w = $script:ScreenW; h = $script:ScreenH } }

# ---------- 读屏 ----------

function Get-Ui {
    param(
        [int]$Retry = 3,
        [switch]$Compressed
    )
    $flag = if ($Compressed) { '--compressed ' } else { '' }
    for ($i = 0; $i -lt $Retry; $i++) {
        $script:DumpSeq++
        $remote = "/data/local/tmp/_ui_$($script:DumpSeq).xml"
        $local  = Join-Path $env:TEMP ("_adb_ui_{0}_{1}.xml" -f $PID, $script:DumpSeq)
        try {
            $dumpOut = (Invoke-Adb shell "uiautomator dump $flag$remote" 2>&1) -join "`n"
            if ($dumpOut -match 'dumped to:') {
                Invoke-Adb pull $remote $local 2>&1 | Out-Null
                if (Test-Path $local) {
                    $raw = [IO.File]::ReadAllText($local, [Text.Encoding]::UTF8)
                    if ($raw -and $raw.Length -gt 100) {
                        try { return [xml]$raw } catch { }
                    }
                }
            }
        }
        finally {
            Invoke-Adb shell "rm -f $remote" 2>&1 | Out-Null
            if (Test-Path $local) { Remove-Item $local -Force -ErrorAction SilentlyContinue }
        }
        # 息屏或动画中 dump 会失败
        Invoke-Adb shell "input keyevent KEYCODE_WAKEUP" 2>&1 | Out-Null
        Start-Sleep -Milliseconds 1200
    }
    return $null
}

function Get-NodeLabel {
    param($Node)
    if (-not $Node) { return '' }
    $t = $Node.GetAttribute('text')
    if ($t) { return $t }
    $d = $Node.GetAttribute('content-desc')
    if ($d) { return $d }
    return ''
}

function Get-UiNodes {
    [CmdletBinding()]
    param(
        [Parameter(ValueFromPipeline = $true)]$Doc,
        [switch]$IncludeResourceIdOnly
    )
    process {
        if (-not $Doc) { return @() }
        if ($IncludeResourceIdOnly) {
            return $Doc.SelectNodes("//node[@text!='' or @content-desc!='' or @resource-id!='']")
        }
        # 同时覆盖 text 与 content-desc（小程序/WebView/图标按钮常把文案放 content-desc）
        return $Doc.SelectNodes("//node[@text!='' or @content-desc!='']")
    }
}

function Show-UiText {
    [CmdletBinding()]
    param(
        [Parameter(ValueFromPipeline = $true)]$Doc,
        [switch]$ShowId
    )
    process {
        if (-not $Doc) { Write-Host "(读屏失败)" -ForegroundColor Red; return }
        Get-UiNodes -Doc $Doc -IncludeResourceIdOnly:$ShowId | ForEach-Object {
            $b = $_.GetAttribute('bounds')
            if ($b -match '\[(\d+),(\d+)\]\[(\d+),(\d+)\]') {
                $cx = [int](([int]$Matches[1] + [int]$Matches[3]) / 2)
                $cy = [int](([int]$Matches[2] + [int]$Matches[4]) / 2)
                $t = $_.GetAttribute('text')
                $d = $_.GetAttribute('content-desc')
                $label = if ($t) { $t } elseif ($d) { "[desc] $d" } else { '' }
                $idPart = ''
                if ($ShowId) {
                    $rid = $_.GetAttribute('resource-id')
                    if ($rid) { $idPart = "  id=$rid" }
                }
                if ($label -or $idPart) {
                    Write-Host ("{0,-40} @({1},{2}){3}" -f $label, $cx, $cy, $idPart)
                }
            }
        }
    }
}

function Get-UiText {
    [CmdletBinding()]
    param(
        [Parameter(ValueFromPipeline = $true)]$Doc
    )
    process {
        if (-not $Doc) { return '' }
        (Get-UiNodes -Doc $Doc | ForEach-Object { Get-NodeLabel $_ } | Where-Object { $_ }) -join ' | '
    }
}

# ---------- 查找 ----------

function Find-UiNode {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)][string]$Pattern,
        [Parameter(ValueFromPipeline = $true)]$Doc,
        [string]$ResourceId,
        [int]$MinY = -1,
        [int]$MaxY = -1,
        [switch]$Last
    )
    process {
        if (-not $Pattern -and -not $ResourceId) {
            throw "Find-UiNode 需要至少提供 -Pattern 或 -ResourceId。"
        }
        $targetDoc = if ($Doc) { $Doc } else { Get-Ui }
        if (-not $targetDoc) { return $null }

        $items = @()
        $nodes = Get-UiNodes -Doc $targetDoc -IncludeResourceIdOnly:([bool]$ResourceId)
        foreach ($n in $nodes) {
            $t   = $n.GetAttribute('text')
            $d   = $n.GetAttribute('content-desc')
            $rid = $n.GetAttribute('resource-id')

            if ($Pattern) {
                $hitText = ($t -and ($t -match $Pattern))
                $hitDesc = ($d -and ($d -match $Pattern))
                if (-not ($hitText -or $hitDesc)) { continue }
            }
            if ($ResourceId -and (-not $rid -or $rid -notmatch $ResourceId)) { continue }

            $b = $n.GetAttribute('bounds')
            if ($b -notmatch '\[(\d+),(\d+)\]\[(\d+),(\d+)\]') { continue }
            $l = [int]$Matches[1]; $top = [int]$Matches[2]; $r = [int]$Matches[3]; $bot = [int]$Matches[4]
            $cy = [int](($top + $bot) / 2)
            if ($MinY -ge 0 -and $cy -lt $MinY) { continue }
            if ($MaxY -ge 0 -and $cy -gt $MaxY) { continue }

            $label = if ($t) { $t } else { $d }
            $items += [pscustomobject]@{
                text       = $label
                rawText    = $t
                desc       = $d
                resourceId = $rid
                x          = [int](($l + $r) / 2)
                y          = $cy
                left       = $l
                top        = $top
                right      = $r
                bottom     = $bot
            }
        }
        if ($items.Count -eq 0) { return $null }
        if ($Last) { return $items[$items.Count - 1] }
        return $items[0]
    }
}

function Test-UiText {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)][string]$Pattern,
        [Parameter(ValueFromPipeline = $true)]$Doc,
        [string]$ResourceId,
        [int]$MinY = -1,
        [int]$MaxY = -1
    )
    process {
        return [bool](Find-UiNode -Doc $Doc -Pattern $Pattern -ResourceId $ResourceId -MinY $MinY -MaxY $MaxY)
    }
}

# ---------- 动作 ----------

function Tap-Ui {
    param([int]$X, [int]$Y)
    Invoke-Adb shell "input tap $X $Y" 2>&1 | Out-Null
}

function Tap-UiText {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)][string]$Pattern,
        [Parameter(ValueFromPipeline = $true)]$Doc,
        [string]$ResourceId,
        [int]$MinY = -1,
        [int]$MaxY = -1,
        [switch]$Last,
        [int]$WaitMs = 900
    )
    process {
        $n = Find-UiNode -Doc $Doc -Pattern $Pattern -ResourceId $ResourceId -MinY $MinY -MaxY $MaxY -Last:$Last
        if (-not $n) { return $false }
        Tap-Ui -X $n.x -Y $n.y
        if ($WaitMs -gt 0) { Start-Sleep -Milliseconds $WaitMs }
        return $true
    }
}

function Swipe-Ui {
    param([int]$X1, [int]$Y1, [int]$X2, [int]$Y2, [int]$DurationMs = 300)
    Invoke-Adb shell "input swipe $X1 $Y1 $X2 $Y2 $DurationMs" 2>&1 | Out-Null
}

function Swipe-UiDirection {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('Up', 'Down', 'Left', 'Right')][string]$Direction,
        [double]$DistanceRatio = 0.45,
        [int]$DurationMs = 320
    )
    $cx = [int]($script:ScreenW / 2)
    $cy = [int]($script:ScreenH / 2)
    $dx = [int]($script:ScreenW * $DistanceRatio / 2)
    $dy = [int]($script:ScreenH * $DistanceRatio / 2)
    switch ($Direction) {
        'Up'    { Swipe-Ui -X1 $cx        -Y1 ($cy + $dy) -X2 $cx        -Y2 ($cy - $dy) -DurationMs $DurationMs }
        'Down'  { Swipe-Ui -X1 $cx        -Y1 ($cy - $dy) -X2 $cx        -Y2 ($cy + $dy) -DurationMs $DurationMs }
        'Left'  { Swipe-Ui -X1 ($cx + $dx) -Y1 $cy        -X2 ($cx - $dx) -Y2 $cy        -DurationMs $DurationMs }
        'Right' { Swipe-Ui -X1 ($cx - $dx) -Y1 $cy        -X2 ($cx + $dx) -Y2 $cy        -DurationMs $DurationMs }
    }
}

function Scroll-ToText {
    param(
        [Parameter(Mandatory = $true, Position = 0)][string]$Pattern,
        [ValidateSet('Up', 'Down', 'Left', 'Right')][string]$Direction = 'Up',
        [int]$MaxSwipes = 8,
        [int]$WaitMs = 700
    )
    for ($i = 0; $i -le $MaxSwipes; $i++) {
        $d = Get-Ui -Retry 1
        if ($d -and (Test-UiText -Doc $d -Pattern $Pattern)) { return $d }
        if ($i -lt $MaxSwipes) {
            Swipe-UiDirection -Direction $Direction
            Start-Sleep -Milliseconds $WaitMs
        }
    }
    return $null
}

function Input-UiText {
    param(
        [Parameter(Mandatory = $true, Position = 0)][string]$Text
    )
    # adb shell input text 仅支持 ASCII；中文/Unicode 会被静默丢弃或乱码
    if ($Text -match '[^\x20-\x7E]') {
        throw "adb shell input text 不支持中文或非 ASCII 字符。请改用 AutoJs6 MCP 写入剪贴板后粘贴（script_run: setClip(...) + Press-Key 279）或使用 AutoJs6 setText() / ADBKeyboard。"
    }
    # 空格转为 %s，并对 POSIX shell 元字符加转义
    $escaped = $Text -replace '([\\"&|;<>()$`''*?\[\]#~=%])', '\$1'
    $escaped = $escaped -replace ' ', '%s'
    Invoke-Adb shell "input text $escaped" 2>&1 | Out-Null
}

function Press-Key   { param([Parameter(Mandatory = $true)][int]$KeyCode) Invoke-Adb shell "input keyevent $KeyCode" 2>&1 | Out-Null }
function Press-Back  { Press-Key 4 }
function Press-Home  { Press-Key 3 }
function Press-Enter { Press-Key 66 }

function Start-App {
    param(
        [Parameter(Mandatory = $true)][string]$Package,
        [string]$Activity
    )
    if ($Activity) {
        Invoke-Adb shell "am start -n $Package/$Activity" 2>&1 | Out-Null
    } else {
        Invoke-Adb shell "monkey -p $Package -c android.intent.category.LAUNCHER 1" 2>&1 | Out-Null
    }
}

function Stop-App {
    param([Parameter(Mandatory = $true)][string]$Package)
    Invoke-Adb shell "am force-stop $Package" 2>&1 | Out-Null
}

function Set-StayAwake {
    param([ValidateSet('usb', 'true', 'false')][string]$Mode = 'usb')
    Invoke-Adb shell "svc power stayon $Mode" 2>&1 | Out-Null
}

# ---------- 等待与状态 ----------

function Wait-UiText {
    param(
        [Parameter(Mandatory = $true, Position = 0)][string]$Pattern,
        [int]$TimeoutSec = 15,
        [int]$IntervalMs = 800,
        [string]$ResourceId
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $d = Get-Ui -Retry 1
        if ($d -and (Test-UiText -Doc $d -Pattern $Pattern -ResourceId $ResourceId)) { return $d }
        Start-Sleep -Milliseconds $IntervalMs
    }
    return $null
}

function Get-TopActivity {
    $o = (Invoke-Adb shell "dumpsys activity activities") -join "`n"
    foreach ($re in @(
            'topResumedActivity=ActivityRecord\{\S+\s+\S+\s+([A-Za-z0-9_\.]+/[A-Za-z0-9_\.\$]+)',
            'mResumedActivity[:=]\s*ActivityRecord\{\S+\s+\S+\s+([A-Za-z0-9_\.]+/[A-Za-z0-9_\.\$]+)',
            'ResumedActivity:\s*ActivityRecord\{\S+\s+\S+\s+([A-Za-z0-9_\.]+/[A-Za-z0-9_\.\$]+)'
        )) {
        if ($o -match $re) { return $Matches[1] }
    }
    return ''
}

# ---------- 截图、Dump 与录屏 ----------

function Save-Screenshot {
    param([string]$LocalPath = '.\screen.png')
    $remote = "/data/local/tmp/_cap_$($PID)_$(Get-Date -Format 'HHmmss').png"
    try {
        Invoke-Adb shell "screencap -p $remote" 2>&1 | Out-Null
        Invoke-Adb pull $remote $LocalPath 2>&1 | Out-Null
        if (Test-Path $LocalPath) { return (Resolve-Path $LocalPath).Path }
        return $null
    }
    finally {
        Invoke-Adb shell "rm -f $remote" 2>&1 | Out-Null
    }
}

function Save-UiDump {
    param(
        [string]$Prefix = ('.\dump_' + (Get-Date -Format 'yyyyMMdd_HHmmss')),
        $Doc
    )
    $targetDoc = if ($Doc) { $Doc } else { Get-Ui -Retry 1 }
    $xmlPath = "$Prefix.xml"
    $pngPath = "$Prefix.png"
    if ($targetDoc) {
        [IO.File]::WriteAllText($xmlPath, $targetDoc.OuterXml, [Text.Encoding]::UTF8)
    }
    $savedPng = Save-Screenshot -LocalPath $pngPath
    Write-Host "现场已保存: xml=$(if ($targetDoc) { $xmlPath } else { '(无)' })  png=$(if ($savedPng) { $pngPath } else { '(无)' })" -ForegroundColor DarkYellow
    return [pscustomobject]@{
        xml      = if ($targetDoc) { $xmlPath } else { $null }
        png      = $savedPng
        activity = Get-TopActivity
    }
}

function Start-Recording {
    param(
        [string]$DevicePath = "/sdcard/ui_run.mp4",
        [int]$TimeLimitSec = 180,
        [int]$BitRate = 8000000
    )
    if ($TimeLimitSec -gt 180) {
        Write-Warning "Android screenrecord 上限 180 秒，已自动截断为 180。"
        $TimeLimitSec = 180
    }
    $job = Start-Job -ArgumentList $script:AdbExe, $script:Serial, $DevicePath, $TimeLimitSec, $BitRate {
        param($a, $s, $p, $t, $b)
        & $a -s $s shell "screenrecord --bit-rate $b --time-limit $t $p"
    }
    Start-Sleep -Milliseconds 800
    Write-Host "录屏开始 → $DevicePath (上限 ${TimeLimitSec}s)" -ForegroundColor DarkGray
    return $job
}

function Stop-Recording {
    param(
        $Job,
        [string]$DevicePath = "/sdcard/ui_run.mp4",
        [string]$LocalPath = ".\ui_run.mp4",
        [switch]$KeepOnDevice
    )
    Invoke-Adb shell "pkill -INT screenrecord" 2>&1 | Out-Null
    if ($Job) {
        Wait-Job $Job -Timeout 10 | Out-Null
        Stop-Job $Job -ErrorAction SilentlyContinue
        Remove-Job $Job -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Milliseconds 800
    & $script:AdbExe -s $script:Serial pull $DevicePath $LocalPath 2>&1 | Out-Null
    if (-not $KeepOnDevice) {
        Invoke-Adb shell "rm -f $DevicePath" 2>&1 | Out-Null
    }
    if (Test-Path $LocalPath) {
        $bytes = [IO.File]::ReadAllBytes($LocalPath)
        $mb = [math]::Round($bytes.Length / 1MB, 2)
        $ascii = [Text.Encoding]::ASCII.GetString($bytes)
        $valid = ($ascii -match 'ftyp') -and ($ascii -match 'moov')
        if (-not $valid) {
            Write-Warning "录屏文件可能损坏（缺少 ftyp/moov 索引，播放器可能打不开）: $LocalPath"
        } else {
            Write-Host "录屏完成 → $LocalPath ($mb MB, mp4 索引正常)" -ForegroundColor DarkGray
        }
        return $LocalPath
    }
    return $null
}
