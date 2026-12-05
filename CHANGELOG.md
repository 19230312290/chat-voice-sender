# Changelog

## v1.0.0 (2026-12-05)

首个版本。

- 图形界面（WPF，拖拽音频 → 切虚拟麦 → 立即播放 → 自动还原声卡）
- 清晰度优化：两遍式响度归一到 −18 LUFS、真峰值 −3 dBTP，消除削波
- 命令行版 `src/Send-Voice.ps1`
- 批量优化 `src/Optimize-Batch.ps1`
- 安装脚本 `install.ps1`（自动安装 AudioDeviceCmdlets、检查 ffmpeg / VB-CABLE、建桌面快捷方式）
- 自测脚本 `tests/self-test.ps1`（含可选的虚拟声卡端到端测试）
