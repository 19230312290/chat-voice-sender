# WeChat Voice Sender · 微信语音条发送器

把任意 **wav / mp3 / m4a** 变成微信里**真正的语音条**（绿色气泡），而不是一个文件卡片。

> 微信的语音条只能由客户端自己录音产生（内部编码成 SILK、8–16 kHz 单声道），
> 你没法直接把音频文件拖进去变成语音。这个工具用**虚拟声卡**绕过这个限制：
> 把音频送进「麦克风」，让微信自己去录。

![界面截图](docs/screenshot.png)

---

## ✨ 特性

- **拖拽即用**：把音频拖进窗口就行
- **自动识别微信录音**：点完「播放」就不用管了——它会盯着 Windows 的麦克风会话，**你一按微信录音就自动开始播**
- **播完立刻提醒**：蜂鸣 + 任务栏闪烁 + 大字「播放结束，点微信停止」，不会让你多录几秒静音
- **清晰度优化**：两遍式响度归一（目标 −18 LUFS / 真峰值 ≤ −2 dBTP），消除削波，去掉低频轰鸣和刺耳齿音
- **自动还原**：你点停止后自动把默认声卡换回去
- **批量模式**：整个文件夹一键处理成适合微信的版本
- **命令行模式**：可以接在 TTS / 变声器后面做流水线

## 📊 效果实测

同一段 TTS 输出（本身峰值就削波了）：

| | 响度 | 真峰值 | 状态 |
|---|---|---|---|
| 处理前 | −13.37 LUFS | **+0.36 dBTP** | 已削波，微信再压一遍更糊 |
| 处理后 | −18.24 LUFS | **−3.43 dBTP** | 不削波，给编码器留足余量 |

很多 TTS 的输出都会直接顶到 0 dBFS（实测某 IndexTTS 输出目录里 17 个文件有 12 个削波）；
微信还有自己的 AGC，喂太响只会在编码前就失真。

---

## 📦 依赖

