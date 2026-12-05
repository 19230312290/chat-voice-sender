# 语音条机器人接口（给 AI 聊天机器人 / 自动化用）

两种方式，任选：

1. **命令行**：你的机器人能执行进程就行（Python `subprocess`、Node `child_process`、Shell 都行）
2. **本地 HTTP API**：机器人在别的进程/语言里，用 HTTP 最省事

两者都是**同步语义**：调用开始 → 等目标软件开始录音 → 播放 → 返回结果。

---

## 一、命令行（最简单）

```powershell
powershell -ExecutionPolicy Bypass -File src\Send-Voice-Auto.ps1 -Path "D:\tts\reply.wav" -App qq -Json
```

| 参数 | 说明 | 默认 |
|---|---|---|
| `-Path` | 要发的音频（wav/mp3/m4a/flac/ogg） | 必填 |
| `-App` | 目标软件 id，见下表 | `auto`（任意软件录音都算） |
| `-NoOptimize` | 跳过清晰度优化 | 关（默认做优化） |
| `-TimeoutSec` | 等录音的超时 | `120` |
| `-KeepMic` | 播完继续等录音结束才还原麦克风 | 关（播完 0.7 秒还原） |
| `-Beep` | 播放结束响一声提示音 | 关 |
| `-StatusFile` | 把状态 JSON 实时写到这个文件 | 无 |
| `-CancelFile` | 出现这个文件就中止（用于远程取消） | 无 |
| `-Json` | 往 stdout 输出结果 JSON | 关 |

**退出码**：`0` 成功 / `1` 出错 / `2` 等待超时 / `3` 被取消

输出示例：

```json
{
  "ok": true,
  "phase": "done",
  "app": "qq",
  "duration": 2.31,
  "detectedMs": 4388,
  "playedMs": 7848,
  "detectedBy": "QQ",
  "lufs": -18.2,
  "peakDb": -3.4,
  "error": null
}
```

Python 调用：

```python
import json, subprocess, sys

def send_voice(path: str, app: str = "wechat") -> dict:
    p = subprocess.run(
        ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass",
         "-File", r"src\Send-Voice-Auto.ps1",
         "-Path", path, "-App", app, "-Json"],
        capture_output=True, text=True, encoding="utf-8", timeout=180,
    )
    if p.returncode != 0 and not p.stdout.strip():
        return {"ok": False, "error": p.stderr.strip(), "code": p.returncode}
    return json.loads(p.stdout)[0] if p.stdout.strip().startswith("[") else json.loads(p.stdout)

print(send_voice(r"D:\tts\reply.wav", "qq"))
```

---

## 二、本地 HTTP API

```powershell
powershell -ExecutionPolicy Bypass -File src\BotServer.ps1 -Port 8765
# 可选：-Token abc123 要求请求头 X-Token / ?token=abc123
# 可选：-DefaultApp qq
```

服务只监听 `127.0.0.1`，不会暴露到外网。

### `GET /health`

```json
{ "ok": true, "version": "1.2.0", "busy": false }
```

### `GET /apps`

```json
{
  "ok": true,
  "defaultApp": "auto",
  "apps": [
    { "id": "wechat", "name": "微信", "processes": ["Weixin", "WeChat"],
      "hint": "点微信输入框右边的麦克风开始录音", "maxSeconds": 60 }
  ]
}
```

### `POST /play`

请求体：

```json
{
  "file": "D:\\tts\\reply.wav",
  "app": "qq",
  "optimize": true,
  "timeoutSec": 120,
  "keepMic": false,
  "beep": false
}
```

响应 `202 Accepted`：

```json
{ "ok": true, "jobId": "a1b2c3d4e5f6", "status": { "jobId": "...", "alive": true, "status": { "phase": "preparing" } } }
```

> 也支持 `GET /play?file=D:\a.wav&app=qq`（适合没法发 body 的场景）。

### `GET /status`

```json
{
  "ok": true,
  "busy": true,
  "job": {
    "jobId": "a1b2c3d4e5f6",
    "alive": true,
    "file": "D:\\tts\\reply.wav",
    "app": "qq",
    "status": { "phase": "played", "duration": 2.31, "detectedMs": 4388, "playedMs": 7848 }
  }
}
```

`status.phase` 取值：`starting` → `preparing` → `waiting` → `playing` → `played` → `done`（异常时 `timeout` / `error` / `cancelled`）

### `POST /cancel`

取消当前任务并还原声卡：

```json
{ "ok": true, "cancelled": true }
```

`/play` 在忙的时候会返回 `409 busy`。

### Python 机器人示例

```python
import time, requests

BASE = "http://127.0.0.1:8765"

def say(path, app="wechat", timeout=120):
    r = requests.post(f"{BASE}/play",
                      json={"file": path, "app": app, "timeoutSec": timeout},
                      timeout=10)
    r.raise_for_status()
    job = r.json()["jobId"]

    while True:
        time.sleep(0.5)
        st = requests.get(f"{BASE}/status", timeout=5).json()
        if not st.get("busy"):
            return st
        phase = st["job"]["status"]["phase"]
        if phase in ("done", "timeout", "error", "cancelled"):
            return st

say(r"D:\tts\reply.wav", "qq")
```

### Node 示例

```js
const BASE = "http://127.0.0.1:8765";

async function say(file, app = "wechat") {
  const r = await fetch(`${BASE}/play`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ file, app }),
  });
  if (!r.ok) throw new Error(await r.text());

  for (;;) {
    await new Promise((res) => setTimeout(res, 500));
    const s = await (await fetch(`${BASE}/status`)).json();
    if (!s.busy) return s;
  }
}

await say("D:/tts/reply.wav", "dingtalk");
```

---

## 三、配合机器人时的关键点

**谁按录音键？** 这个工具只负责「把声音送进麦克风」。录音键有两种按法：

1. **人在按** —— 机器人播声音前，先在软件里点录音（工具会自动等）
2. **机器人按** —— 用 UI 自动化（pyautogui / uiautomation / AutoHotkey）点那个按钮，
   然后立刻调用本工具的 `/play`

如果是全自动，建议顺序：

```python
click_record_button()      # 你的 UI 自动化
time.sleep(0.3)            # 给软件一点时间打开麦克风
say("reply.wav", "qq")     # 工具检测到录音后自动播放
click_stop_button()        # 播完再点停止
```

`say()` 返回的 `playedMs` / `detectedMs` 可以用来判断节奏是否异常。

**并发**：同一个时间只能有一个任务（麦克风只有一条）。多机器人排队的话，在上层做队列。

**失败重试**：`exit code 2`（超时）通常意味着软件没按录音、或者没用默认麦克风，
重试前先确认目标软件的麦克风设置是「默认设备」。

## 四、支持的软件

| id | 软件 | 默认匹配的进程 |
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
| `auto` | 任意软件 | （不限定进程，任何新出现的录音都算） |

进程名对不上（新版本改名了）就直接用 `-App auto`，它不挑软件；
或者改 `src/apps.json` 加一条。

> **前提**：目标软件的**电脑版必须自己有语音消息功能**（输入框旁有麦克风按钮）。
> 抖音、小红书、微博、B站私信这些电脑版没有语音，工具对它们无效——
> 没有录音按钮就不会产生录音会话，`auto` 模式也一样等不到。

