<#
  Chat Voice Sender - 本地 HTTP 服务（给 AI 聊天机器人用）

  监听 127.0.0.1，提供几个 JSON 接口，任何语言 / 任何机器人框架都能调：
    POST /play     {"file":"D:\\a.wav","app":"qq","optimize":true,"timeoutSec":120}
    GET  /status   当前任务状态
    POST /cancel   取消当前任务（会还原声卡）
    GET  /apps     支持的软件列表
    GET  /health   健康检查

  启动：
    powershell -ExecutionPolicy Bypass -File src\BotServer.ps1 -Port 8765

  可选：
    -Token abc123    要求请求头 X-Token 或查询参数 ?token=abc123
    -DefaultApp qq   不传 app 时的默认软件
#>
param(
    [int]$Port = 8765,
    [string]$DefaultApp = 'auto',
    [string]$Token = '',
    [string]$Bind = '127.0.0.1'
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'WeChatAudio.psm1') -Force

$script:AutoScript  = Join-Path $PSScriptRoot 'Send-Voice-Auto.ps1'
$script:StatusDir   = Join-Path $env:TEMP 'chat_voice_bot'
$script:Job         = $null
$script:Version     = '1.2.0'

New-Item -ItemType Directory -Force $script:StatusDir | Out-Null

# 记住启动时的默认设备，服务退出时还原
Save-DefaultDevices

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://${Bind}:$Port/")
$listener.Start()

function Send-Json {
    param($Response, $Object, [int]$Status = 200)
    $json = if ($Object -is [string]) { $Object } else { $Object | ConvertTo-Json -Depth 8 }
    $bytes = [Text.Encoding]::UTF8.GetBytes($json)
    $Response.StatusCode = $Status
    $Response.ContentType = 'application/json; charset=utf-8'
    $Response.Headers['Access-Control-Allow-Origin'] = '*'
    $Response.ContentLength64 = $bytes.Length
    $Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $Response.OutputStream.Close()
}

function Test-Auth {
    param($Request)
    if (-not $Token) { return $true }
    $t = $Request.Headers['X-Token']
    if (-not $t) { $t = $Request.QueryString['token'] }
    return ($t -eq $Token)
}

