# Changelog

## 2026-12-27

- 界面、命令行和机器人改为定向播放到 CABLE Input，保持系统默认扬声器不变，减少其他声音混入。
- 清晰度优化改为混音、均衡和轻压缩后再测响度，减少双声道输入的音量偏差。
- 调整人声频段，取消固定去齿音。限幅增加延迟补偿，并对最终 WAV 复测真峰值。
- 增加频段平衡、重采样、尾音和静音输入测试。

## v1.2.1 (2026-12-05)

- 修正软件清单：**抖音 / 小红书电脑版根本没有语音消息功能**，已从配置中移除，
  并在 README / bot-api 文档里说明"哪些软件用不了"以及怎么判断
- 新增企业微信（WXWork）、Microsoft Teams、Slack 的配置
- 文档强调前提：目标软件电脑端必须自己有录音按钮

## v1.2.0 (2026-12-05)

从"只支持微信"扩展成通用语音条工具，并留出给机器人用的接口。

- **多软件支持**：微信 / QQ / 钉钉 / 抖音 / 小红书 / 飞书 / Telegram / Discord，
  配置在 `src/apps.json`，加一条就能支持新软件；`auto` 模式不挑进程
- **通用录音检测**：不再写死微信进程，改为「新出现的 Active 录音会话」判定，
  支持 baseline 排除常驻占麦的程序
- **给机器人用的 CLI**：`src/Send-Voice-Auto.ps1`（无人值守，返回 JSON，不带交互提示）
- **本地 HTTP API**：`src/BotServer.ps1`
  - `POST /play` / `GET /status` / `POST /cancel` / `GET /apps` / `GET /health`
  - 只监听 127.0.0.1，可选 `-Token` 鉴权
- 界面新增「目标软件」下拉框
- 新增 `docs/bot-api.md`（含 Python / Node 示例），`bot.bat` 一键起服务
- 新增 `tests/bot-test.ps1`（CLI + API 端到端）
- 项目更名为 chat-voice-sender
## v1.1.0 (2026-12-05)

交互重构：**点完播放就不用管了**。

- 自动检测微信开始录音：轮询 Windows Core Audio 的音频会话，
  一旦微信占用麦克风（Active 会话、PID 匹配 Weixin/WeChat）就自动开始播放
- 播放结束立刻三重提示：扬声器提示音（走还原后的音箱，不会被录进去）+ 任务栏闪烁 + 绿色大字
- 检测到录音结束（约 0.6 秒无占用）后自动还原麦克风
- 新增「取消/还原」按钮；等待超时（2 分钟）自动取消并还原
- 新增 `tests/flow-test.ps1`：用 ffmpeg 模拟微信录音，端到端验证整条链路
- 界面按钮换成扁平圆角样式

## v1.0.0 (2026-12-05)

首个版本。

- 图形界面（WPF，拖拽音频 → 切虚拟麦 → 播放 → 自动还原声卡）
- 清晰度优化：两遍式响度归一到 −18 LUFS、真峰值 −3 dBTP，消除削波
- 命令行版 `src/Send-Voice.ps1`
- 批量优化 `src/Optimize-Batch.ps1`
- 安装脚本 `install.ps1`（自动安装 AudioDeviceCmdlets、检查 ffmpeg / VB-CABLE、建桌面快捷方式）
- 自测脚本 `tests/self-test.ps1`（含可选的虚拟声卡端到端测试）


