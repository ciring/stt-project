# STT 批量转录项目说明

> 更新：2026-05-28  
> 模型：DeepSeek-V4-Pro

---

## 一、项目简介

将 Ubuntu NAS（`/home/crs/nas-disk`）中 **6,161 个 mp4 直播录像文件** 逐一传输到 Windows，利用 Windows 的 **RTX 3070 16GB 显存** 跑 **faster-whisper large-v3-turbo** 模型转录为中文文本，结果保存到 Windows E 盘 `E:\stt\transcripts\`，目录结构与 NAS 源目录一致。

### 核心性能指标

| 指标 | 值 |
|---|---|
| 模型 | large-v3-turbo（faster-whisper） |
| 推理后端 | CUDA（RTX 3070，16 GB VRAM） |
| 单个文件耗时 | ~120s（~100MB 视频，含传输+转录） |
| GPU 峰值利用率 | ~80-100% |
| VRAM 占用 | ~4.2 GB（turbo）/ ~6.5 GB（v3） |
| 6161 文件预估总时长 | ~200 小时（~8 天） |

---

## 二、项目架构

```
                         ┌──────────────┐
                         │   Mac (本机)   │
                         │  控制中枢      │
                         │  stt_batch.sh │
                         └───┬──────┬───┘
                    SSH/SCP  │      │ SSH/SCP
               ┌─────────────┘      └─────────────┐
               ▼                                  ▼
      ┌─────────────────┐              ┌──────────────────┐
      │  Ubuntu (crs)    │              │  Windows (chen)  │
      │  192.168.2.117   │  直接SCP →   │  192.168.2.241   │
      │                  │              │                  │
      │  /home/crs/      │              │  E:\stt\         │
      │    nas-disk/     │              │    _job.json     │
      │    ├─zhibo2025/  │              │    stt_worker.py │
      │    ├─zhibo2026/  │              │    videos/       │
      │    └─... (6161   │              │    transcripts/  │
      │         mp4)     │              │                  │
      └─────────────────┘              └──────────────────┘
```

## 三、工作流程

```
Mac (stt_batch.sh) 循环：

  1. 扫描 Ubuntu NAS，得到 6161 个 mp4 列表
  2. 加载已完成列表（completed.txt）→ 差集得到待处理
  3. 对每个待处理文件：

     a. 检查 GPU 温度 → ≥85°C 暂停 5 分钟
     b. 直接 SCP：Ubuntu → Windows E:\stt\_t.mp4
     c. 生成 JSON job → SCP 到 Windows E:\stt\_job.json
     d. Windows worker 拾取 job：
        - 加载模型（首次，后续复用）
        - 转录 → 写入 E:\stt\transcripts/<相对路径>.txt
        - 删除源视频节省空间
        - 写入 _job.json.done
     e. Mac 轮询 _job.json.done → 记录完成
     f. 清理临时文件
     g. 更新 ~/stt_state/completed.txt（断点续传）

  4. Ctrl+C 暂停 → 重新运行自动续传
```

## 四、项目文件清单

### Mac 端（~/Downloads/stt-project/）

| 文件 | 功能 | 用法 |
|---|---|---|
| **stt_batch.sh** | 主控制脚本，扫描→传输→调度→记录状态 | `bash stt_batch.sh` 启动，Ctrl+C 暂停，重跑续传 |
| **stt_monitor.sh** | 只读监控面板，显示进度/温度/ETA | `bash stt_monitor.sh` 随时查看 |
| **stt_worker.py** | Windows 转录 worker（自动部署到 E:\stt\） | 由 stt_batch.sh 自动启动 |

### Mac 端（状态文件 ~/stt_state/）

| 文件 | 功能 |
|---|---|
| **all_files.txt** | NAS 全量 mp4 列表缓存（首次扫描后保存） |
| **completed.txt** | 已转录完成的文件清单（一行一个相对路径） |
| **failed.txt** | 转录失败的文件清单 |
| **pending.txt** | 待处理文件（每次运行时动态生成） |

### Windows 端（E:\stt\）

| 文件 | 功能 |
|---|---|
| **stt_worker.py** | 转录 worker（常驻进程，轮询 _job.json） |
| **_job.json** | 当前转录任务（video路径 + output路径） |
| **_job.json.done** | 任务完成标记（{"ok":true/false, ...}） |
| **_worker_state.json** | Worker 状态（ready/transcribing/waiting/error） |
| **_t.mp4** | 当前传输的视频临时文件（转录后自动删除） |
| **videos/** | （空，仅为兼容性保留） |
| **transcripts/** | 转录输出目录树（与 NAS 源目录结构一致） |

### 关联位置

| 路径 | 说明 |
|---|---|
| `D:\download\stt-20250805\` | STT 项目根目录（jianchang512/stt v0.0.94，不动） |
| `D:\download\stt-20250805\stt-main\stt-main\venv\` | Python 虚拟环境（worker 使用此处的 faster-whisper） |
| `D:\download\stt-20250805\models\` | 模型文件（large-v3-turbo、large-v3） |
| `/home/crs/nas-disk/` | Ubuntu NAS 源文件（6161 个 mp4） |
| `~/.ssh/id_rsa_windows` | Mac 上 Windows SSH 私钥 |
| `~/.ssh/id_ed25519` | Mac 上 Ubuntu SSH 私钥 |

---

## 五、关键设计决策

| 决策 | 原因 |
|---|---|
| Mac 做调度 | Mac 有双方 SSH 密钥，控制逻辑不占用 Ubuntu/Windows 资源 |
| Ubuntu→Windows 直连 SCP | 带宽 665 Mbps，比 Mac 中继快 2 倍 |
| 模型常驻 Windows | 加载一次（~12s），后续文件直接推理，不停机不重复加载 |
| completed.txt 做断点 | 最简状态文件，每完成一个文件追加一行，crash 后自动续传 |
| large-v3-turbo 选型 | 质量接近 v3（~1% WER 差距），速度快 2.4x，显存省 40% |
| 温度保护 85°C | 防止长时间运行 GPU 过热 |

---

## 六、常用命令

```bash
# 启动批量转录（后台运行，不阻塞终端）
nohup bash ~/Downloads/stt-project/stt_batch.sh > /tmp/stt_batch.log 2>&1 &

# 查看实时进度
bash ~/Downloads/stt-project/stt_monitor.sh

# 查看实时日志
tail -f /tmp/stt_batch.log

# 查看完成列表
tail ~/stt_state/completed.txt

# 重新扫描 NAS（如果新增了文件）
bash ~/Downloads/stt-project/stt_batch.sh --rescan

# 手动检查 Windows worker 状态
ssh -i ~/.ssh/id_rsa_windows chenruisi@192.168.2.241 type E:\stt\_worker_state.json

# 手动检查 GPU 温度
ssh -i ~/.ssh/id_rsa_windows chenruisi@192.168.2.241 nvidia-smi
```

---

## 七、剩余工作

- [ ] 验证 stt_batch.sh 端到端跑通第一个文件
- [ ] 确保 Windows worker 被 Ubuntu SCP 唤醒（job file 轮询正常）
- [ ] 批量运行全量 6161 个文件
- [ ] 完成后清理临时文件、汇总统计
