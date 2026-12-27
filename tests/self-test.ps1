<#
  Chat Voice Sender - 自测

  不需要麦克风，也不需要人参与：生成测试音，跑一遍处理和界面加载。
  加 -WithAudio 会真的走一遍虚拟声卡（会向虚拟声卡播放测试音并提前取消）。

  用法：
    powershell -ExecutionPolicy Bypass -File tests\self-test.ps1
    powershell -ExecutionPolicy Bypass -File tests\self-test.ps1 -WithAudio
#>
param([switch]$WithAudio)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $root 'src\WeChatAudio.psm1') -Force

$failures = 0
function Check($name, $ok, $detail) {
    if ($ok) { Write-Host ("  PASS  {0}" -f $name) -ForegroundColor Green }
    else { Write-Host ("  FAIL  {0}  {1}" -f $name, $detail) -ForegroundColor Red; $script:failures++ }
}

Write-Host "`n[1] 依赖" -ForegroundColor Cyan
Check 'ffmpeg'  ([bool](Get-Command ffmpeg  -ErrorAction SilentlyContinue)) '未安装'
Check 'ffprobe' ([bool](Get-Command ffprobe -ErrorAction SilentlyContinue)) '未安装'
$hasModule = [bool](Get-Module -ListAvailable -Name AudioDeviceCmdlets)
Check 'AudioDeviceCmdlets' $hasModule '未安装（install.ps1 可装）'

