<#
  共享模块：为微信语音条准备音频

  微信语音条只能由客户端自己录音产生（内部转 SILK，8–16 kHz 单声道），
  本模块负责把任意音频处理成「喂给虚拟声卡最不容易糊」的版本。

  依赖：ffmpeg / ffprobe（PATH 里）、AudioDeviceCmdlets（切默认设备）
#>

# ---------------- 依赖检查 ----------------

function Test-CommandExists {
    param([Parameter(Mandatory)][string]$Name)
    $null -ne (Get-Command $Name -ErrorAction SilentlyContinue)
}

function Assert-Prerequisites {
    <#
      .SYNOPSIS
        检查运行依赖，缺什么用中文说清楚。
    #>
    $missing = @()

    if (-not (Test-CommandExists 'ffmpeg')) { $missing += 'ffmpeg（音频处理）' }
    if (-not (Test-CommandExists 'ffprobe')) { $missing += 'ffprobe（读时长）' }

    if (-not (Get-Module -ListAvailable -Name AudioDeviceCmdlets)) {
        $missing += 'AudioDeviceCmdlets（PowerShell 模块，用来切默认设备）'
    }

    if ($missing.Count -gt 0) {
        throw ("缺少依赖：`n  - " + ($missing -join "`n  - ") + "`n`n运行 install.ps1 可以自动装模块；ffmpeg 需要单独安装。")
    }

    # VB-CABLE 是否装好
    $cable = Get-WeChatDevices
    if (-not $cable.Playback -or -not $cable.Recording) {
        throw "没找到 VB-CABLE 虚拟声卡。请先安装 VB-CABLE（https://vb-audio.com/Cable/），装完重启。"
    }
}

# ---------------- 音频处理 ----------------

function Get-Lufs {
    <#
      .SYNOPSIS
        读整段音频的积分响度（LUFS）和真峰值（dBTP），用 ffmpeg 的 loudnorm 测量。
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$PreFilter = 'anull'
    )

    $ErrorActionPreference = 'Continue'
    $out = (& ffmpeg -hide_banner -nostats -i "$Path" -map 0:a:0 -af "$PreFilter,loudnorm=print_format=json" -f null - 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0) { throw "音频测量失败：$Path`n$out" }
    $i  = [regex]::Match($out, '"input_i"\s*:\s*"(-?[\d.]+)"').Groups[1].Value
    $tp = [regex]::Match($out, '"input_tp"\s*:\s*"(-?[\d.]+)"').Groups[1].Value
    if (-not $i -or -not $tp) { throw "读不到有效响度，请检查是否静音、过短或混合后左右声道抵消：$Path" }

    [pscustomobject]@{
        Path            = $Path
        IntegratedLufs  = [double]$i
        TruePeakDb      = [double]$tp
    }
}

function Convert-ToWav {
    <#
      .SYNOPSIS
        任意音频 -> 单声道 PCM wav（供 WinMM 播放）。
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$OutPath,
        [int]$SampleRate = 48000
    )
    $ErrorActionPreference = 'Continue'
    & ffmpeg -hide_banner -loglevel error -y -i "$Path" -ac 1 -ar $SampleRate -c:a pcm_s16le "$OutPath"
    if (-not (Test-Path -LiteralPath $OutPath)) { throw "转码失败：$Path" }
    $OutPath
}

