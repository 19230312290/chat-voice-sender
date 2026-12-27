<#
  Chat Voice Sender - 图形界面

  交互流程：
    拖入音频 -> 点「播放」 -> 工具切好虚拟麦并等待
    -> 你按住微信麦克风开始录音（Windows 音频会话出现 Active 会话，被检测到）
    -> 工具自动开始播放
    -> 播完立刻：蜂鸣 + 窗口闪烁 + 大字提示「播放结束，点微信停止」
    -> 你点停止后，工具自动还原麦克风

  参数（自动化测试用）：
    -SelfTest        只加载界面然后退出
    -AutoTest        不开界面，跑一遍处理 + 播放 + 还原
    -TestFile <path> AutoTest 用的音频
    -NoOptimize      AutoTest 时跳过清晰度优化
#>
param(
    [switch]$SelfTest,
    [switch]$AutoTest,
    [string]$TestFile,
    [switch]$NoOptimize,
    # ---- 以下为测试钩子 ----
    [string]$PreloadFile = '',      # 启动时预载一个音频（省去拖拽）
    [switch]$AutoFlow,              # 界面加载后自动点「播放」
    [string]$PretendProcess = '',   # 把某个进程当作微信来检测（测试用）
    [string]$FlowLog = '',          # 流程日志路径
    [int]$AutoClose = 0             # N 秒后自动关窗（测试用）
)

$ErrorActionPreference = 'Stop'

trap {
    $msg = "启动失败：`n" + $_.Exception.Message + "`n`n" + ($_.ScriptStackTrace -join "`n")
    try { $msg | Out-File "$env:TEMP\wechat_voice_sender_error.log" -Append -Encoding UTF8 } catch { }
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show($msg, 'Chat Voice Sender · 出错了', 'OK', 'Error') | Out-Null
    } catch { Write-Host $msg }
    exit 1
}

Import-Module (Join-Path $PSScriptRoot 'WeChatAudio.psm1') -Force
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

# 隐藏控制台
try {
    Add-Type -Name Con -Namespace Win32 -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
'@
    $h = [Win32.Con]::GetConsoleWindow()
    if ($h -ne [IntPtr]::Zero) { [void][Win32.Con]::ShowWindow($h, 0) }
} catch { }

# 任务栏闪烁
try {
    Add-Type -Namespace Win32 -Name Flash -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)]
public struct FLASHWINFO { public uint cbSize; public IntPtr hwnd; public uint dwFlags; public uint uCount; public uint dwTimeout; }
[DllImport("user32.dll")] public static extern bool FlashWindowEx(ref FLASHWINFO pwfi);
public static void Do(IntPtr h) {
    FLASHWINFO f = new FLASHWINFO();
    f.cbSize = (uint)Marshal.SizeOf(f); f.hwnd = h;
    f.dwFlags = 0x00000002 | 0x0000000C;  // FLASHW_TRAY | FLASHW_TIMERNOFG
    f.uCount = 8; f.dwTimeout = 0;
    FlashWindowEx(ref f);
}
'@
} catch { }

$script:State = @{
    File         = $null
    Duration     = 0
    Phase        = 'idle'     # idle | waiting | playing | awaitstop
    WaitDeadline = $null
    QuietTicks   = 0
    TmpWav       = $null
}

