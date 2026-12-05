# 故障排查

## 录音是空的 / 前面几秒没声音

**最常见**：微信在你点录音时就绑定了麦克风，而那时默认麦克风还没切过去。

处理：

1. 关闭微信录音，重新来一遍
2. 顺序必须是：**拖文件 → 看到「虚拟麦已就绪」→ 去微信点录音 → 回来点播放**
3. 如果还是空，用 Windows「录音机」测一下 `CABLE Output`：
   播放音频时录音机应该有波形。没有波形 = 虚拟声卡这条线本身没通

## 微信不跟系统默认麦克风走

有些微信版本自己在设置里存了麦克风选择：

- 微信 → 设置 → 音视频通话 / 语音 → 麦克风 → 选 `CABLE Output (VB-Audio Virtual Cable)`
- 发完记得改回来

## 点完「播放」等了很久没动静

工具在等 Windows 报告「微信开始录音」。2 分钟没等到会自动取消并还原声卡。

可能原因：

- **微信没在用默认麦克风**：微信设置 → 音视频 → 麦克风，要选成
  `CABLE Output (VB-Audio Virtual Cable)`，或者选「默认设备」
- **微信录音用的是另一个进程**：极少数版本录音进程名不叫 `Weixin` / `WeChat`。
  可以用 `tests\detect-test.ps1` 的思路排查：录音时看看哪个 PID 有 Active 会话
- **设备被别的程序独占**：关掉其他占麦的程序（会议软件、录屏软件）

## 检测到了但没播

- 看窗口状态是不是停在「正在播放」：可能系统没把音频路由过去
- 检查 `CABLE Input` 的音量是不是 0 或被静音（控制面板 → 声音 → 播放）

## 播完了但没听到提示音

提示音走的是你**还原后的扬声器**。如果当时系统音量很小 / 静音，就听不到；
窗口闪烁和绿色大字仍然有效。
## 电脑突然没声音了

默认播放设备还停在 `CABLE Input`。

- 点窗口里的 **「还原声卡」**
- 或者直接关掉窗口（关闭时会自动还原）
- 或者手动：右下角音量图标 → 选回你的扬声器

## 提示「找不到 VB-CABLE 设备」

1. 是否装了这个驱动：<https://vb-audio.com/Cable/>
2. 是否**右键以管理员身份**运行了 `VBCABLE_Setup_x64.exe`
3. **装完必须重启**
4. 设备管理器 → 声音、视频和游戏控制器 里应该能看到 `VB-Audio Virtual Cable`

## 提示「缺少 AudioDeviceCmdlets」

```powershell
Install-Module AudioDeviceCmdlets -Scope CurrentUser -Force
```

如果提示需要 NuGet：

```powershell
Install-PackageProvider -Name NuGet -Force
Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
```

## 提示「缺少 ffmpeg」

```powershell
winget install --id Gyan.FFmpeg -e
```

装完要重新打开终端（刷新 PATH）。

## 声音糊 / 有爆音 / 齿音刺

- 确认勾选了「清晰度优化」
- 源文件本身削波严重的话，用 **「另存优化版」** 生成 `xxx_wx.wav` 再用
- 如果原音频特别轻（比如 −30 LUFS），优化会把底噪也抬起来，建议先降噪

## 语音条只有 1 秒或提示太短

微信要求语音有一定长度（大约 ≥1 秒）。太短的话可以在音频前后各留 0.2 秒静音：

```powershell
ffmpeg -i in.wav -af "adelay=200|200,apad=pad_dur=0.2" -ac 1 out.wav
```

## 超过 60 秒

微信语音条上限 60 秒。要么切段发，要么用「文件」发送。

## 声音听起来像被压过 / 很闷

微信那边的 SILK 编码 + 降噪是固定处理，无法绕过。
能做的就是保证送进去的音频是干净的、响度合适的（本工具已处理）。

## 播放时用户听不到声音

正常现象：音频走的是虚拟线，直接进了微信的麦克风，不会从扬声器出来。
如果同时想自己听到，可以把 CABLE Input 设成「侦听」设备
（控制面板 → 声音 → 录制 → CABLE Output → 属性 → 侦听 → 勾选「侦听此设备」）。

