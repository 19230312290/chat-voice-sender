<#
  Chat Voice Sender - 命令行版

  用法：
    powershell -ExecutionPolicy Bypass -File Send-Voice.ps1 -Path "D:\voice.wav"
    powershell -ExecutionPolicy Bypass -File Send-Voice.ps1            # 弹文件选择框

  流程：
    1. 处理音频（默认做清晰度优化）
    2. 切默认麦克风到 CABLE Output
    3. 提示你去微信点「录音」
    4. 回车 -> 播放（同时把扬声器也切过去）
    5. 录音停止后回车 -> 还原默认设备
#>
param(
    [string]$Path = "",
    [string]$App = "auto",
    [switch]$NoOptimize,
    [int]$TailMs = 800
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'WeChatAudio.psm1') -Force

Assert-Prerequisites
$profile = Resolve-ChatApp -Id $App

if (-not $Path) {
    Add-Type -AssemblyName System.Windows.Forms
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = '音频文件|*.wav;*.mp3;*.m4a;*.flac;*.ogg'
    $dlg.Title = '选一个要"说"出去的音频'
    if ($dlg.ShowDialog() -ne 'OK') { exit 0 }
    $Path = $dlg.FileName
}
if (-not (Test-Path -LiteralPath $Path)) { throw "找不到文件：$Path" }

$tmp = Join-Path $env:TEMP ("wechat_voice_cli_" + [guid]::NewGuid().ToString('N') + ".wav")

try {
    if ($NoOptimize) {
        Write-Host "转码中…" -ForegroundColor Gray
        [void](Convert-ToWav -Path $Path -OutPath $tmp)
    } else {
        Write-Host "清晰度优化中…" -ForegroundColor Gray
        $r = Optimize-ForWeChat -Path $Path -OutPath $tmp
        Write-Host ("  {0} -> {1} LUFS / 峰值 {2} dB" -f $r.InLufs, $r.OutLufs, $r.OutPeakDb) -ForegroundColor Gray
    }

    $dur = Get-MediaDuration -Path $tmp

    Write-Host ""
    Write-Host ("  文件：{0}  ({1:N1} 秒)" -f (Split-Path $Path -Leaf), $dur) -ForegroundColor Cyan
    Write-Host ("  虚拟麦已就位，去 {0} 点『录音』（{1}），然后回来按回车。" -f $profile.name, $profile.hint) -ForegroundColor Yellow

    Set-CableRecording

    Read-Host "  开始录音后按回车" | Out-Null
    Start-Sleep -Milliseconds 400

    Set-CablePlayback
    $player = New-Object System.Media.SoundPlayer $tmp
    $player.PlaySync()
    Start-Sleep -Milliseconds $TailMs

    Write-Host ("  已播完 - 去 {0} 点『停止』发送。" -f $profile.name) -ForegroundColor Green
    Read-Host "  停止录音后按回车，还原声卡" | Out-Null
}
finally {
    Restore-DefaultDevices
    Remove-Item $tmp -ErrorAction SilentlyContinue
    Write-Host "  默认设备已还原。" -ForegroundColor Gray
}