function Optimize-ForWeChat {
    <#
      .SYNOPSIS
        在单声道语音上均衡、轻压缩后测响度，限幅后复测最终 PCM 的真峰值。
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$OutPath,
        [double]$TargetLufs = -18.0,
        [double]$MaxPeakDb = -2.0,
        [int]$SampleRate = 48000
    )

    $before = Get-Lufs -Path $Path
    $culture = [Globalization.CultureInfo]::InvariantCulture

    # 阈值跟随原片响度，避免固定阈值只压响素材。保留轻声和辅音，不全程去齿音。
    $thresholdDb = [math]::Max(-36.0, [math]::Min(0.0, $before.IntegratedLufs + 4.0))
    $threshold = [math]::Pow(10, $thresholdDb / 20).ToString('F6', $culture)
    $base = @(
        "aformat=sample_fmts=fltp:sample_rates=${SampleRate}:channel_layouts=mono"
        'highpass=f=75'
        'equalizer=f=300:t=q:w=1:g=-1.5'
        'equalizer=f=3000:t=q:w=0.85:g=2.5'
        "acompressor=threshold=${threshold}:ratio=2:attack=3:release=90"
    ) -join ','

    # 测量和渲染使用完全相同的混音和处理链，尤其是双声道输入。
    $prepared = Get-Lufs -Path $Path -PreFilter $base
    $gain = [math]::Max(-18.0, [math]::Min(18.0, $TargetLufs - $prepared.IntegratedLufs))
    $gainText = $gain.ToString('F2', $culture)

    # 在 192 kHz 限峰，预留 0.5 dB 给回采样。补偿前瞻延迟，保留句尾。
    $limit = [math]::Pow(10, ($MaxPeakDb - 0.5) / 20).ToString('F6', $culture)
    $chain = @(
        $base
        "volume=${gainText}dB"
        'aresample=192000'
        "alimiter=limit=${limit}:attack=5:release=60:level=0:latency=1"
        "aresample=$SampleRate"
    ) -join ','

    $trim = 0.0
    for ($pass = 0; $pass -lt 2; $pass++) {
        # 复测超限时只在限幅器后衰减，避免重新触发压缩导致峰值不变。
        $filter = $chain
        if ($trim -lt 0) { $filter += ',volume=' + $trim.ToString('F2', $culture) + 'dB' }
        & ffmpeg -hide_banner -loglevel error -y -i "$Path" -map 0:a:0 -af $filter -c:a pcm_s16le "$OutPath"
        if ($LASTEXITCODE -ne 0) { throw "音频处理失败：$Path" }
        $after = Get-Lufs -Path $OutPath
        if ($after.TruePeakDb -le $MaxPeakDb) { break }
        $trim = $MaxPeakDb - $after.TruePeakDb - 0.1
    }
    if ($after.TruePeakDb -gt $MaxPeakDb) { throw "输出真峰值仍超限：$($after.TruePeakDb) dBTP" }

    [pscustomobject]@{
        Path           = $Path
        OutPath        = $OutPath
        InLufs         = [math]::Round($before.IntegratedLufs, 2)
        InPeakDb       = [math]::Round($before.TruePeakDb, 2)
        OutLufs        = [math]::Round($after.IntegratedLufs, 2)
        OutPeakDb      = [math]::Round($after.TruePeakDb, 2)
        GainDb         = [math]::Round(($gain + $trim), 2)
    }
}

# 软件配置 + 通用录音检测（追加到 WeChatAudio.psm1 前先看这里）

# ---------------- 软件配置 ----------------

function Get-ChatApps {
    <#
      .SYNOPSIS
        读取 src/apps.json 里的软件列表（微信 / QQ / 钉钉 / 抖音 / 小红书 …）。
    #>
    param([string]$Path = '')
    if (-not $Path) { $Path = Join-Path $PSScriptRoot 'apps.json' }
    if (-not (Test-Path -LiteralPath $Path)) { throw "找不到软件配置：$Path" }
    $apps = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    @($apps)
}

function Resolve-ChatApp {
    <#
      .SYNOPSIS
        按 id 或显示名找软件配置；不传就返回 auto（任意软件）。
    #>
    param(
        [string]$Id = '',
        [string]$ConfigPath = ''
    )
    $apps = Get-ChatApps -Path $ConfigPath
    if (-not $Id) { return ($apps | Where-Object { $_.id -eq 'auto' } | Select-Object -First 1) }

    $hit = $apps | Where-Object { $_.id -eq $Id -or $_.name -eq $Id } | Select-Object -First 1
    if (-not $hit) {
        $ids = ($apps | ForEach-Object { "$($_.id)($($_.name))" }) -join ' / '
        throw "未知的软件：$Id。可选：$ids"
    }
    $hit
}

# ---------------- 通用录音检测 ----------------

function Get-ActiveCaptureSessions {
    <#
      .SYNOPSIS
        列出当前默认录音设备上所有 Active 的音频会话（谁在占用麦克风）。

      .DESCRIPTION
        Windows Core Audio 会给每次麦克风占用建一个 audio session。
        任何软件开始录音，都会在这里出现一条 Active 记录。
    #>
    try {
        $col = (Get-AudioDevice -Recording).Device.AudioSessionManager.Sessions
    } catch { return @() }
    if (-not $col) { return @() }

    $list = @()
    for ($i = 0; $i -lt $col.Count; $i++) {
        $s = $col[$i]
        if ("$($s.State)" -ne 'AudioSessionStateActive') { continue }
        $procId = [int]$s.ProcessID
        if ($procId -eq 0) { continue }

        $procName = $null
        try { $procName = (Get-Process -Id $procId -ErrorAction Stop).ProcessName } catch { }
        $list += [pscustomobject]@{
            Pid         = $procId
            ProcessName = $procName
        }
    }
    @($list)
}

