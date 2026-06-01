# STT 批量转录项目

把 Ubuntu NAS 上的 6161 个 mp4 直播录像，通过 Windows GPU 主机批量转录为带时间戳的中文文本。

faster-whisper `large-v3-turbo` + RTX 3070，平均 ~50s/file，约 8 天跑完全量。

---

## 架构

```
┌────────────┐                 ┌──────────────────┐
│  Mac       │  ssh / scp      │  Ubuntu          │
│ (Operator) │ ──────────────► │  192.168.2.117   │
│            │                 │  /home/crs/      │
│  scan_nas  │                 │   nas-disk/      │
│  deploy    │                 │   *.mp4 ×6161    │
│  monitor   │                 └──────────────────┘
│  stop      │                          ▲
└────────────┘                          │ scp pull (worker driven)
      │                                 │
      │ ssh / scp                       │
      ▼                                 │
┌──────────────────────────────────────────┐
│  Windows  192.168.2.241                  │
│  RTX 3070 16GB                           │
│                                          │
│  E:\stt\                                 │
│    file_list.txt   ← 一次性扫描结果        │
│    stt_worker.py   ← 单进程主程序          │
│    start.bat       ← 双击启动             │
│    done.txt        ← 断点续传状态         │
│    failed.txt                            │
│    transcripts\<rel>.txt                 │
└──────────────────────────────────────────┘
```

**核心原则**：主程序在 Windows（GPU 所在）。文件传输只走 Windows→Ubuntu pull 这条已验证可靠的方向。Mac 只做扫描、部署、监控、停止，不持有数据流。

---

## 文件清单

| 文件 | 跑哪 | 角色 |
|---|---|---|
| `scan_nas.sh` | Mac | 扫 NAS → 同步 file_list.txt 到 Windows。默认**增量**（只追加新文件），`--full` 全量重建 |
| `deploy.sh` | Mac | 一次性：部署 worker / start.bat / status_snapshot.ps1 到 Windows |
| `stt_worker.py` | Windows | 主程序：读列表 → scp 拉文件 → 转录 → 写 .txt → 追加 done.txt |
| `start.bat` | Windows | 双击启动 worker（venv python） |
| `status_snapshot.ps1` | Windows | 给 monitor 用的状态快照（PowerShell 单次输出） |
| `monitor.sh` | Mac | watch 模式监控（5s 刷新，进度/速率/ETA/GPU） |
| `stop.sh` | Mac | SSH 杀 Windows python 进程 |

详见 [`设计.md`](设计.md) 和 [`执行清单.md`](执行清单.md)。

`legacy/` 里是旧的 Mac→Windows 调度方案的脚本，因为 SCP 写不进 E 盘等问题最终被替换。`legacy/项目开发日志.md` 记录了所有踩过的坑，留作历史参考。

---

## 快速开始

前提：Mac 已配 `~/.ssh/id_rsa_windows`（Windows）和 `~/.ssh/id_ed25519`（Ubuntu）。Windows 上有 venv（`D:\download\stt-20250805\stt-main\stt-main\venv`）和模型。

```bash
# 1. 扫描 NAS（增量：只追加新文件到 file_list.txt，~10s）
bash scan_nas.sh
#    首次部署或想重建完整列表时用全量：
#    bash scan_nas.sh --full

# 2. 部署 worker 到 Windows
bash deploy.sh

# 3. 走到 Windows，双击 E:\stt\start.bat（cmd 窗口里看实时日志）

# 4. Mac 上看监控
bash monitor.sh

# 中断 / 恢复：Ctrl+C 当前 worker，或 Mac 跑 bash stop.sh
#              重新双击 start.bat 自动从 done.txt 续跑

# NAS 新增了录像后：再跑一次 bash scan_nas.sh（只追加增量），
#              然后重新双击 start.bat，worker 靠 done.txt 跳过旧文件，只转录新增的。
```

---

## 设计决策

| 决策 | 理由 |
|---|---|
| 主程序在 Windows 单进程跑 | GPU 在那；Windows 反正要常开 8 天；消除两进程协调的全部坑（旧设计 IPC 文件触发了 5+ 个问题） |
| 文件传输只用 Windows→Ubuntu pull | Mac→Windows scp 写不进 E 盘是 OpenSSH SFTP 子系统限制；Windows 主动拉绕过这一切 |
| file_list 增量追加 | NAS 会持续新增录像；重扫只追加新文件、保留原有顺序，worker 靠 done.txt 跳过已完成项 |
| done.txt + fsync 立即落盘 | crash 不丢进度，重启自动续传 |
| 连续 3 次失败自停 | 防止偶发问题（NAS 断连、磁盘满）批量产生坏数据 |

---

## 模型参数

```python
WhisperModel("large-v3-turbo", device="cuda", compute_type="float16",
             download_root=r"D:\download\stt-20250805\models")

vad = dict(threshold=0.4, min_speech_duration_ms=800,
           min_silence_duration_ms=2000, speech_pad_ms=600)

transcribe(language="zh", beam_size=5, vad_filter=True, vad_parameters=vad,
           condition_on_previous_text=False, temperature=0.0,
           compression_ratio_threshold=2.8, no_speech_threshold=0.5,
           log_prob_threshold=-1.0)
```

**输出格式**：每行 `[HH:MM:SS,mmm] 文本`，UTF-8。

---

## 已知限制

- 内网部署，IP / 路径硬编码（不打算抽象出来）
- `stop.sh` 会杀掉 Windows 上所有 `python.exe` — 假设 worker 是这台机器上唯一的 python 进程
- 失败文件会写入 `failed.txt` 永久跳过；想重跑要手动从 `failed.txt` 删掉对应行
- 转录质量在中文同音字偶有错误（"服/浮"等），large-v3 比 turbo 好但慢 2.1×

---

## License

个人项目，未授权。代码可读可学。
