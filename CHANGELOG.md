# Changelog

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
