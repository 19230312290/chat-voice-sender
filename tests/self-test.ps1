<#
  WeChat Voice Sender - 自测

  不需要麦克风，也不需要人参与：生成测试音，跑一遍处理和界面加载。
  加 -WithAudio 会真的走一遍虚拟声卡（会短暂切换默认设备，播 2 秒）。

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
    # 造一段"响到削波"的测试音，模拟很多 TTS 的输出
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

    # 3. 界面能加载
    Write-Host "`n[3] 界面" -ForegroundColor Cyan
    $ui = Join-Path $root 'src\VoiceSender.ps1'
    $uiOut = & powershell -NoProfile -ExecutionPolicy Bypass -File $ui -SelfTest 2>&1
    Check 'XAML 加载' ($uiOut -match 'SELFTEST_OK') ($uiOut -join ' ')

    # 4. 可选：真的走一遍虚拟声卡
    if ($WithAudio) {
        Write-Host "`n[4] 虚拟声卡（会切换默认设备 2 秒）" -ForegroundColor Cyan
        $devs = Get-WeChatDevices
        Check '找到 CABLE Input'  ([bool]$devs.Playback)  '没装 VB-CABLE'
        Check '找到 CABLE Output' ([bool]$devs.Recording) '没装 VB-CABLE'
        if ($devs.Playback -and $devs.Recording) {
            $auto = & powershell -NoProfile -ExecutionPolicy Bypass -File $ui -AutoTest -TestFile $out 2>&1
            Write-Host ($auto | Out-String) -ForegroundColor Gray
            Check '设备已还原' ($auto -match 'restored:') ($auto -join ' ')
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
