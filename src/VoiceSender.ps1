<#
  WeChat Voice Sender - 图形界面

  把音频拖进窗口 -> 自动切虚拟麦 -> 你在微信点录音 -> 点播放 -> 播完自动还原。

  参数（主要给自动化测试用）：
    -SelfTest        只加载界面然后退出（验证 XAML）
    -AutoTest        不开界面，跑一遍「处理 -> 切设备 -> 播放 -> 还原」
    -TestFile <path> AutoTest 用的音频
    -NoOptimize      AutoTest 时跳过清晰度优化
#>
param(
    [switch]$SelfTest,
    [switch]$AutoTest,
    [string]$TestFile,
    [switch]$NoOptimize
)

$ErrorActionPreference = 'Stop'

trap {
    $msg = "启动失败：`n" + $_.Exception.Message + "`n`n" + ($_.ScriptStackTrace -join "`n")
    try { $msg | Out-File "$env:TEMP\wechat_voice_sender_error.log" -Append -Encoding UTF8 } catch { }
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show($msg, 'WeChat Voice Sender · 出错了', 'OK', 'Error') | Out-Null
    } catch { Write-Host $msg }
    exit 1
}

Import-Module (Join-Path $PSScriptRoot 'WeChatAudio.psm1') -Force
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

# 隐藏控制台（WPF 窗口不受影响）
try {
    Add-Type -Name Con -Namespace Win32 -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
'@
    $h = [Win32.Con]::GetConsoleWindow()
    if ($h -ne [IntPtr]::Zero) { [void][Win32.Con]::ShowWindow($h, 0) }
} catch { }

$script:State = @{ File = $null; Duration = 0; Busy = $false }

$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="WeChat Voice Sender" Height="470" Width="560"
        WindowStartupLocation="CenterScreen" ResizeMode="CanMinimize"
        Background="#12141a" AllowDrop="True" FontFamily="Microsoft YaHei UI">
  <Window.Resources>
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

    <StackPanel Grid.Row="2" Orientation="Horizontal" Margin="2,0,0,8">
      <CheckBox Name="OptCheck" IsChecked="True" Foreground="#cfd7e6" VerticalAlignment="Center"
                Content="清晰度优化（-18 LUFS / 峰值 -3 dB，去低频轰鸣 + 轻去齿音）"/>
    </StackPanel>

    <TextBlock Grid.Row="3" Name="Status" Text="等待文件…" Foreground="#f0a04b" FontSize="13" Margin="0,0,0,12"
               TextWrapping="Wrap"/>

    <StackPanel Grid.Row="4" Orientation="Horizontal" HorizontalAlignment="Right">
      <Button Name="SaveBtn" Style="{StaticResource FlatButton}" Content="另存优化版" Width="112" Height="34" Margin="0,0,10,0" IsEnabled="False"
              Background="#232a38" Foreground="#cfd7e6" BorderThickness="0"/>
      <Button Name="RestoreBtn" Style="{StaticResource FlatButton}" Content="还原声卡" Width="96" Height="34" Margin="0,0,10,0"
              Background="#232a38" Foreground="#cfd7e6" BorderThickness="0"/>
      <Button Name="PlayBtn" Style="{StaticResource FlatButton}" Content="播放" Width="140" Height="34" IsEnabled="False"
              Background="#3b82f6" Foreground="White" BorderThickness="0" FontWeight="SemiBold"/>
    </StackPanel>
  </Grid>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$win = [Windows.Markup.XamlReader]::Load($reader)

$dropZone    = $win.FindName('DropZone')
$dropHint    = $win.FindName('DropHint')
$fileText    = $win.FindName('FileText')
$durText     = $win.FindName('DurText')
$status      = $win.FindName('Status')
$playBtn     = $win.FindName('PlayBtn')
$restoreBtn  = $win.FindName('RestoreBtn')
$optCheck    = $win.FindName('OptCheck')
$saveBtn     = $win.FindName('SaveBtn')

