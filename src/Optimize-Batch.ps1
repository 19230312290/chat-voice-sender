<#
  WeChat Voice Sender - 批量优化

  把一个文件夹里的音频全部处理成适合微信语音的版本（默认输出 xxx_wx.wav）。

  用法：
    powershell -ExecutionPolicy Bypass -File Optimize-Batch.ps1 -Folder "D:\tts\out"
    powershell -ExecutionPolicy Bypass -File Optimize-Batch.ps1              # 弹目录选择框
    powershell -ExecutionPolicy Bypass -File Optimize-Batch.ps1 -Folder ... -Overwrite
#>
param(
    [string]$Folder = "",
    [switch]$Overwrite
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'WeChatAudio.psm1') -Force

if (-not $Folder) {
    Add-Type -AssemblyName System.Windows.Forms
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = '选要批量优化的文件夹'
    if ($dlg.ShowDialog() -ne 'OK') { exit 0 }
    $Folder = $dlg.SelectedPath
}
if (-not (Test-Path -LiteralPath $Folder)) { throw "找不到文件夹：$Folder" }

$files = Get-ChildItem -LiteralPath $Folder -File |
         Where-Object { $_.Extension -match '^\.(wav|mp3|m4a|flac|ogg|aac)$' }
if (-not $files) { Write-Host "这个文件夹里没有音频"; exit 0 }

Write-Host ("找到 {0} 个音频，开始处理…" -f $files.Count) -ForegroundColor Cyan

$i = 0
foreach ($f in $files) {
    $i++
    $out = if ($Overwrite) {
        $f.FullName
    } else {
        [IO.Path]::Combine($f.DirectoryName, $f.BaseName + '_wx.wav')
    }
    try {
        $r = Optimize-ForWeChat -Path $f.FullName -OutPath $out
        Write-Host ("  [{0}/{1}] {2,-32} {3,6} -> {4,6} LUFS  峰值 {5} dB" -f `
            $i, $files.Count, $f.Name, $r.InLufs, $r.OutLufs, $r.OutPeakDb) -ForegroundColor Green
    } catch {
        Write-Host ("  [{0}/{1}] {2} 失败：{3}" -f $i, $files.Count, $f.Name, $_.Exception.Message) -ForegroundColor Red
    }
}

Write-Host "完成。" -ForegroundColor Cyan