$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Chat Voice Sender" Height="500" Width="560"
        WindowStartupLocation="CenterScreen" ResizeMode="CanMinimize"
        Background="#12141a" AllowDrop="True" FontFamily="Microsoft YaHei UI">
  <Window.Resources>
    <Style x:Key="DarkComboItem" TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="#cfd7e6"/>
      <Setter Property="Padding" Value="10,6"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBoxItem">
            <Border x:Name="Bd" Background="Transparent" Padding="{TemplateBinding Padding}" CornerRadius="4">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsHighlighted" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#243049"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="DarkCombo" TargetType="ComboBox">
      <Setter Property="Foreground" Value="#cfd7e6"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="ItemContainerStyle" Value="{StaticResource DarkComboItem}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid>
              <Border x:Name="Bd" Background="#1b2130" BorderBrush="#2f3a52" BorderThickness="1" CornerRadius="6"/>
              <ToggleButton Focusable="False" ClickMode="Press"
                            IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                <ToggleButton.Template>
                  <ControlTemplate TargetType="ToggleButton"><Border Background="Transparent"/></ControlTemplate>
                </ToggleButton.Template>
              </ToggleButton>
              <ContentPresenter Margin="10,0,26,0" VerticalAlignment="Center" IsHitTestVisible="False"
                                Content="{TemplateBinding SelectionBoxItem}"
                                ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"
                                ContentStringFormat="{TemplateBinding SelectionBoxItemStringFormat}"/>
              <Path HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,10,0"
                    Data="M0,0 L8,0 L4,5 Z" Fill="#8d97ab"/>
              <Popup AllowsTransparency="True" Placement="Bottom" Focusable="False"
                     IsOpen="{TemplateBinding IsDropDownOpen}" PopupAnimation="Slide">
                <Border Background="#1b2130" BorderBrush="#2f3a52" BorderThickness="1" CornerRadius="6"
                        MinWidth="{TemplateBinding ActualWidth}" Margin="0,2,0,0" MaxHeight="240">
                  <ScrollViewer><StackPanel IsItemsHost="True"/></ScrollViewer>
                </Border>
              </Popup>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="BorderBrush" Value="#3b82f6"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="FlatButton" TargetType="Button">
      <Setter Property="Background" Value="#232a38"/>
      <Setter Property="Foreground" Value="#cfd7e6"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border Background="{TemplateBinding Background}" CornerRadius="8" SnapsToDevicePixels="True">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="IsMouseOver" Value="True"><Setter Property="Opacity" Value="0.85"/></Trigger>
        <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.35"/></Trigger>
      </Style.Triggers>
    </Style>
  </Window.Resources>

  <Grid Margin="18">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/><RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <TextBlock Grid.Row="0" Text="发语音条" Foreground="#e8ecf5" FontSize="20" FontWeight="SemiBold"/>
    <TextBlock Grid.Row="0" Text="把 wav / mp3 / m4a 拖进下面的框" Foreground="#7b8496"
               FontSize="12" HorizontalAlignment="Right" VerticalAlignment="Bottom"/>

    <Border Grid.Row="1" Name="DropZone" Margin="0,14,0,10" CornerRadius="10"
            BorderBrush="#2f3a52" BorderThickness="2" Background="#171b24">
      <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
        <TextBlock Name="DropHint" Text="拖音频到这里" Foreground="#8d97ab" FontSize="16" HorizontalAlignment="Center"/>
        <TextBlock Name="FileText" Text="" Foreground="#cfd7e6" FontSize="13" Margin="0,10,0,0"
                   HorizontalAlignment="Center" TextAlignment="Center" TextWrapping="Wrap"/>
        <TextBlock Name="DurText" Text="" Foreground="#6f7a8f" FontSize="12" Margin="0,4,0,0" HorizontalAlignment="Center"/>
      </StackPanel>
    </Border>

    <Grid Grid.Row="2" Margin="2,0,0,8">
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/>
      </Grid.ColumnDefinitions>
      <StackPanel Grid.Column="0" Orientation="Horizontal">
        <TextBlock Text="目标软件" Foreground="#7b8496" FontSize="12" VerticalAlignment="Center" Margin="0,0,8,0"/>
        <ComboBox Name="AppCombo" Style="{StaticResource DarkCombo}" Width="190" Height="28" VerticalContentAlignment="Center"/>
      </StackPanel>
      <CheckBox Grid.Column="1" Name="OptCheck" IsChecked="True" Foreground="#cfd7e6"
                HorizontalAlignment="Right" VerticalAlignment="Center" Content="清晰度优化"
                ToolTip="建议用原音频。已另存的 _wx.wav 请取消勾选，避免重复处理。"/>
    </Grid>

    <TextBlock Grid.Row="3" Name="Status" Text="等待文件…" Foreground="#f0a04b" FontSize="14" Margin="0,0,0,12"
               TextWrapping="Wrap" LineHeight="22"/>

    <StackPanel Grid.Row="4" Orientation="Horizontal" HorizontalAlignment="Right">
      <Button Name="SaveBtn" Style="{StaticResource FlatButton}" Content="另存优化版" Width="112" Height="34" Margin="0,0,10,0" IsEnabled="False"/>
      <Button Name="RestoreBtn" Style="{StaticResource FlatButton}" Content="取消/还原" Width="104" Height="34" Margin="0,0,10,0"/>
      <Button Name="PlayBtn" Style="{StaticResource FlatButton}" Content="播放" Width="140" Height="34" IsEnabled="False"
              Background="#3b82f6" Foreground="White" FontWeight="SemiBold"/>
    </StackPanel>
  </Grid>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$win = [Windows.Markup.XamlReader]::Load($reader)

