#!/bin/bash
# ============================================================
# STT Batch Controller
# Run:    bash ~/Downloads/stt-project/stt_batch.sh
# Detach: bash ~/Downloads/stt-project/stt_batch.sh --detach
#         (continues running after terminal closes)
# Stop:   bash ~/Downloads/stt-project/stt_stop.sh
# ============================================================
set -o pipefail

# Detach mode: re-exec self without controlling terminal
if [ "${1:-}" = "--detach" ]; then
    LOG="$HOME/stt_state/stt_batch.log"
    mkdir -p "$HOME/stt_state"
    setsid bash "$0" > "$LOG" 2>&1 < /dev/null &
    NEW_PID=$!
    disown
    sleep 2
    if kill -0 "$NEW_PID" 2>/dev/null; then
        echo "Started in background. PID: $NEW_PID"
        echo "Log:     tail -f $LOG"
        echo "Monitor: bash ~/Downloads/stt-project/stt_monitor.sh"
        echo "Stop:    bash ~/Downloads/stt-project/stt_stop.sh"
    else
        echo "Failed to start. Check $LOG"
    fi
    exit 0
fi

WIN="chenruisi@192.168.2.241"
UBU="crs@192.168.2.117"
WKEY="$HOME/.ssh/id_rsa_windows"
NAS="/home/crs/nas-disk"
ST="$HOME/stt_state"
JOB="E:/stt/_job.json"
PAUSE_GPU=85
PID_FILE="$ST/stt_batch.pid"
LOG_FILE="$ST/stt_batch.log"

mkdir -p "$ST"; cd "$ST"

# ──────────────────────────────────────
# LOCK: refuse if already running
# ──────────────────────────────────────
if [ -f "$PID_FILE" ]; then
    OLD_PID=$(cat "$PID_FILE")
    if kill -0 "$OLD_PID" 2>/dev/null; then
        echo "ERROR: stt_batch already running (PID $OLD_PID)"
        echo "       Stop it first:  bash $HOME/Downloads/stt-project/stt_stop.sh"
        exit 1
    else
        echo "Stale PID file (process $OLD_PID dead), cleaning up..."
        rm -f "$PID_FILE"
    fi
fi

echo $$ > "$PID_FILE"
echo "Started PID $$ — PID file: $PID_FILE"

# ── Cleanup on exit (Ctrl+C, kill, normal exit) ──
cleanup() {
    rm -f "$PID_FILE"
    echo ""
    echo "[$(date +%T)] stt_batch exited (PID file removed)"
}
trap cleanup EXIT

echo "[$(date +%F\ %T)] === BATCH START PID=$$ ==="
echo "[$(date +%F\ %T)] === BATCH START PID=$$ ===" >> "$LOG_FILE"

# ──────────────────────────────────────
# START WORKER on Windows
# ──────────────────────────────────────
WS=$(ssh -i "$WKEY" -o ConnectTimeout=8 "$WIN" \
    'type E:\stt\_worker_state.json 2>nul' 2>/dev/null)
STS=$(echo "$WS" | python3 -c "import json,sys;print(json.load(sys.stdin).get('status','?'))" 2>/dev/null || echo "?")

if echo "$STS" | grep -q "ready\|waiting"; then
    echo "Worker: alive ($STS)"
elif echo "$STS" | grep -q "transcribing"; then
    echo "Worker: busy — continuing"
else
    echo "Starting worker..."
    scp -q -o StrictHostKeyChecking=no -i "$WKEY" \
        "$HOME/Downloads/stt-project/stt_worker.py" "${WIN}:E:/stt/stt_worker.py" 2>/dev/null
    ssh -i "$WKEY" "$WIN" \
        "powershell -Command \"Stop-Process -Name python -Force -ErrorAction SilentlyContinue; Start-Sleep 3; Start-Process -FilePath 'D:\\download\\stt-20250805\\stt-main\\stt-main\\venv\\Scripts\\python.exe' -ArgumentList 'E:\\stt\\stt_worker.py' -WorkingDirectory 'D:\\download\\stt-20250805\\stt-main\\stt-main' -WindowStyle Hidden\"" 2>/dev/null
    for i in $(seq 1 60); do
        sleep 3
        WS=$(ssh -i "$WKEY" -o ConnectTimeout=8 "$WIN" \
            'type E:\stt\_worker_state.json 2>nul' 2>/dev/null)
        STS=$(echo "$WS" | python3 -c "import json,sys;print(json.load(sys.stdin).get('status','?'))" 2>/dev/null || echo "?")
        echo "$STS" | grep -q "ready\|waiting\|transcribing" && { echo "Worker: $STS ($((i*3))s)"; break; }
        [ $((i % 10)) -eq 0 ] && echo ".${i}x3s"
    done
fi

# ──────────────────────────────────────
# GPU TEMP helper
# ──────────────────────────────────────
gpu_temp() {
    ssh -i "$WKEY" -o ConnectTimeout=5 "$WIN" \
        'nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader' 2>/dev/null | tr -d ' \r'
}

