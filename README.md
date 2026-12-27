# Chat Voice Sender · 语音条发送器

**语音 AI 再好，也发不进微信。** 这个工具补的就是最后一公里：
把任意 **wav / mp3 / m4a** 变成聊天软件里**真正的语音条**（绿色气泡），而不是一个文件卡片。

> 它不造语音，它把语音送进聊天框。

支持 **微信 / 企业微信 / QQ / 钉钉 / 飞书 / Telegram / Discord / Teams / Slack**，
以及任何"按一下开始录音"的软件（`auto` 模式不挑软件）。

> 这些软件的语音条只能由客户端自己录音产生（内部编码成 SILK / AMR，8–16 kHz 单声道），
> 你没法直接把音频文件拖进去变成语音。本工具用**虚拟声卡**绕过这个限制：
> 把音频送进「麦克风」，让软件自己去录。

> **配套项目**：[rvc-voice-pipeline](https://github.com/19230312290/rvc-voice-pipeline)
> —— 声线模型怎么练出来的（游戏 XP3 提取 → 逐页解密 → 素材质检 → RVC 训练）

![演示](docs/demo.gif)

*左边是本工具，右边是微信——拖文件、点播放、你去按录音，它自动播完并提示停止*

---

## ✨ 特性

- **多软件支持**：微信 / 企业微信 / QQ / 钉钉 / 飞书 / Telegram / Discord / Teams / Slack，配置文件一行就能加新的
- **自动识别开始录音**：点完「播放」就不用管了——它盯着 Windows 的麦克风会话，**你一按录音就自动开始播**
- **播完立刻提醒**：蜂鸣 + 任务栏闪烁 + 大字「播放结束，点停止」，不会让你多录几秒静音
- **清晰度优化**：混成单声道后调节人声频段，轻压强音，再校准响度并复测真峰值（目标 −18 LUFS，上限 −2 dBTP）
- **定向播放**：只把选中的语音送到 CABLE Input，系统默认扬声器保持不变，录音结束后还原麦克风
- **给机器人用的接口**：命令行 `Send-Voice-Auto.ps1` + 本地 HTTP API `BotServer.ps1`
- **批量模式**：整个文件夹一键处理成适合语音条的版本

## 🆚 它和「开源语音 chatbot」不是一回事

| | 开源语音 chatbot | 这个工具 |
|---|---|---|
| 听得懂（ASR） | ✅ 内置 | ❌ 不管 |
| 说得出（TTS） | ✅ 内置 | ❌ 不管（任何音频都行） |
| 在**自己的 App/网页**里说话 | ✅ | ❌ |
| 在**微信 / QQ / 钉钉**里发语音条 | ❌ 只能发文件 | ✅ **这就是它的活** |

原因很实在：**微信个人号没有「发语音条」的开放接口**，语音条只能由客户端自己录。
工具不去破解协议，而是用虚拟声卡让微信"自己录一遍"音频——所以它和任何 TTS / 变声器 /
RVC 声线模型都能串联，不需要对方改代码。

> 有官方语音 API 的平台（企业微信、钉钉、Telegram Bot）直接用 API 更干净，不需要本工具。

## 📊 效果实测

同一段 11.45 秒中文合成语音，分别用旧版和新版的默认设置处理。下表测量的是送入虚拟声卡前的 WAV。

| 版本 | 积分响度 | 真峰值 |
|---|---:|---:|
| 原始语音 | −24.08 LUFS | −0.37 dBTP |
| 旧版（51422e6） | −20.02 LUFS | −2.98 dBTP |
| 新版 | −18.39 LUFS | −2.50 dBTP |

这段样本的响度更接近目标。微信收到的语音还会受客户端录音处理和编码影响，实际听感要以接收端为准。
若原片已经削波，降低电平无法恢复丢失的波形。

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
git clone https://github.com/<你的用户名>/chat-voice-sender.git
cd chat-voice-sender
powershell -ExecutionPolicy Bypass -File install.ps1
```

## 🎬 使用

### 图形界面（推荐）

双击桌面的 **Chat Voice Sender**，或者运行 `launch.bat`：

1. **选目标软件**（下拉框，默认微信）
2. **把音频拖进窗口** → 显示文件名和时长
3. **点「播放」** → 工具切好虚拟麦并等待
4. **去软件里按录音** → 检测到后自动播放（约 0.7 秒内）
5. **播完的瞬间**：提示音 + 任务栏闪烁 + 大字「✅ 播放结束！现在点『停止』」
6. **点停止** → 约 0.6 秒后自动还原声卡

窗口里还有：

- ☑ **清晰度优化**：默认开，直接拖入原音频。若拖入已优化的 `_wx.wav`，请取消勾选，避免重复处理
- **另存优化版**：把处理后的版本存成 `xxx_wx.wav`
- **取消/还原**：中途不想发了，一键还原（关窗口也会还原）

### 支持的软件（电脑端能录音的）

| id | 软件 | 匹配进程 |
|---|---|---|
| `wechat` | 微信 | Weixin / WeChat |
| `wecom` | 企业微信 | WXWork / WeCom |
| `qq` | QQ | QQ / QQNT / QQScLauncher |
| `dingtalk` | 钉钉 | DingTalk |
| `feishu` | 飞书 | Feishu / Lark |
| `telegram` | Telegram | Telegram |
| `discord` | Discord | Discord |
| `teams` | Microsoft Teams | Teams / ms-teams |
| `slack` | Slack | slack |
| `auto` | 任意软件 | （任何新出现的录音都算） |

进程名对不上（软件改版）就用 `auto`，或者编辑 `src/apps.json` 加一条。

### ⚠️ 哪些软件用不了

这个工具的前提是**该软件的电脑版自己能录音**。以下这些**电脑端没有语音消息功能**，
选了也等不到录音，请用手机端：

| 软件 | 说明 |
|---|---|
| **抖音** | 电脑版私信只有文字/图片，没有语音消息 |
| **小红书** | 电脑版私信同样没有语音 |
| 微博 / B站私信 / 贴吧 | 电脑版都没有语音消息 |

判断方法：在软件里找**输入框旁边有没有麦克风/语音按钮**。有，就能用；
没有，那这个软件在电脑上根本发不出语音条，谁也没办法。

> 补充：即便用 `auto` 模式也没用——检测的是"有人按了录音"，
> 软件压根没这个按钮，就不会有录音会话出现。

### 命令行

```powershell
# 交互版（会等你在软件里点录音、按回车开始播）
powershell -ExecutionPolicy Bypass -File src\Send-Voice.ps1 -Path "D:\voice.wav" -App qq

# 无人值守版（自己等录音，播完就返回）
powershell -ExecutionPolicy Bypass -File src\Send-Voice-Auto.ps1 -Path "D:\voice.wav" -App qq -Json
```

### 批量优化

```powershell
powershell -ExecutionPolicy Bypass -File src\Optimize-Batch.ps1 -Folder "D:\tts\out"
```

在原目录生成 `xxx_wx.wav`；加 `-Overwrite` 直接覆盖。

---

## 🤖 给 AI 聊天机器人用

两种方式，都在 [docs/bot-api.md](docs/bot-api.md) 里有完整说明和 Python / Node 示例。

**1. 命令行**（机器人能执行进程就行）：

```powershell
powershell -ExecutionPolicy Bypass -File src\Send-Voice-Auto.ps1 -Path reply.wav -App qq -Json
```

返回 JSON：`{"ok":true,"phase":"done","detectedBy":"QQ","playedMs":7848,...}`，
退出码 `0` 成功 / `1` 出错 / `2` 超时 / `3` 取消。

**2. 本地 HTTP API**（跨语言最方便）：

```powershell
powershell -ExecutionPolicy Bypass -File src\BotServer.ps1 -Port 8765
```

```http
POST /play   {"file":"D:\\tts\\reply.wav","app":"qq","timeoutSec":120}
GET  /status → {"busy":true,"job":{"status":{"phase":"playing"}}}
POST /cancel
GET  /apps
GET  /health
```

只监听 `127.0.0.1`；需要鉴权就加 `-Token abc123`（请求头 `X-Token`）。

> 提示：全自动场景下，机器人先用 UI 自动化点「录音」，再调 `/play`，
> 工具检测到麦克风被占用就会自动播放。

---

## 🔧 它是怎么工作的

```
你的音频 ──ffmpeg处理──▶ 虚拟声卡 CABLE Input
                              │  VB-CABLE 内部回环
                              ▼
                      CABLE Output（被系统当作麦克风）
                              │
                         聊天软件录音 ──▶ 语音条
```

**三个关键点**（细节见 [docs/how-it-works.md](docs/how-it-works.md)）：

1. **软件是在你按下「录音」那一刻绑定麦克风的** —— 所以必须先切好默认麦克风，再去按录音
2. **怎么知道它按了录音** —— Windows Core Audio 会给每次麦克风占用建一个 audio session，
   里面带进程 PID 和 Active 状态；工具轮询这个信号
3. **独立选择播放设备** —— 通过 Windows 自带的 WinMM 把语音送到 CABLE Input。请让系统提示音和其他应用继续使用扬声器

---

## ⚠️ 已知限制

- 语音条大多有 **60 秒上限**，超过请分段
- 软件会重编码（SILK / AMR，8–16 kHz 单声道）**并降噪**，音质一定有损；优化只能保证"进去之前"尽量干净
- 微信 4.x 已不支持老的「改 .amr 文件」塞语音的办法
- 如果软件**不跟随系统默认麦克风**（自己在设置里选了设备），需要手动把它的麦克风设成 `CABLE Output`

## 🩺 故障排查

见 [docs/troubleshooting.md](docs/troubleshooting.md)。最常见的三条：

| 现象 | 解决 |
|---|---|
| 录出来是静音 | 软件先绑定了旧麦克风。点「播放」后再去按录音 |
| 电脑没声音了 | 检查 Windows 默认播放设备是否已手动设到 CABLE，选回原扬声器 |
| 一直等不到录音 | 软件没在用默认麦克风；或改用 `-App auto` |

## 🧪 测试

```powershell
powershell -ExecutionPolicy Bypass -File tests\self-test.ps1            # 基础：依赖/处理/界面
powershell -ExecutionPolicy Bypass -File tests\self-test.ps1 -WithAudio  # 检查定向播放和取消
powershell -ExecutionPolicy Bypass -File tests\detect-test.ps1           # 录音检测逻辑
powershell -ExecutionPolicy Bypass -File tests\flow-test.ps1             # 界面端到端（ffmpeg 模拟录音）
powershell -ExecutionPolicy Bypass -File tests\bot-test.ps1              # CLI + HTTP API
```

## 📄 许可

[MIT](LICENSE)

## 🙏 致谢

- [VB-Audio Virtual Cable](https://vb-audio.com/Cable/) — 虚拟声卡
- [AudioDeviceCmdlets](https://github.com/frgnca/AudioDeviceCmdlets) — 切换默认音频设备
- [ffmpeg](https://ffmpeg.org/) — 音频处理

---

## English

**Chat Voice Sender** turns any audio file into a real *voice message* in chat apps
(WeChat, QQ, DingTalk, Douyin, Xiaohongshu, Feishu, Telegram, Discord).

Voice messages in these apps can only be produced by the app's own recorder (SILK/AMR,
8–16 kHz mono), so a file cannot be imported. This tool routes your audio through a virtual
audio cable (VB-CABLE), so the app records it as if it came from a microphone.

- Detects when the target app starts recording (Windows Core Audio capture sessions)
- Routes only the selected WAV to VB-CABLE and restores the microphone afterwards
- Mono speech EQ, gentle compression and true-peak verification (−18 LUFS target, −2 dBTP ceiling)
- CLI (`Send-Voice-Auto.ps1`) and local HTTP API (`BotServer.ps1`) for chat bots