$dropZone   = $win.FindName('DropZone')
$dropHint   = $win.FindName('DropHint')
$fileText   = $win.FindName('FileText')
$durText    = $win.FindName('DurText')
$status     = $win.FindName('Status')
$playBtn    = $win.FindName('PlayBtn')
$restoreBtn = $win.FindName('RestoreBtn')
$optCheck   = $win.FindName('OptCheck')
$appCombo   = $win.FindName('AppCombo')

$script:Apps = @(Get-ChatApps)
foreach ($a in $script:Apps) { [void]$appCombo.Items.Add($a.name) }
$wechatIdx = [array]::IndexOf([string[]]@($script:Apps | ForEach-Object { $_.id }), 'wechat')
$appCombo.SelectedIndex = if ($wechatIdx -ge 0) { $wechatIdx } else { 0 }
$saveBtn    = $win.FindName('SaveBtn')

# ---------------- 状态显示 ----------------

$script:LogPath = if ($FlowLog) { $FlowLog } else { '' }
if ($script:LogPath) { Remove-Item $script:LogPath -ErrorAction SilentlyContinue }
function Write-Flow([string]$msg) {
    if ($script:LogPath) { "$(Get-Date -Format 'HH:mm:ss.fff')  $msg" | Out-File $script:LogPath -Append -Encoding UTF8 }
}

$script:WatchNames = if ($PretendProcess) { @($PretendProcess) } else { @('Weixin', 'WeChat') }

function ConvertTo-Brush([string]$hex) {
    $h = $hex.TrimStart('#')
    $c = [System.Windows.Media.Color]::FromRgb(
        [Convert]::ToByte($h.Substring(0, 2), 16),
        [Convert]::ToByte($h.Substring(2, 2), 16),
        [Convert]::ToByte($h.Substring(4, 2), 16))
    New-Object System.Windows.Media.SolidColorBrush $c
}

function Set-Status([string]$text, [string]$color = '#f0a04b', [double]$size = 14) {
    $status.Text = $text
    $status.Foreground = ConvertTo-Brush $color
    $status.FontSize = $size
}

function Flash-Window {
    try {
        $helper = New-Object System.Windows.Interop.WindowInteropHelper($win)
        if ($helper.Handle -ne [IntPtr]::Zero) { [Win32.Flash]::Do($helper.Handle) }
    } catch { }
}

function Stop-VoicePlayback {
    if ($script:Player) {
        $script:Player.Dispose()
        $script:Player = $null
    }
}