$tmpDir = Join-Path $env:TEMP ("wvs_test_" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir | Out-Null

try {
    # 生成一段已知电平的测试音
    Write-Host "`n[2] 音频处理" -ForegroundColor Cyan
    $raw = Join-Path $tmpDir 'loud.wav'
    & ffmpeg -hide_banner -loglevel error -y -f lavfi `
        -i "sine=frequency=440:duration=2,volume=6dB" -ac 1 -ar 48000 $raw

    $before = Get-Lufs -Path $raw
    Check '读到输入响度' ($before.IntegratedLufs -ne 0) ($before | Out-String)
    Write-Host ("        输入 {0} LUFS / {1} dBTP" -f $before.IntegratedLufs, $before.TruePeakDb) -ForegroundColor Gray

    $out = Join-Path $tmpDir 'out.wav'
    $r = Optimize-ForWeChat -Path $raw -OutPath $out
    Write-Host ("        输出 {0} LUFS / {1} dBTP" -f $r.OutLufs, $r.OutPeakDb) -ForegroundColor Gray

    Check '输出响度接近 -18' ([math]::Abs($r.OutLufs + 18) -le 2.0) ("实际 {0}" -f $r.OutLufs)
    Check '输出峰值 <= -2 dB' ($r.OutPeakDb -le -2.0) ("实际 {0}" -f $r.OutPeakDb)
    Check '输出文件存在' (Test-Path $out) $out

    $wav = Join-Path $tmpDir 'conv.wav'
    [void](Convert-ToWav -Path $out -OutPath $wav)
    Check '转 wav 成功' (Test-Path $wav) $wav

    # 双声道源在混成单声道后再归一。短促峰值和结尾脉冲用于检验限幅和延迟补偿。
    $speech = Join-Path $tmpDir 'stereo.wav'
    $voice = Join-Path $tmpDir 'mono.wav'
    & ffmpeg -hide_banner -loglevel error -y -f lavfi `
        -i "aevalsrc=0.11*sin(2*PI*300*t)+0.11*sin(2*PI*3000*t)|0.11*sin(2*PI*300*t)+0.11*sin(2*PI*3000*t):s=44100:d=2" $speech
    $r = Optimize-ForWeChat -Path $speech -OutPath $voice
    $info = & ffprobe -v error -select_streams a:0 -show_entries stream=sample_rate,channels,codec_name,duration -of json $voice |
        ConvertFrom-Json
    $stream = $info.streams[0]
    Check '48 kHz 单声道 PCM' ($stream.sample_rate -eq 48000 -and $stream.channels -eq 1 -and $stream.codec_name -eq 'pcm_s16le') ($stream | Out-String)
    Check '重采样后时长不变' ([math]::Abs([double]$stream.duration - 2) -lt 0.001) $stream.duration
    Check '双声道混音后响度接近 -18' ([math]::Abs($r.OutLufs + 18) -lt 0.5) $r.OutLufs

    # 从输出中分别提取两条等幅测试音，比较相对电平，避免把整体变响误当成清晰度提升。
    $bands = foreach ($hz in 300, 3000) {
        $band = Join-Path $tmpDir "band-$hz.wav"
        & ffmpeg -hide_banner -loglevel error -y -i $voice -af "bandpass=f=${hz}:t=q:w=10" $band
        (Get-Lufs -Path $band).TruePeakDb
    }
    $balance = $bands[1] - $bands[0]
    Check '3 kHz 相对 300 Hz 提升 3 至 5 dB' ($balance -gt 3 -and $balance -lt 5) $balance

    $burst = Join-Path $tmpDir 'burst.wav'
    & ffmpeg -hide_banner -loglevel error -y -f lavfi `
        -i "aevalsrc=0.05*sin(2*PI*440*t)*lt(t\,1.9)+0.95*sin(2*PI*3300*t)*gte(t\,1.997):s=48000:d=2" $burst
    $r = Optimize-ForWeChat -Path $burst -OutPath $voice -MaxPeakDb -6
    $peak = (Get-Lufs -Path $voice).TruePeakDb
    Check '尾部 3 ms 强音保留且真峰值符合自定义上限' ($peak -le -6 -and $peak -gt -8) $peak

    $silent = Join-Path $tmpDir 'silent.wav'
    & ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'anullsrc=r=48000:cl=mono:d=1' $silent
    $rejected = $false
    try { [void](Optimize-ForWeChat -Path $silent -OutPath $voice) } catch { $rejected = $_.Exception.Message -match '响度' }
    Check '静音输入不能误报优化成功' $rejected '没有提示无有效响度'

    # 3. 界面能加载
    Write-Host "`n[3] 界面" -ForegroundColor Cyan
    $ui = Join-Path $root 'src\VoiceSender.ps1'
    $uiOut = & powershell -NoProfile -ExecutionPolicy Bypass -File $ui -SelfTest 2>&1
    Check 'XAML 加载' ($uiOut -match 'SELFTEST_OK') ($uiOut -join ' ')

    # 4. 可选：真的走一遍虚拟声卡
    if ($WithAudio) {
        Write-Host "`n[4] 虚拟声卡（定向播放与取消）" -ForegroundColor Cyan
        $devs = Get-WeChatDevices
        Check '找到 CABLE Input'  ([bool]$devs.Playback)  '没装 VB-CABLE'
        Check '找到 CABLE Output' ([bool]$devs.Recording) '没装 VB-CABLE'
        if ($devs.Playback -and $devs.Recording) {
            Import-Module AudioDeviceCmdlets
            $original = (Get-AudioDevice -Playback).ID
            function Test-CableSession {
                $sessions = $devs.Playback.Device.AudioSessionManager.Sessions
                for ($i = 0; $i -lt $sessions.Count; $i++) {
                    $session = $sessions[$i]
                    if ($session.ProcessID -eq $PID -and "$($session.State)" -eq 'AudioSessionStateActive') { return $true }
                }
                return $false
            }
            $player = Start-CableAudio -Path $out
            try {
                Start-Sleep -Milliseconds 350
                Check '本进程正在向 CABLE Input 播放' (Test-CableSession) '虚拟声卡上没有活动播放会话'
                Check '播放期间默认扬声器未切换' ((Get-AudioDevice -Playback).ID -eq $original) '默认播放设备改变'
            } finally {
                $player.Dispose()
            }
            Start-Sleep -Milliseconds 300
            Check '取消后播放会话停止' (-not (Test-CableSession)) '仍在播放'
            Check '取消播放后默认扬声器未切换' ((Get-AudioDevice -Playback).ID -eq $original) '默认播放设备改变'
        }
    }
}
finally {
    Remove-Item $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ""
if ($failures -eq 0) {
    Write-Host "全部通过 ✅" -ForegroundColor Green
    exit 0
} else {
    Write-Host ("{0} 项失败 ❌" -f $failures) -ForegroundColor Red
    exit 1
}

