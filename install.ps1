<#
  WeChat Voice Sender - 安装/自检脚本

  作用：
    1. 检查 PowerShell 版本
    2. 装 AudioDeviceCmdlets 模块（切默认设备用）
    3. 检查 ffmpeg
    4. 检查 VB-CABLE 虚拟声卡
    5. 在桌面创建快捷方式
#>
param([switch]$SkipShortcut)

$ErrorActionPreference = 'Continue'

function Write-Step($t) { Write-Host "`n== $t ==" -ForegroundColor Cyan }
function Write-Ok($t)   { Write-Host "  [OK] $t" -ForegroundColor Green }
function Write-Warn2($t){ Write-Host "  [!]  $t" -ForegroundColor Yellow }
function Write-Bad($t)  { Write-Host "  [X]  $t" -ForegroundColor Red }

Write-Host "WeChat Voice Sender 安装检查" -ForegroundColor White

# 1. PowerShell 版本
Write-Step 'PowerShell'
if ($PSVersionTable.PSVersion.Major -lt 5) {
    Write-Bad ("PowerShell {0} 太旧了，需要 5.1 以上" -f $PSVersionTable.PSVersion)
} else {
    Write-Ok ("PowerShell {0}" -f $PSVersionTable.PSVersion)
}

# 2. AudioDeviceCmdlets
Write-Step 'AudioDeviceCmdlets 模块'
if (Get-Module -ListAvailable -Name AudioDeviceCmdlets) {
    Write-Ok '已安装'
} else {
    Write-Warn2 '未安装，尝试从 PowerShell Gallery 安装…'
    try {
        if (-not (Get-PackageProvider -Name NuGet -ErrorAction SilentlyContinue)) {
            Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope CurrentUser | Out-Null
        }
        Set-PSRepository -Name PSGallery -InstallationPolicy Trusted -ErrorAction SilentlyContinue
        Install-Module -Name AudioDeviceCmdlets -Scope CurrentUser -Force -AllowClobber
        Write-Ok '安装完成'
    } catch {
        Write-Bad ('安装失败：' + $_.Exception.Message)
        Write-Host '     可以手动装：Install-Module AudioDeviceCmdlets -Scope CurrentUser' -ForegroundColor Gray
    }
}

# 3. ffmpeg
Write-Step 'ffmpeg'
$ff = Get-Command ffmpeg -ErrorAction SilentlyContinue
if ($ff) {
    Write-Ok $ff.Source
} else {
    Write-Bad '没找到 ffmpeg'
    Write-Host '     装一个：winget install --id Gyan.FFmpeg -e' -ForegroundColor Gray
    Write-Host '     或到 https://www.gyan.dev/ffmpeg/builds/ 下 release 版，把 bin 加进 PATH' -ForegroundColor Gray
}

# 4. VB-CABLE
Write-Step 'VB-CABLE 虚拟声卡'
try {
    Import-Module AudioDeviceCmdlets -ErrorAction Stop
    $devs = Get-AudioDevice -List
    $cableOut = $devs | Where-Object { $_.Type -eq 'Recording' -and $_.Name -like '*CABLE Output*' }
    $cableIn  = $devs | Where-Object { $_.Type -eq 'Playback'  -and $_.Name -like '*CABLE Input*' }
    if ($cableOut -and $cableIn) {
        Write-Ok ("{0} / {1}" -f $cableIn.Name, $cableOut.Name)
    } else {
        Write-Bad '没找到 CABLE 设备'
        Write-Host '     去 https://vb-audio.com/Cable/ 下载，右键管理员运行 VBCABLE_Setup_x64.exe，装完重启' -ForegroundColor Gray
        try { Start-Process 'https://vb-audio.com/Cable/' } catch { }
    }
} catch {
    Write-Warn2 '装好 AudioDeviceCmdlets 才能检查虚拟声卡'
}

# 5. 桌面快捷方式
if (-not $SkipShortcut) {
    Write-Step '桌面快捷方式'
    try {
        $desktop = [Environment]::GetFolderPath('Desktop')
        $lnk = Join-Path $desktop 'WeChat Voice Sender.lnk'
        $sh = New-Object -ComObject WScript.Shell
        $s = $sh.CreateShortcut($lnk)
        $s.TargetPath = Join-Path $PSScriptRoot 'launch.bat'
        $s.WorkingDirectory = $PSScriptRoot
        $s.IconLocation = "$env:SystemRoot\System32\SHELL32.dll,138"
        $s.Description = '把音频录成微信语音条'
        $s.Save()
        Write-Ok $lnk
    } catch {
        Write-Warn2 ('创建失败：' + $_.Exception.Message)
    }
}

Write-Host "`n完成。双击 launch.bat 或桌面快捷方式即可使用。" -ForegroundColor White
