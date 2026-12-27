# 端到端流程测试：假装微信开始录音（用 ffmpeg 占住 CABLE Output），
# 验证界面会「检测到录音 -> 自动播放 -> 播放结束提示 -> 录音停止后还原设备」
$ErrorActionPreference = 'Stop'
Import-Module AudioDeviceCmdlets
$initialPlayback = (Get-AudioDevice -Playback).ID
$initialRecording = (Get-AudioDevice -Recording).ID

function Test-DevicesRestored {
    (Get-AudioDevice -Playback).ID -eq $initialPlayback -and (Get-AudioDevice -Recording).ID -eq $initialRecording
}

$repo = Split-Path $PSScriptRoot -Parent
$ui   = Join-Path $repo 'src\VoiceSender.ps1'
$log  = Join-Path $env:TEMP 'wvs_flow.log'
$tone = Join-Path $env:TEMP 'wvs_flow_tone.wav'

& ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=440:duration=2" -ac 1 -ar 48000 $tone

$app = Start-Process -FilePath powershell -ArgumentList @(
    '-NoProfile','-ExecutionPolicy','Bypass','-File', $ui,
    '-PreloadFile', $tone,
    '-AutoFlow',
    '-PretendProcess', 'ffmpeg',
    '-FlowLog', $log,
    '-AutoClose', '45'
) -PassThru -WindowStyle Hidden

# 等界面起来并进入等待状态
Start-Sleep -Seconds 5

# 假装"微信开始录音"：ffmpeg 占住虚拟麦 6 秒
$rec = Start-Job -ScriptBlock {
    param($o)
    & ffmpeg -hide_banner -loglevel error -y -f dshow -i "audio=CABLE Output (VB-Audio Virtual Cable)" -t 6 $o
} -ArgumentList (Join-Path $env:TEMP 'wvs_flow_rec.wav')

$rec | Wait-Job -Timeout 30 | Out-Null
Remove-Job $rec -Force

# 等界面走完 awaitstop -> done
Start-Sleep -Seconds 10
try { $app.CloseMainWindow() | Out-Null } catch { }
Start-Sleep -Seconds 2
if (-not $app.HasExited) { Stop-Process -Id $app.Id -Force -ErrorAction SilentlyContinue }

Write-Host "`n---- 流程日志 ----" -ForegroundColor Cyan
if (Test-Path $log) {
    $flow = Get-Content $log
    $flow | ForEach-Object { "  $_" }
} else {
    Write-Host "  (没有日志)" -ForegroundColor Red
}

$steps = @('开始处理', 'waiting', 'detected', 'playing', 'ended', 'done')
$text = if (Test-Path $log) { Get-Content $log -Raw } else { '' }
$ok = $true
foreach ($s in $steps) {
    if ($text -notmatch [regex]::Escape($s)) {
        Write-Host ("  缺少步骤：{0}" -f $s) -ForegroundColor Red
        $ok = $false
    }
}

Write-Host "`n---- 设备状态 ----" -ForegroundColor Cyan
Import-Module AudioDeviceCmdlets
$nowPb = (Get-AudioDevice -Playback).Name
$nowRc = (Get-AudioDevice -Recording).Name
Write-Host ("  playback = {0}" -f $nowPb)
Write-Host ("  recording = {0}" -f $nowRc)
if (-not (Test-DevicesRestored)) {
    Write-Host "  [FAIL] 设备没还原" -ForegroundColor Red
    $ok = $false
}

Remove-Item $tone -ErrorAction SilentlyContinue
if ($ok) { Write-Host "`n端到端流程 PASS ✅" -ForegroundColor Green; exit 0 }
else { Write-Host "`n端到端流程 FAIL ❌" -ForegroundColor Red; exit 1 }
