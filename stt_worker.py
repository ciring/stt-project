"""STT Worker — single-process driver that runs on Windows.

Reads E:\\stt\\file_list.txt, pulls each mp4 from Ubuntu via scp, transcribes
with faster-whisper large-v3-turbo, writes a timestamped .txt under
E:\\stt\\transcripts\\<rel>.txt.  Append-only state in done.txt / failed.txt
so re-running resumes from the last completed file.
"""
import os, sys, time, subprocess, signal

VENV = r"D:\download\stt-20250805\stt-main\stt-main\venv"
sys.path.insert(0, rf"{VENV}\Lib\site-packages")
os.environ["HF_ENDPOINT"] = "https://hf-mirror.com"

BASE        = r"E:\stt"
FILE_LIST   = rf"{BASE}\file_list.txt"
DONE        = rf"{BASE}\done.txt"
FAILED      = rf"{BASE}\failed.txt"
TMP_VIDEO   = rf"{BASE}\_t.mp4"
OUT_DIR     = rf"{BASE}\transcripts"

UBUNTU      = "crs@192.168.2.117"
NAS         = "/home/crs/nas-disk"

MODEL_NAME  = "large-v3-turbo"
MODELS_DIR  = r"D:\download\stt-20250805\models"

SCP_TIMEOUT       = 600
SCP_RETRIES       = 1
MAX_CONSEC_FAILS  = 3   # stop the worker after this many consecutive failures


def log(msg):
    print(f"[{time.strftime('%H:%M:%S')}] {msg}", flush=True)


def load_set(path):
    if not os.path.exists(path):
        return set()
    with open(path, encoding="utf-8") as f:
        return {ln.strip() for ln in f if ln.strip()}


def append(path, line):
    with open(path, "a", encoding="utf-8") as f:
        f.write(line + "\n")
        f.flush()
        os.fsync(f.fileno())


def fmt_dur(sec):
    sec = int(sec)
    h, sec = divmod(sec, 3600)
    m, s   = divmod(sec, 60)
    return f"{h:d}h{m:02d}m" if h else f"{m:d}m{s:02d}s"


def fetch(rel):
    """scp Ubuntu:<NAS>/<rel> -> TMP_VIDEO.  Returns True on success."""
    src = f"{UBUNTU}:{NAS}/{rel}"
    for attempt in range(SCP_RETRIES + 1):
        try:
            if os.path.exists(TMP_VIDEO):
                os.remove(TMP_VIDEO)
        except OSError:
            pass
        r = subprocess.run(
            ["scp", "-q",
             "-o", "StrictHostKeyChecking=no",
             "-o", "ConnectTimeout=30",
             "-o", "ServerAliveInterval=15",
             src, TMP_VIDEO],
            timeout=SCP_TIMEOUT,
        )
        if r.returncode == 0 and os.path.exists(TMP_VIDEO) and os.path.getsize(TMP_VIDEO) > 0:
            return True
        if attempt < SCP_RETRIES:
            log(f"  scp retry ({attempt + 1}/{SCP_RETRIES}) ...")
            time.sleep(3)
    return False


def transcribe(model, vad_cfg):
    segs, _info = model.transcribe(
        TMP_VIDEO,
        language="zh",
        beam_size=5,
        vad_filter=True,
        vad_parameters=vad_cfg,
        condition_on_previous_text=False,
        temperature=0.0,
        compression_ratio_threshold=2.8,
        no_speech_threshold=0.5,
        log_prob_threshold=-1.0,
    )
    lines = []
    for seg in segs:
        ms  = int(seg.start * 1000)
        txt = seg.text.strip()
        if txt and len(txt) > 1:
            lines.append(
                f"[{ms // 3600000:02d}:{(ms % 3600000) // 60000:02d}:"
                f"{(ms % 60000) // 1000:02d},{ms % 1000:03d}] {txt}"
            )
    return lines


