<#
  给机器人用的两种接口的测试：
    1. CLI 无人值守模式 Send-Voice-Auto.ps1
    2. 本地 HTTP API BotServer.ps1

  用 ffmpeg 占住 CABLE Output 来冒充"目标软件开始录音"。
#>
param([switch]$SkipApi)

$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$auto = Join-Path $repo 'src\Send-Voice-Auto.ps1'
$srv  = Join-Path $repo 'src\BotServer.ps1'
$tone = Join-Path $env:TEMP 'bot_test_tone.wav'

& ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=440:duration=2" -ac 1 -ar 48000 $tone

function Start-FakeRecording([int]$seconds = 5) {
    Start-Job -ScriptBlock {
        param($o, $d)
        & ffmpeg -hide_banner -loglevel error -y -f dshow -i "audio=CABLE Output (VB-Audio Virtual Cable)" -t $d $o
    } -ArgumentList (Join-Path $env:TEMP ("fake_rec_" + [guid]::NewGuid().ToString('N') + ".wav")), $seconds
}

$fail = 0
function Check($name, $ok, $detail = '') {
    if ($ok) { Write-Host ("  PASS  $name") -ForegroundColor Green }
    else { Write-Host ("  FAIL  $name  $detail") -ForegroundColor Red; $script:fail++ }
}

Write-Host "`n[1] CLI 无人值守模式" -ForegroundColor Cyan
$outFile = Join-Path $env:TEMP 'auto_out.json'
$statusFile = Join-Path $env:TEMP 'auto_status.json'
Remove-Item $outFile, $statusFile -ErrorAction SilentlyContinue

$job = Start-Job -ScriptBlock {
    param($auto, $tone, $statusFile)
    & powershell -NoProfile -ExecutionPolicy Bypass -File $auto -Path $tone -App auto -Json -StatusFile $statusFile -TimeoutSec 40
} -ArgumentList $auto, $tone, $statusFile

Start-Sleep -Seconds 4
$rec = Start-FakeRecording 5
$job | Wait-Job -Timeout 60 | Out-Null
$result = $job | Receive-Job
Remove-Job $job -Force
$rec | Wait-Job -Timeout 20 | Out-Null
Remove-Job $rec -Force

Write-Host ($result | Out-String) -ForegroundColor Gray
$parsed = $null
try { $parsed = ($result -join "`n" | ConvertFrom-Json) } catch { }
Check 'CLI 返回 JSON' ([bool]$parsed) ($result -join ' ')
Check 'CLI 流程成功' ($parsed -and $parsed.ok -eq $true) ''
Check 'CLI 检测到录音' ($parsed -and $parsed.detectedBy) ''

Import-Module AudioDeviceCmdlets
$pb = (Get-AudioDevice -Playback).Name
$rc = (Get-AudioDevice -Recording).Name
Check 'CLI 后设备已还原' ($pb -notlike '*CABLE*' -and $rc -notlike '*CABLE*') "playback=$pb recording=$rc"

if ($SkipApi) {
    Remove-Item $tone -ErrorAction SilentlyContinue
    if ($fail -eq 0) { Write-Host "`n全部通过 ✅" -ForegroundColor Green; exit 0 }
    Write-Host "`n$fail 项失败 ❌" -ForegroundColor Red; exit 1
}

Write-Host "`n[2] HTTP API" -ForegroundColor Cyan
$port = 18766
$api = Start-Process -FilePath powershell -ArgumentList @(
    '-NoProfile','-ExecutionPolicy','Bypass','-File', $srv, '-Port', $port, '-DefaultApp', 'auto'
) -PassThru -WindowStyle Hidden

Start-Sleep -Seconds 3

try {
    $health = Invoke-RestMethod "http://127.0.0.1:$port/health" -TimeoutSec 5
    Check 'GET /health' ($health.ok -eq $true) ($health | ConvertTo-Json)

    $apps = Invoke-RestMethod "http://127.0.0.1:$port/apps" -TimeoutSec 5
    Check 'GET /apps' ($apps.apps.Count -ge 5) ("apps=" + $apps.apps.Count)

    $body = @{ file = $tone; app = 'auto'; timeoutSec = 40 } | ConvertTo-Json
    $play = Invoke-RestMethod "http://127.0.0.1:$port/play" -Method Post -Body $body -ContentType 'application/json' -TimeoutSec 10
    Check 'POST /play 受理' ($play.ok -eq $true -and $play.jobId) ($play | ConvertTo-Json)

    Start-Sleep -Seconds 3
    $rec2 = Start-FakeRecording 5

    $done = $false
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 500
        $st = Invoke-RestMethod "http://127.0.0.1:$port/status" -TimeoutSec 5
        if ($st.job -and $st.job.status -and $st.job.status.phase -eq 'done') { $done = $true; break }
        if ($st.job -and -not $st.job.alive) { break }
    }
    $rec2 | Wait-Job -Timeout 20 | Out-Null
    Remove-Job $rec2 -Force
    Check 'API 任务完成' $done ("phase=" + $st.job.status.phase)

    $pb2 = (Get-AudioDevice -Playback).Name
    $rc2 = (Get-AudioDevice -Recording).Name
    Check 'API 后设备已还原' ($pb2 -notlike '*CABLE*' -and $rc2 -notlike '*CABLE*') "playback=$pb2 recording=$rc2"
}
finally {
    try { Invoke-RestMethod "http://127.0.0.1:$port/cancel" -Method Post -TimeoutSec 5 | Out-Null } catch { }
    Stop-Process -Id $api.Id -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1
    Import-Module AudioDeviceCmdlets
    $d = (Get-AudioDevice -Playback).Name
    if ($d -like '*CABLE*') {
        $rt = Get-AudioDevice -List | Where-Object { $_.Type -eq 'Playback' -and $_.Name -like '*Realtek*' } | Select-Object -First 1
        if ($rt) { Set-AudioDevice -Index $rt.Index | Out-Null }
    }
    Remove-Item $tone -ErrorAction SilentlyContinue
}

if ($fail -eq 0) { Write-Host "`n全部通过 ✅" -ForegroundColor Green; exit 0 }
Write-Host "`n$fail 项失败 ❌" -ForegroundColor Red
exit 1