function Reset-Phase {
    Stop-VoicePlayback
    if ($script:Ticker) { $script:Ticker.Stop() }
    if ($script:RestoreTimer) { $script:RestoreTimer.Stop() }
    $script:State.Phase = 'idle'
    $script:State.QuietTicks = 0
    if ($script:State.TmpWav) {
        Remove-Item $script:State.TmpWav -ErrorAction SilentlyContinue
        $script:State.TmpWav = $null
    }
}

# ---------------- 播放 ----------------

function Start-Playback {
    $script:State.Phase = 'playing'
    try {
        $script:Player = Start-CableAudio -Path $script:State.TmpWav
    } catch {
        Reset-Phase
        Restore-DefaultDevices
        $playBtn.IsEnabled = $true
        Set-Status ("虚拟声卡播放失败：" + $_.Exception.Message) '#e06c75'
        return
    }

    Set-Status "▶ 正在播放…（你听不到，走的是虚拟线）" '#3b82f6'
    Write-Flow "playing: 开始播放 $($script:State.Duration)s"

    # 播完 + 300ms 尾巴
    $ms = [int](($script:State.Duration * 1000) + 300)
    $script:RestoreTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:RestoreTimer.Interval = [TimeSpan]::FromMilliseconds($ms)
    $script:RestoreTimer.Add_Tick({
        $script:RestoreTimer.Stop()

        Stop-VoicePlayback
        try { [System.Media.SystemSounds]::Asterisk.Play() } catch { }
        Flash-Window

        Set-Status "✅ 播放结束！现在点微信的『停止』发送" '#3ddc84' 18
        Write-Flow "ended: 播放结束，提示用户停止录音"
        $dropHint.Text = "说完啦，点微信停止 ↴"
        $script:State.Phase = 'awaitstop'
        $script:State.QuietTicks = 0
    })
    $script:RestoreTimer.Start()
}

# ---------------- 轮询：等录音开始 / 等录音结束 ----------------

$script:Ticker = New-Object System.Windows.Threading.DispatcherTimer
$script:Ticker.Interval = [TimeSpan]::FromMilliseconds(200)
$script:Ticker.Add_Tick({
    $phase = $script:State.Phase

    if ($phase -eq 'waiting') {
        if ($script:State.WaitDeadline -and (Get-Date) -gt $script:State.WaitDeadline) {
            $script:Ticker.Stop()
            Restore-DefaultDevices
            Set-Status "等太久了（2 分钟没检测到微信录音），已还原声卡。再点一次『播放』重试。" '#e06c75'
            Write-Flow "timeout: 等待超时"
            $script:State.Phase = 'idle'
            $playBtn.IsEnabled = $true
            return
        }
        $hit = Test-RecordingStarted -ProcessNames $script:State.MatchNames -BaselinePids $script:State.Baseline
        if ($hit) { Write-Flow ("detected: {0}(pid {1}) 开始录音" -f $hit.ProcessName, $hit.Pid); Start-Playback }
        return
    }

    if ($phase -eq 'awaitstop') {
        $still = Test-RecordingStarted -ProcessNames $script:State.MatchNames -BaselinePids $script:State.Baseline
        if ($still) {
            $script:State.QuietTicks = 0
        } else {
            $script:State.QuietTicks++
            if ($script:State.QuietTicks -ge 3) {   # 约 0.6 秒没有录音 = 你点停止了
                $script:Ticker.Stop()
                Restore-DefaultDevices
                Set-Status "完成 ✅ 声卡已还原，可以发下一条了" '#7b8496' 13
                Write-Flow "done: 录音结束，设备已还原"
                $dropHint.Text = "已就绪"
                $script:State.Phase = 'idle'
                Remove-Item -LiteralPath $script:State.TmpWav -ErrorAction SilentlyContinue
                $script:State.TmpWav = $null
                $playBtn.IsEnabled = $true
            }
        }
    }
})

# ---------------- 界面事件 ----------------

