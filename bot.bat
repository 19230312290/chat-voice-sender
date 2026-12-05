@echo off
rem 启动本地 HTTP API（给 AI 机器人用）
rem 默认端口 8765，可改：bot.bat 8766
set PORT=%1
if "%PORT%"=="" set PORT=8765
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\BotServer.ps1" -Port %PORT%