def write_output(rel, lines):
    rel_txt  = rel[:-4] + ".txt" if rel.lower().endswith(".mp4") else rel + ".txt"
    out_path = os.path.join(OUT_DIR, rel_txt.replace("/", "\\"))
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    return out_path


def cleanup_tmp():
    try:
        if os.path.exists(TMP_VIDEO):
            os.remove(TMP_VIDEO)
    except OSError:
        pass


def main():
    if not os.path.exists(FILE_LIST):
        log(f"ERROR: {FILE_LIST} not found — run scan_nas.sh from Mac first")
        sys.exit(1)

    with open(FILE_LIST, encoding="utf-8") as f:
        all_files = [ln.strip() for ln in f if ln.strip()]
    total  = len(all_files)
    done   = load_set(DONE)
    failed = load_set(FAILED)
    todo   = [r for r in all_files if r not in done and r not in failed]

    log(f"file_list: {total}   done: {len(done)}   failed: {len(failed)}   todo: {len(todo)}")
    if not todo:
        log("nothing to do — exit")
        return

    log(f"loading model {MODEL_NAME} ...")
    t0 = time.time()
    from faster_whisper import WhisperModel
    model = WhisperModel(MODEL_NAME, device="cuda", compute_type="float16",
                         download_root=MODELS_DIR)
    vad_cfg = dict(threshold=0.4, min_speech_duration_ms=800,
                   min_silence_duration_ms=2000, speech_pad_ms=600)
    log(f"model loaded in {time.time() - t0:.0f}s")
    log("=" * 60)

    consec_fail = 0
    batch_t0    = time.time()
    base_seq    = len(done) + len(failed)   # files already accounted for at start

    for idx, rel in enumerate(todo, 1):
        seq = base_seq + idx
        pct = seq * 100.0 / total
        log(f"[{seq}/{total} {pct:5.1f}%] {rel}")

        t_fetch = time.time()
        if not fetch(rel):
            log(f"  FAIL fetch — recording in failed.txt")
            append(FAILED, f"{rel}\tfetch_failed")
            failed.add(rel)
            consec_fail += 1
            if consec_fail >= MAX_CONSEC_FAILS:
                log(f"!! {consec_fail} consecutive failures — stopping worker")
                sys.exit(2)
            continue
        size_mb = os.path.getsize(TMP_VIDEO) / 1048576
        log(f"  fetched {size_mb:.1f}MB in {time.time() - t_fetch:.0f}s")

        try:
            t_tx = time.time()
            lines = transcribe(model, vad_cfg)
            out_path = write_output(rel, lines)
            elapsed  = time.time() - t_tx
            log(f"  OK {len(lines)} segs in {elapsed:.0f}s -> {out_path}")
            append(DONE, rel)
            done.add(rel)
            consec_fail = 0
        except KeyboardInterrupt:
            log("interrupted — current file NOT recorded; exiting")
            cleanup_tmp()
            sys.exit(130)
        except Exception as e:
            err = str(e).replace("\t", " ").replace("\n", " ")[:200]
            log(f"  FAIL transcribe: {err}")
            append(FAILED, f"{rel}\t{err}")
            failed.add(rel)
            consec_fail += 1
            if consec_fail >= MAX_CONSEC_FAILS:
                log(f"!! {consec_fail} consecutive failures — stopping worker")
                cleanup_tmp()
                sys.exit(2)
        finally:
            cleanup_tmp()

        if idx % 10 == 0:
            avg = (time.time() - batch_t0) / idx
            left = len(todo) - idx
            log(f"  ~~ avg {avg:.0f}s/file, ETA {fmt_dur(avg * left)} for {left} files ~~")

    log("=" * 60)
    log(f"ALL DONE — done:{len(done)}  failed:{len(failed)}  total:{total}")


if __name__ == "__main__":
    signal.signal(signal.SIGINT, signal.default_int_handler)
    main()
