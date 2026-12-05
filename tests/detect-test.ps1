$ErrorActionPreference = 'Stop'
$repo = 'C:\Users\Lenovo\Documents\deepseek-harness\default-workspace\wechat-voice-sender'
Import-Module "$repo\src\WeChatAudio.psm1" -Force

"导出函数: " + ((Get-Command -Module WeChatAudio).Name -join ', ')

"未录音时 Test-WeChatRecording(Weixin/WeChat) = " + (Test-WeChatRecording)

# 模拟"微信开始录音"：用 ffmpeg 占住 CABLE Output，然后把 ffmpeg 当微信来检测
Import-Module AudioDeviceCmdlets
$orig = Get-AudioDevice -Recording
$cable = Get-AudioDevice -List | Where-Object { $_.Type -eq 'Recording' -and $_.Name -like '*CABLE Output*' } | Select-Object -First 1
Set-AudioDevice -Index $cable.Index | Out-Null
Start-Sleep -Milliseconds 800

$tmp = Join-Path $env:TEMP 'detect_test.wav'
$job = Start-Job -ScriptBlock { param($o) & ffmpeg -hide_banner -loglevel error -y -f dshow -i "audio=CABLE Output (VB-Audio Virtual Cable)" -t 6 $o } -ArgumentList $tmp
Start-Sleep -Seconds 2

"模拟录音中 Test-WeChatRecording(ffmpeg) = " + (Test-WeChatRecording -ProcessNames @('ffmpeg'))
"  （用真实名字应该还是 False： " + (Test-WeChatRecording) + "）"

$job | Wait-Job -Timeout 20 | Out-Null
Remove-Job $job -Force
Start-Sleep -Seconds 1
"录音结束后 = " + (Test-WeChatRecording -ProcessNames @('ffmpeg'))
Set-AudioDevice -Index $orig.Index | Out-Null
Remove-Item $tmp -ErrorAction SilentlyContinue
"设备已还原: " + (Get-AudioDevice -Recording).Name