function Test-RecordingStarted {
    <#
      .SYNOPSIS
        判断是否「有人刚开始录音」。

      .DESCRIPTION
        传入 baseline（等待开始时已有的会话 PID），只有新出现的 Active 会话才算数，
        这样不会把一直占着麦克风的程序误判成刚开录。

        匹配规则：
          - $ProcessNames 为空，或指定了 -AnyProcess：任何新会话都算（通用模式）
          - 否则只认进程名在列表里的（微信 / QQ / 钉钉 …）

      .OUTPUTS
        命中时返回会话对象（Pid / ProcessName），否则 $null。
    #>
    param(
        [string[]]$ProcessNames = @(),
        [int[]]$BaselinePids = @(),
        [int[]]$IgnorePids = @(),
        [switch]$AnyProcess
    )

    $selfPids = @($PID) + $IgnorePids
    $sessions = Get-ActiveCaptureSessions

    foreach ($s in $sessions) {
        if ($selfPids -contains $s.Pid) { continue }
        if ($BaselinePids -contains $s.Pid) { continue }

        if (-not $AnyProcess -and $ProcessNames.Count -gt 0) {
            if ($ProcessNames -notcontains $s.ProcessName) { continue }
        }
        return $s
    }
    return $null
}

function Get-RecordingBaseline {
    <#
      .SYNOPSIS
        记录「现在已经在占麦克风」的进程 PID，用来做新会话判定。
    #>
    @((Get-ActiveCaptureSessions) | ForEach-Object { $_.Pid })
}

# ---------------- 设备切换 ----------------

$script:OriginalPlayback  = $null
$script:OriginalRecording = $null

function Get-WeChatDevices {
    <#
      .SYNOPSIS
        找到 VB-CABLE 的两端：CABLE Input（播放侧）和 CABLE Output（录音侧）。
    #>
    Import-Module AudioDeviceCmdlets -ErrorAction Stop
    $all = Get-AudioDevice -List
    [pscustomobject]@{
        Playback  = ($all | Where-Object { $_.Type -eq 'Playback'  -and $_.Name -like '*CABLE Input*'  } | Select-Object -First 1)
        Recording = ($all | Where-Object { $_.Type -eq 'Recording' -and $_.Name -like '*CABLE Output*' } | Select-Object -First 1)
    }
}

function Save-DefaultDevices {
    if (-not $script:OriginalPlayback) {
        $script:OriginalPlayback  = Get-AudioDevice -Playback
    }
    if (-not $script:OriginalRecording) {
        $script:OriginalRecording = Get-AudioDevice -Recording
    }
}

function Set-CableRecording {
    <#
      .SYNOPSIS
        只把默认麦克风切到 CABLE Output。

      .DESCRIPTION
        要在用户点「微信录音」之前调用：微信是点录音那一刻打开麦克风的，
        之后再切默认设备它已经绑住旧设备了。
    #>
    Initialize-CablePlayer
    $d = Get-WeChatDevices
    if (-not $script:OriginalRecording) { $script:OriginalRecording = Get-AudioDevice -Recording }
    if (-not $d.Recording) { throw "找不到 CABLE Output 设备" }
    Set-AudioDevice -Index $d.Recording.Index | Out-Null
}

function Initialize-CablePlayer {
    if (-not ('ChatVoiceSender.CablePlayer' -as [type])) {
        Add-Type -Path (Join-Path $PSScriptRoot 'CablePlayer.cs') -ErrorAction Stop
    }
}