$win.Add_DragOver({
    param($s, $e)
    if ($e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { $e.Effects = 'Copy' } else { $e.Effects = 'None' }
    $dropZone.BorderBrush = '#3b82f6'
    $e.Handled = $true
})
$win.Add_DragLeave({ $dropZone.BorderBrush = '#2f3a52' })

$win.Add_Drop({
    param($s, $e)
    $dropZone.BorderBrush = '#2f3a52'
    $files = $e.Data.GetData([Windows.DataFormats]::FileDrop)
    if (-not $files) { return }
    $f = @($files)[0]
    if (-not (Test-Path -LiteralPath $f)) { return }
    if ($f -notmatch '\.(wav|mp3|m4a|flac|ogg|aac)$') {
        Set-Status "不支持这个格式（可拖 wav / mp3 / m4a / flac / ogg）" '#e06c75'
        return
    }
    Reset-Phase
    Restore-DefaultDevices
    $script:State.File = $f
    $script:State.Duration = Get-MediaDuration -Path $f
    $fileText.Text = Split-Path $f -Leaf
    $durText.Text = ("{0:N1} 秒" -f $script:State.Duration)
    $playBtn.IsEnabled = $true
    $saveBtn.IsEnabled = $true
    $dropHint.Text = "已就绪"
    Set-Status "拖好了 👉 点『播放』，然后去微信按录音，我会自己开始播" '#f0a04b'
    $e.Handled = $true
})

$restoreBtn.Add_Click({
    Reset-Phase
    Restore-DefaultDevices
    $playBtn.IsEnabled = [bool]$script:State.File
    Set-Status "已取消，声卡已还原" '#7b8496' 13
})

$saveBtn.Add_Click({
    if (-not $script:State.File) { return }
    $src = $script:State.File
    $dst = [IO.Path]::Combine([IO.Path]::GetDirectoryName($src),
                              [IO.Path]::GetFileNameWithoutExtension($src) + '_wx.wav')
    Set-Status "正在生成优化版…"
    try {
        $r = Optimize-ForWeChat -Path $src -OutPath $dst
        Set-Status ("✅ 已保存 {0}`n     {1} LUFS / 峰值 {2} dB" -f (Split-Path $dst -Leaf), $r.OutLufs, $r.OutPeakDb) '#3ddc84'
    } catch {
        Set-Status ("优化失败：" + $_.Exception.Message) '#e06c75'
    }
})

function Begin-Send {
    if ($script:State.Phase -ne 'idle' -or -not $script:State.File) { return }
    $playBtn.IsEnabled = $false
    Write-Flow "开始处理：$($script:State.File)"

    $tmp = Join-Path $env:TEMP ("wechat_voice_" + [guid]::NewGuid().ToString('N') + ".wav")
    try {
        if ($optCheck.IsChecked) {
            Set-Status "正在做清晰度优化…"
            $r = Optimize-ForWeChat -Path $script:State.File -OutPath $tmp
            Set-Status ("优化完成（{0} LUFS / 峰值 {1} dB），准备虚拟麦…" -f $r.OutLufs, $r.OutPeakDb) '#7b8496' 13
        } else {
            Set-Status "正在转码…" '#7b8496' 13
            [void](Convert-ToWav -Path $script:State.File -OutPath $tmp)
        }

        $script:State.TmpWav = $tmp
        $script:State.Duration = Get-MediaDuration -Path $tmp

        $script:State.Profile = $script:Apps[$appCombo.SelectedIndex]
        $script:State.MatchNames = if ($PretendProcess) { @($PretendProcess) } else { @($script:State.Profile.processes) }
        $script:State.Baseline = Get-RecordingBaseline

        Set-CableRecording
    } catch {
        Set-Status ("出错：" + $_.Exception.Message) '#e06c75'
        $playBtn.IsEnabled = $true
        return
    }

    # 进入等待：等你按微信麦克风
    $script:State.Phase = 'waiting'
    $script:State.WaitDeadline = (Get-Date).AddMinutes(2)
    $script:State.QuietTicks = 0
    $script:Ticker.Start()
    $dropHint.Text = "等你按 $($script:State.Profile.name) 录音…"
    Set-Status ("🎤 虚拟麦已就绪，现在去 $($script:State.Profile.name)：$($script:State.Profile.hint)`n检测到录音我会自动播放") '#3b82f6'
    Write-Flow ("waiting: 等待 {0} 录音（匹配 {1}）" -f $script:State.Profile.name, ($script:State.MatchNames -join ','))
}

$playBtn.Add_Click({ Begin-Send })

$win.Add_Closed({
    Reset-Phase
    Restore-DefaultDevices
})

# ---------------- 测试钩子 ----------------

if ($PreloadFile -and (Test-Path -LiteralPath $PreloadFile)) {
    $script:State.File = $PreloadFile
    $script:State.Duration = Get-MediaDuration -Path $PreloadFile
    $fileText.Text = Split-Path $PreloadFile -Leaf
    $durText.Text = ("{0:N1} 秒" -f $script:State.Duration)
    $playBtn.IsEnabled = $true
    $saveBtn.IsEnabled = $true
    $dropHint.Text = "已就绪"
    Set-Status "拖好了 👉 点『播放』，然后去微信按录音，我会自己开始播" '#f0a04b'
}

$win.Add_ContentRendered({
    if ($AutoFlow) {
        $script:AutoFlowTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:AutoFlowTimer.Interval = [TimeSpan]::FromSeconds(1)
        $script:AutoFlowTimer.Add_Tick({
            $script:AutoFlowTimer.Stop()
            Begin-Send
        })
        $script:AutoFlowTimer.Start()
    }
    if ($AutoClose -gt 0) {
        $script:AutoCloseTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:AutoCloseTimer.Interval = [TimeSpan]::FromSeconds($AutoClose)
        $script:AutoCloseTimer.Add_Tick({
            $script:AutoCloseTimer.Stop()
            $win.Close()
        })
        $script:AutoCloseTimer.Start()
    }
})
# ---------------- 自测 / 自动化 ----------------

if ($SelfTest) {
    Write-Output "SELFTEST_OK window=$($win.Title)"
    exit 0
}

if ($AutoTest) {
    if (-not $TestFile) { throw "AutoTest 需要 -TestFile" }
    if (-not (Test-Path -LiteralPath $TestFile)) { throw "找不到文件：$TestFile" }

    $tmp = Join-Path $env:TEMP ("autotest_" + [guid]::NewGuid().ToString('N') + ".wav")
    if (-not $NoOptimize) {
        $r = Optimize-ForWeChat -Path $TestFile -OutPath $tmp
        Write-Output ("optimize: {0} LUFS / {1} dBTP -> {2} LUFS / {3} dBTP (gain {4} dB)" -f `
            $r.InLufs, $r.InPeakDb, $r.OutLufs, $r.OutPeakDb, $r.GainDb)
    } else {
        [void](Convert-ToWav -Path $TestFile -OutPath $tmp)
    }

    $dur = Get-MediaDuration -Path $tmp
    Write-Output "before: playback=$((Get-AudioDevice -Playback).Name) recording=$((Get-AudioDevice -Recording).Name)"
    try {
        Set-CableRecording
        $p = Start-CableAudio -Path $tmp
        Write-Output "playing: playback=$((Get-AudioDevice -Playback).Name) recording=$((Get-AudioDevice -Recording).Name)"
        Start-Sleep -Milliseconds ([int]($dur * 1000) + 300)
    } finally {
        if ($p) { $p.Dispose() }
        Restore-DefaultDevices
        Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue
    }
    Write-Output "restored: playback=$((Get-AudioDevice -Playback).Name) recording=$((Get-AudioDevice -Recording).Name)"
    exit 0
}

$win.ShowDialog() | Out-Null