function Get-JobState {
    if (-not $script:Job) { return $null }
    $alive = $false
    try { $alive = -not (Get-Process -Id $script:Job.Pid -ErrorAction Stop).HasExited } catch { $alive = $false }

    $status = $null
    if (Test-Path -LiteralPath $script:Job.StatusFile) {
        try { $status = Get-Content -LiteralPath $script:Job.StatusFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
    }
    [pscustomobject]@{
        jobId     = $script:Job.JobId
        pid       = $script:Job.Pid
        alive     = $alive
        file      = $script:Job.File
        app       = $script:Job.App
        startedAt = $script:Job.StartedAt
        status    = $status
    }
}

function Stop-Job {
    if (-not $script:Job) { return $false }
    if ($script:Job.CancelFile) { New-Item -ItemType File -Force -Path $script:Job.CancelFile | Out-Null }

    # 给子进程最多 6 秒自己收尾（它会还原设备）
    $waited = 0
    while ($waited -lt 60) {
        try { if ((Get-Process -Id $script:Job.Pid -ErrorAction Stop).HasExited) { break } } catch { break }
        Start-Sleep -Milliseconds 100
        $waited++
    }
    try { Stop-Process -Id $script:Job.Pid -Force -ErrorAction SilentlyContinue } catch { }

    Restore-DefaultDevices
    Save-DefaultDevices
    $script:Job = $null
    $true
}

Write-Host "Chat Voice Sender API 已启动: http://${Bind}:$Port/" -ForegroundColor Green
Write-Host "  软件列表 GET /apps | 播放 POST /play | 状态 GET /status | 取消 POST /cancel" -ForegroundColor Gray
if ($Token) { Write-Host "  需要 X-Token" -ForegroundColor Yellow }

try {
    while ($listener.IsListening) {
        $ctx = $listener.GetContext()
        $req = $ctx.Request
        $res = $ctx.Response

        try {
            if (-not (Test-Auth $req)) {
                Send-Json $res @{ ok = $false; error = 'unauthorized' } 401
                continue
            }

            $method = $req.HttpMethod
            $path = $req.Url.AbsolutePath.TrimEnd('/').ToLower()

            switch -Regex ($path) {

                '^/health$' {
                    Send-Json $res @{ ok = $true; version = $script:Version; busy = [bool]$script:Job }
                    break
                }

                '^/apps$' {
                    $apps = Get-ChatApps | ForEach-Object {
                        [pscustomobject]@{ id = $_.id; name = $_.name; processes = $_.processes; hint = $_.hint; maxSeconds = $_.maxSeconds }
                    }
                    Send-Json $res @{ ok = $true; apps = @($apps); defaultApp = $DefaultApp }
                    break
                }

                '^/status$' {
                    $state = Get-JobState
                    if (-not $state) { Send-Json $res @{ ok = $true; busy = $false } }
                    else { Send-Json $res @{ ok = $true; busy = $state.alive; job = $state } }
                    break
                }

                '^/cancel$' {
                    if ($method -ne 'POST') { Send-Json $res @{ ok = $false; error = 'use POST' } 405; break }
                    $stopped = Stop-Job
                    Send-Json $res @{ ok = $true; cancelled = $stopped }
                    break
                }

                '^/play$' {
                    if ($method -ne 'POST' -and $method -ne 'GET') { Send-Json $res @{ ok = $false; error = 'use POST' } 405; break }

                    $body = $null
                    if ($method -eq 'POST') {
                        $raw = (New-Object IO.StreamReader($req.InputStream, [Text.Encoding]::UTF8)).ReadToEnd()
                        if ($raw) { try { $body = $raw | ConvertFrom-Json } catch { Send-Json $res @{ ok = $false; error = 'invalid json' } 400; break } }
                    }

                    $file = if ($body -and $body.file) { $body.file } else { $req.QueryString['file'] }
                    $app  = if ($body -and $body.app) { $body.app } elseif ($req.QueryString['app']) { $req.QueryString['app'] } else { $DefaultApp }
                    $opt  = if ($body -and $null -ne $body.optimize) { [bool]$body.optimize } else { $true }
                    $timeout = if ($body -and $body.timeoutSec) { [int]$body.timeoutSec } else { 120 }
                    $keepMic = if ($body -and $null -ne $body.keepMic) { [bool]$body.keepMic } else { $false }

                    if (-not $file) { Send-Json $res @{ ok = $false; error = 'missing file' } 400; break }
                    if (-not (Test-Path -LiteralPath $file)) { Send-Json $res @{ ok = $false; error = "file not found: $file" } 404; break }

                    if ($script:Job) {
                        $alive = $false
                        try { $alive = -not (Get-Process -Id $script:Job.Pid -ErrorAction Stop).HasExited } catch { }
                        if ($alive) { Send-Json $res @{ ok = $false; error = 'busy'; job = (Get-JobState) } 409; break }
                    }

                    try { [void](Resolve-ChatApp -Id $app) }
                    catch { Send-Json $res @{ ok = $false; error = $_.Exception.Message } 400; break }

                    $jobId = [guid]::NewGuid().ToString('N').Substring(0, 12)
                    $statusFile = Join-Path $script:StatusDir "$jobId.json"
                    $cancelFile = Join-Path $script:StatusDir "$jobId.cancel"

                    $argList = @(
                        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script:AutoScript,
                        '-Path', $file, '-App', $app, '-TimeoutSec', $timeout,
                        '-StatusFile', $statusFile, '-CancelFile', $cancelFile, '-Json'
                    )
                    if (-not $opt)      { $argList += '-NoOptimize' }
                    if ($keepMic)       { $argList += '-KeepMic' }
                    if ($body -and $body.beep) { $argList += '-Beep' }

                    $proc = Start-Process -FilePath 'powershell' -ArgumentList $argList -PassThru -WindowStyle Hidden

                    $script:Job = [pscustomobject]@{
                        JobId      = $jobId
                        Pid        = $proc.Id
                        File       = $file
                        App        = $app
                        StartedAt  = (Get-Date).ToString('o')
                        StatusFile = $statusFile
                        CancelFile = $cancelFile
                    }
                    Send-Json $res @{ ok = $true; jobId = $jobId; status = (Get-JobState) } 202
                    break
                }

                default {
                    Send-Json $res @{ ok = $false; error = "unknown endpoint: $path" } 404
                    break
                }
            }
        }
        catch {
            try { Send-Json $res @{ ok = $false; error = $_.Exception.Message } 500 } catch { }
        }
    }
}
finally {
    try { $listener.Stop(); $listener.Close() } catch { }
    try { Restore-DefaultDevices } catch { }
    Write-Host "服务已停止，声卡已还原" -ForegroundColor Gray
}