| 组件 | 用途 | 安装 |
|---|---|---|
| Windows 10/11 + PowerShell 5.1+ | 运行环境 | 系统自带 |
| [ffmpeg](https://www.gyan.dev/ffmpeg/builds/) | 音频处理 | `winget install --id Gyan.FFmpeg -e` |
| [VB-CABLE](https://vb-audio.com/Cable/) | 虚拟声卡 | 下载后**管理员**运行 `VBCABLE_Setup_x64.exe`，重启 |
| [AudioDeviceCmdlets](https://www.powershellgallery.com/packages/AudioDeviceCmdlets) | 切换默认设备 | `install.ps1` 会自动装 |

## 🚀 安装

```powershell
git clone https://github.com/<你的用户名>/wechat-voice-sender.git
cd wechat-voice-sender
powershell -ExecutionPolicy Bypass -File install.ps1
```

`install.ps1` 会检查 PowerShell / 装 AudioDeviceCmdlets / 检查 ffmpeg 和 VB-CABLE / 在桌面建快捷方式。

## 🎬 使用

### 图形界面（推荐）

双击桌面的 **WeChat Voice Sender**，或者直接运行 `launch.bat`：

1. **把音频拖进窗口** → 显示文件名和时长
2. **点「播放」** → 工具切好虚拟麦，状态变成
   「🎤 虚拟麦已就绪，现在去微信按住/点击麦克风开始说话」
3. **去微信按录音** → 工具**检测到麦克风被占用**，自动开始播放（约 0.7 秒内）
4. **播完的一瞬间**：扬声器响一声提示音 + 任务栏闪烁 + 窗口大字「✅ 播放结束！现在点微信的『停止』」
5. **你点微信停止** → 约 0.6 秒后工具检测到录音结束，自动把声卡还原

全程你只需要：拖文件 → 点播放 → 按录音 → 按停止。

窗口里还有：

- ☑ **清晰度优化**：默认开，播放前自动处理
- **另存优化版**：把处理后的版本存成 `xxx_wx.wav`
- **取消/还原**：中途不想发了，一键把声卡换回去（关窗口也会自动还原）

### 命令行

```powershell
powershell -ExecutionPolicy Bypass -File src\Send-Voice.ps1 -Path "D:\voice.wav"
```

### 批量优化

```powershell
powershell -ExecutionPolicy Bypass -File src\Optimize-Batch.ps1 -Folder "D:\tts\out"
```

在原目录生成 `xxx_wx.wav`；加 `-Overwrite` 直接覆盖原文件。

---

## 🔧 它是怎么工作的

```
┌──────────┐   ┌─────────────────┐   ┌──────────────┐
│ 你的音频  │──▶│ ffmpeg 处理链    │──▶│ 虚拟声卡      │
│ wav/mp3  │   │ 高通/去齿音/归一 │   │ CABLE Input  │
└──────────┘   └─────────────────┘   └──────┬───────┘
                                            │
                                    ┌───────▼───────┐
                                    │ CABLE Output  │  ← 被当作"麦克风"
                                    └───────┬───────┘
                                            │
                                    ┌───────▼───────┐
                                    │   微信录音     │──▶ 绿色语音条
                                    └───────────────┘
```

**最关键的坑**：微信是在你**点录音那一刻**打开麦克风的。
所以必须**先切好默认麦克风，再去微信点录音**——播放时才切已经晚了，微信早就绑在原来的麦克风上，录到的是一片静音。
本工具在「拖入文件」时就切麦克风，播放时才切扬声器（这样你在等待期间还能听到电脑的其他声音）。

细节见 [docs/how-it-works.md](docs/how-it-works.md)。

---

## ⚠️ 已知限制

- 语音条**最长 60 秒**（微信限制），超过请分段或直接发文件
- 微信会把音频重编码成 SILK（8–16 kHz 单声道）**并做降噪**，所以音质一定有损；
  优化只能保证「进去之前」尽量干净
- 微信 4.x 已经不支持老的「改 .amr 文件」把音频塞进语音条的办法
- 部分微信版本如果**不跟随系统默认麦克风**，需要在微信「设置 → 音视频」里手动选 `CABLE Output`

## 🩺 故障排查

| 现象 | 原因 / 解决 |
|---|---|
| 录出来是静音 | 微信先绑定了旧麦克风。先拖文件（切麦）再去微信点录音 |
| 电脑突然没声音 | 默认播放设备停在 CABLE 了，点窗口里的「还原声卡」，或关掉窗口 |
| 提示「找不到 VB-CABLE」 | 没装或没重启，重装 VB-CABLE 并重启 |
| 声音很糊/爆音 | 关掉「清晰度优化」以外的情况请开着；源文件削波严重时可用「另存优化版」 |
| 播放了但没声音进微信 | 检查微信是否用了别的麦克风；或用系统「录音机」测一下 `CABLE Output` 有没有信号 |

更多见 [docs/troubleshooting.md](docs/troubleshooting.md)。

## 🧪 测试

```powershell
# 基础自测：依赖、音频处理、界面加载（不需要麦克风）
powershell -ExecutionPolicy Bypass -File tests\self-test.ps1

# 加上虚拟声卡的真实播放
powershell -ExecutionPolicy Bypass -File tests\self-test.ps1 -WithAudio

# 端到端流程：用 ffmpeg 假装微信开始录音，验证「检测→自动播放→提示→还原」
powershell -ExecutionPolicy Bypass -File tests\flow-test.ps1

# 只验证录音检测逻辑
powershell -ExecutionPolicy Bypass -File tests\detect-test.ps1
```

## 📄 许可

[MIT](LICENSE)

## 🙏 致谢

- [VB-Audio Virtual Cable](https://vb-audio.com/Cable/) — 虚拟声卡
- [AudioDeviceCmdlets](https://github.com/frgnca/AudioDeviceCmdlets) — 切换默认音频设备
- [ffmpeg](https://ffmpeg.org/) — 音频处理

---

## English

**WeChat Voice Sender** turns any audio file into a real WeChat *voice message* bubble.

WeChat only creates voice bubbles from its own microphone recording (SILK, 8–16 kHz mono),
so a file cannot be imported as a voice message. This tool routes your audio through a
virtual audio cable (VB-CABLE), so WeChat records it as if it came from a microphone.

Features: drag & drop WPF UI, two-pass loudness normalisation (−18 LUFS / −3 dBTP, removes
clipping), automatic device switching and restoration, CLI and batch modes.

Requirements: Windows 10/11, PowerShell 5.1+, ffmpeg, VB-CABLE, AudioDeviceCmdlets.

The critical detail: WeChat binds the microphone the moment you press *record*.
Switch the default microphone **before** starting the recording — that is exactly what this
tool does when you drop a file.