# ──────────────────────────────────────
# MAIN
# ──────────────────────────────────────
echo ""
echo "=== Scanning NAS ==="
if [ ! -f all_files.txt ] || [ "${1:-}" = "--rescan" ]; then
    ssh "$UBU" "find $NAS -name '*.mp4' -type f 2>/dev/null | sort" | sed "s|^$NAS/||" > all_files.txt
fi
TOTAL=$(wc -l < all_files.txt | tr -d ' ')

touch completed.txt failed.txt
DONE=$(wc -l < completed.txt | tr -d ' ')
FAIL=$(wc -l < failed.txt | tr -d ' ')
echo "Total:$TOTAL | Done:$DONE | Failed:$FAIL | Left:$((TOTAL-DONE-FAIL))"

comm -23 all_files.txt <(sort completed.txt failed.txt 2>/dev/null) > pending.txt
PENDING=$(wc -l < pending.txt | tr -d ' ')
[ "$PENDING" = "0" ] && { echo "All done!"; exit 0; }

echo ""
echo "=== BEGIN ($PENDING files) ==="
START_TS=$(date +%s)
COUNT=$DONE

while IFS= read -r rel; do
    [ -z "$rel" ] && continue
    COUNT=$((COUNT + 1))
    NAME="${rel##*/}"
    mp4="$NAS/$rel"  # full path for SCP source on Ubuntu
    PCT=$(python3 -c "print(f'{$COUNT * 100 / $TOTAL:.1f}')" 2>/dev/null || echo "?")

    # GPU guard
    GT=$(gpu_temp)
    while [ "${GT:-0}" -ge "$PAUSE_GPU" ] 2>/dev/null; do
        echo "[$(date +%T)] GPU ${GT}C >= ${PAUSE_GPU}C — pause 5min"
        sleep 300
        GT=$(gpu_temp)
    done

    printf "[%s] %5s%% (%d/%d) GPU:%sC " "$(date +%T)" "$PCT" "$COUNT" "$TOTAL" "${GT:-?}"

    # ── Transfer: SSH to Ubuntu, SCP from there to Windows ──
    # Ubuntu has SSH key to Windows (ed25519 in ~/.ssh/id_ed25519)
    # Mac→Ubuntu uses id_ed25519, Ubuntu→Windows uses id_ed25519 too
    TMP="E:/stt/_t.mp4"
    ssh -o StrictHostKeyChecking=no -o ConnectTimeout=60 "$UBU" \
        "scp -q -o StrictHostKeyChecking=no -o ConnectTimeout=60 \"$mp4\" chenruisi@192.168.2.241:\"$TMP\"" \
        2>/dev/null || { echo "SCP_FAIL"; continue; }

    # ── Clean any stale job/done files BEFORE this job ──
    ssh -i "$WKEY" -o ConnectTimeout=5 "$WIN" \
        "del /Q ${JOB} 2>nul & del /Q ${JOB}.done 2>nul" 2>/dev/null

    # ── Submit job ──
    rel_txt="${rel%.mp4}.txt"
    OUT="E:/stt/transcripts/${rel_txt}"
    OUT_DIR="E:/stt/transcripts/${rel_txt%/*}"
    ssh -i "$WKEY" "$WIN" "mkdir \"$OUT_DIR\" 2>nul || echo ok" 2>/dev/null
    python3 -c "import json; print(json.dumps({'video':'$TMP','output':'$OUT','rel':'$rel'}))" \
        > /tmp/_stt_job.json
    scp -q -o StrictHostKeyChecking=no -o ConnectTimeout=10 -i "$WKEY" \
        /tmp/_stt_job.json "${WIN}:${JOB}" 2>/dev/null

    # ── Wait (max 15min per file) ──
    JOB_BS='E:\stt\_job.json'
    OK=0
    for w in $(seq 1 60); do
        sleep 15
        D=$(ssh -i "$WKEY" -o ConnectTimeout=5 "$WIN" \
            "if exist ${JOB_BS}.done (type ${JOB_BS}.done) else (echo NOTDONE)" 2>/dev/null)
        echo "$D" | grep -q NOTDONE && continue
        echo "$D" | grep -q '"ok": true' && { OK=1; break; }
        echo "$D" | grep -q '"ok": false' && { echo "WORKER_ERR"; break; }
    done

    if [ "$OK" = "1" ]; then
        echo "OK  $NAME"
        echo "$rel" >> completed.txt
    else
        echo "FAIL $NAME"
        echo "$rel" >> failed.txt
    fi

    # ── Cleanup ──
    ssh -i "$WKEY" "$WIN" \
        "del /Q $JOB 2>nul & del /Q ${JOB}.done 2>nul & del /Q $TMP 2>nul" 2>/dev/null || true

done < pending.txt

echo ""
echo "=== DONE: $COUNT/$TOTAL files $(date +%T) ==="