function Start-CableAudio {
    # 异步播放时由界面在播完或取消时 Dispose；同步播放在此处关闭设备。
    param([Parameter(Mandatory)][string]$Path, [switch]$Wait)
    Initialize-CablePlayer
    $device = (Get-WeChatDevices).Playback
    if (-not $device) { throw "找不到 CABLE Input，已停止播放" }
    $wav = (Get-Item -LiteralPath $Path -ErrorAction Stop).FullName
    $player = [ChatVoiceSender.CablePlayer]::new($wav, $device.Name)
    try {
        $player.Play($Wait.IsPresent)
        if (-not $Wait) { return $player }
    } catch {
        $player.Dispose()
        throw
    }
    $player.Dispose()
}

function Set-CablePlayback {
    <#
      .SYNOPSIS
        把默认扬声器切到 CABLE Input（播放前调用）。
    #>
    Save-DefaultDevices
    $d = Get-WeChatDevices
    if (-not $d.Playback) { throw "找不到 CABLE Input 设备" }
    Set-AudioDevice -Index $d.Playback.Index | Out-Null
}

function Restore-DefaultDevices {
    <#
      .SYNOPSIS
        还原成调用前的默认设备。可重复调用，没保存过就什么都不做。
    #>
    if ($script:OriginalPlayback) {
        Set-AudioDevice -Index $script:OriginalPlayback.Index | Out-Null
    }
    if ($script:OriginalRecording) {
        Set-AudioDevice -Index $script:OriginalRecording.Index | Out-Null
    }
    $script:OriginalPlayback  = $null
    $script:OriginalRecording = $null
}

function Get-MediaDuration {
    param([Parameter(Mandatory)][string]$Path)
    try {
        $d = & ffprobe -v quiet -show_entries format=duration -of csv=p=0 "$Path"
        return [double]($d -replace ',', '.')
    } catch { return 0 }
}


# ---------------- 录音检测 ----------------

function Get-WeChatProcessIds {
    <#
      .SYNOPSIS
        WeChat 各版本的进程名（4.x 是 Weixin，3.x 是 WeChat）。
    #>
    param([string[]]$Names = @('Weixin', 'WeChat'))
    $names = $Names
    @(Get-Process -ErrorAction SilentlyContinue |
        Where-Object { $names -contains $_.ProcessName } |
        Select-Object -ExpandProperty Id)
}

function Test-WeChatRecording {
    <#
      .SYNOPSIS
        微信此刻是不是正在录音（在当前默认录音设备上有 Active 会话）。

      .DESCRIPTION
        Windows Core Audio 会给每次麦克风占用建一个 audio session。
        微信一开录音，就能在设备的会话列表里看到它 Active 的会话，PID 对得上。

      .PARAMETER ProcessNames
        要匹配的进程名，默认 Weixin / WeChat（方便测试时换成别的进程）。
    #>
    param([string[]]$ProcessNames = @('Weixin', 'WeChat'))
    try {
        $col = (Get-AudioDevice -Recording).Device.AudioSessionManager.Sessions
    } catch { return $false }
    if (-not $col) { return $false }

    $wechatIds = Get-WeChatProcessIds -Names $ProcessNames
    if (-not $wechatIds) { return $false }

    for ($i = 0; $i -lt $col.Count; $i++) {
        $s = $col[$i]
        if ("$($s.State)" -ne 'AudioSessionStateActive') { continue }
        if ([int]$s.ProcessID -eq 0) { continue }
        if ($wechatIds -contains [int]$s.ProcessID) { return $true }
    }
    return $false
}

# ---------------- 分步还原 ----------------

function Restore-DefaultPlayback {
    if ($script:OriginalPlayback) { Set-AudioDevice -Index $script:OriginalPlayback.Index | Out-Null }
}
function Restore-DefaultRecording {
    if ($script:OriginalRecording) { Set-AudioDevice -Index $script:OriginalRecording.Index | Out-Null }
}
Export-ModuleMember -Function @(
    'Assert-Prerequisites',
    'Get-Lufs',
    'Convert-ToWav',
    'Optimize-ForWeChat',
    'Get-WeChatDevices',
    'Save-DefaultDevices',
    'Set-CableRecording',
    'Set-CablePlayback',
    'Start-CableAudio',
    'Restore-DefaultDevices',
    'Get-MediaDuration',
    'Get-WeChatProcessIds',
    'Test-WeChatRecording',
    'Restore-DefaultPlayback',
    'Restore-DefaultRecording',
    'Get-ChatApps',
    'Resolve-ChatApp',
    'Get-ActiveCaptureSessions',
    'Test-RecordingStarted',
    'Get-RecordingBaseline'
)



