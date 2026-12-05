<#
  Chat Voice Sender - 无人值守模式（给脚本 / AI 机器人 / HTTP 服务调用）

  流程：
    1. 处理音频（默认清晰度优化）
    2. 记录当前占麦情况，把默认麦克风切到虚拟声卡
    3. 等你指定的软件开始录音（检测 Windows 音频会话）
    4. 切扬声器、播放
    5. 还原设备

  用法：
    powershell -ExecutionPolicy Bypass -File Send-Voice-Auto.ps1 -Path "D:\voice.wav"
    powershell -ExecutionPolicy Bypass -File Send-Voice-Auto.ps1 -Path x.wav -App qq -Json
    powershell -ExecutionPolicy Bypass -File Send-Voice-Auto.ps1 -Path x.wav -KeepMic

  退出码：0 成功 / 1 出错 / 2 等待超时 / 3 被取消
#>
param(
    [Parameter(Mandatory = $true)][string]$Path,
    [string]$App = 'auto',
    [switch]$NoOptimize,
    [int]$TimeoutSec = 120,
    [string]$StatusFile = '',
    [string]$CancelFile = '',
    [switch]$KeepMic,          # 播完继续等录音结束再还原麦克风（默认播完 0.7 秒就还原）
    [switch]$Beep,             # 播放结束响一声提示音
    [switch]$Json
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'WeChatAudio.psm1') -Force

$script:Status = [ordered]@{
    ok        = $false
    phase     = 'starting'
    app       = $App
    file      = $Path
    duration  = 0
    detectedMs = $null
    playedMs  = $null
    error     = $null
    startedAt = (Get-Date).ToString('o')
}

function Write-Status {
    if (-not $StatusFile) { return }
    $script:Status.updatedAt = (Get-Date).ToString('o')
    try {
        ($script:Status | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $StatusFile -Encoding UTF8
    } catch { }
}

function Set-Phase([string]$phase) {
    $script:Status.phase = $phase
    Write-Status
}

$tmp = Join-Path $env:TEMP ("chat_voice_" + [guid]::NewGuid().ToString('N') + ".wav")
$sw = [Diagnostics.Stopwatch]::StartNew()

try {
    Set-Phase 'preparing'
    Assert-Prerequisites
    if (-not (Test-Path -LiteralPath $Path)) { throw "找不到文件：$Path" }

    $profile = Resolve-ChatApp -Id $App

    if ($NoOptimize) {
        [void](Convert-ToWav -Path $Path -OutPath $tmp)
    } else {
        $r = Optimize-ForWeChat -Path $Path -OutPath $tmp
        $script:Status.lufs = $r.OutLufs
        $script:Status.peakDb = $r.OutPeakDb
    }

    $dur = Get-MediaDuration -Path $tmp
    $script:Status.duration = [math]::Round($dur, 2)

    # 记录 baseline，再切麦克风
    $baseline = Get-RecordingBaseline
    Set-CableRecording

    Set-Phase 'waiting'
    $waitSw = [Diagnostics.Stopwatch]::StartNew()
    $hit = $null
    while ($waitSw.Elapsed.TotalSeconds -lt $TimeoutSec) {
        if ($CancelFile -and (Test-Path -LiteralPath $CancelFile)) {
            $script:Status.error = 'cancelled'
            Set-Phase 'cancelled'
            exit 3
        }
        $hit = Test-RecordingStarted -ProcessNames $profile.processes -BaselinePids $baseline
        if ($hit) { break }
        Start-Sleep -Milliseconds 150
    }

    if (-not $hit) {
        $script:Status.error = "等不到 $($profile.name) 开始录音（$TimeoutSec 秒）"
        Set-Phase 'timeout'
        Restore-DefaultDevices
        exit 2
    }

    $script:Status.detectedMs = [int]$sw.Elapsed.TotalMilliseconds
    $script:Status.detectedBy = $hit.ProcessName
    Set-Phase 'playing'

    Set-CablePlayback
    $player = New-Object System.Media.SoundPlayer $tmp
    $player.Play()
    Start-Sleep -Milliseconds ([int]($dur * 1000) + 300)

    # 播完先还原扬声器（这样提示音不会进麦克风）
    Restore-DefaultPlayback
    if ($Beep) { try { [System.Media.SystemSounds]::Asterisk.Play() } catch { } }

    $script:Status.playedMs = [int]$sw.Elapsed.TotalMilliseconds
    Set-Phase 'played'

    if ($KeepMic) {
        # 等对方停止录音再还原麦克风
        $quiet = 0
        $stopSw = [Diagnostics.Stopwatch]::StartNew()
        while ($stopSw.Elapsed.TotalSeconds -lt 60) {
            if (Test-RecordingStarted -ProcessNames $profile.processes -BaselinePids $baseline) {
                $quiet = 0
            } else {
                $quiet++
                if ($quiet -ge 3) { break }
            }
            Start-Sleep -Milliseconds 200
        }
    } else {
        Start-Sleep -Milliseconds 700
    }

    Restore-DefaultDevices
    $script:Status.ok = $true
    Set-Phase 'done'

    if ($Json) {
        ($script:Status | ConvertTo-Json -Depth 5)
    } else {
        Write-Host ("完成：{0} 秒音频已送进{1}" -f $script:Status.duration, $profile.name) -ForegroundColor Green
    }
    exit 0
}
catch {
    $script:Status.error = $_.Exception.Message
    Set-Phase 'error'
    try { Restore-DefaultDevices } catch { }
    if ($Json) { ($script:Status | ConvertTo-Json -Depth 5) } else { Write-Host ("失败：" + $_.Exception.Message) -ForegroundColor Red }
    exit 1
}
finally {
    Remove-Item $tmp -ErrorAction SilentlyContinue
    Write-Status
}