# ---------------- 事件 ----------------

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
        $status.Text = "不支持这个格式（可拖 wav / mp3 / m4a / flac / ogg）"
        return
    }

    $script:State.File = $f
    $script:State.Duration = Get-MediaDuration -Path $f
    $fileText.Text = Split-Path $f -Leaf
    $durText.Text = ("{0:N1} 秒" -f $script:State.Duration)
    $playBtn.IsEnabled = $true
    $saveBtn.IsEnabled = $true

    # 关键：在用户点微信录音之前就把麦克风切过去
    try {
        Set-CableRecording
        $status.Text = "虚拟麦已就绪 ✅ 现在去微信点『录音』，回来点『播放』（立即开始）"
        $dropHint.Text = "已就绪（虚拟麦已开）"
    } catch {
        $status.Text = "切虚拟麦失败：" + $_.Exception.Message
    }
    $e.Handled = $true
})

$restoreBtn.Add_Click({
    Restore-DefaultDevices
    $status.Text = "声卡已还原"
})

$saveBtn.Add_Click({
    if (-not $script:State.File) { return }
    $src = $script:State.File
    $dst = [IO.Path]::Combine([IO.Path]::GetDirectoryName($src),
                              [IO.Path]::GetFileNameWithoutExtension($src) + '_wx.wav')
    $status.Text = "正在生成优化版…"
    try {
        $r = Optimize-ForWeChat -Path $src -OutPath $dst
        $status.Text = ("✅ 已保存 {0}`n     {1} LUFS / 峰值 {2} dB" -f (Split-Path $dst -Leaf), $r.OutLufs, $r.OutPeakDb)
    } catch {
        $status.Text = "优化失败：" + $_.Exception.Message
    }
})

$playBtn.Add_Click({
    if ($script:State.Busy -or -not $script:State.File) { return }
    $script:State.Busy = $true
    $playBtn.IsEnabled = $false

    $tmp = Join-Path $env:TEMP ("wechat_voice_" + [guid]::NewGuid().ToString('N') + ".wav")
    try {
        if ($optCheck.IsChecked) {
            $status.Text = "正在做清晰度优化…"
            $r = Optimize-ForWeChat -Path $script:State.File -OutPath $tmp
            $status.Text = ("优化完成：{0} LUFS / 峰值 {1} dB → 切声卡…" -f $r.OutLufs, $r.OutPeakDb)
        } else {
            $status.Text = "正在转码…"
            [void](Convert-ToWav -Path $script:State.File -OutPath $tmp)
        }

        $script:TmpWav = $tmp
        $script:State.Duration = Get-MediaDuration -Path $tmp

        Set-CableRecording   # 幂等：用户可能先拖了文件又重开过微信
        Set-CablePlayback
    } catch {
        $status.Text = "出错：" + $_.Exception.Message
        $script:State.Busy = $false
        $playBtn.IsEnabled = $true
        return
    }

    # 立即播放，播完 + 2 秒尾巴自动还原
    $status.Text = "▶ 正在播放…（你听不到，走的是虚拟线）"
    $script:Player = New-Object System.Media.SoundPlayer $script:TmpWav
    $script:Player.Play()

    $ms = [int](($script:State.Duration * 1000) + 2000)
    $script:RestoreTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:RestoreTimer.Interval = [TimeSpan]::FromMilliseconds($ms)
    $script:RestoreTimer.Add_Tick({
        $script:RestoreTimer.Stop()
        Restore-DefaultDevices
        Remove-Item $script:TmpWav -ErrorAction SilentlyContinue
        $status.Text = "✅ 播完了 → 回微信点『停止』发送（声卡已还原）"
        $script:State.Busy = $false
        $playBtn.IsEnabled = $true
    })
    $script:RestoreTimer.Start()
})

$win.Add_Closed({ Restore-DefaultDevices })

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
    Set-CableRecording
    Set-CablePlayback
    Write-Output "switched: playback=$((Get-AudioDevice -Playback).Name) recording=$((Get-AudioDevice -Recording).Name)"

    $p = New-Object System.Media.SoundPlayer $tmp
    $p.Play()
    Write-Output ("playing {0:N1}s ..." -f $dur)
    Start-Sleep -Milliseconds ([int]($dur * 1000) + 1800)

    Restore-DefaultDevices
    Remove-Item $tmp -ErrorAction SilentlyContinue
    Write-Output "restored: playback=$((Get-AudioDevice -Playback).Name) recording=$((Get-AudioDevice -Recording).Name)"
    exit 0
}

$win.ShowDialog() | Out-Null

