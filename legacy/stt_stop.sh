#!/bin/bash
# ============================================================
# STT Batch Stop Script
# Cleanly stops the batch process and reports status
# ============================================================
ST="$HOME/stt_state"
PID_FILE="$ST/stt_batch.pid"
WIN="chenruisi@192.168.2.241"
WKEY="$HOME/.ssh/id_rsa_windows"

echo "=== STT Stop ==="

# 1. Stop batch script
if [ -f "$PID_FILE" ]; then
    PID=$(cat "$PID_FILE")
    if kill -0 "$PID" 2>/dev/null; then
        echo "Killing batch PID $PID..."
        kill "$PID" 2>/dev/null
        sleep 2
        if kill -0 "$PID" 2>/dev/null; then
            echo "  Process didn't exit, force kill..."
            kill -9 "$PID" 2>/dev/null
        fi

        # Also kill any child SSH/SCP from this session
        pkill -P "$PID" 2>/dev/null || true
        echo "  Stopped"
    else
        echo "  PID $PID not running (stale)"
    fi
    rm -f "$PID_FILE"
else
    echo "No batch running (no PID file)"
fi

# 2. Kill any orphan ssh/scp from stt_batch
for p in $(ps aux | grep -E "stt_batch|stt_t.mp4|_stt_relay|_stt_job" | grep -v grep | awk '{print $2}'); do
    kill "$p" 2>/dev/null && echo "  Killed orphan PID $p" || true
done

# 3. Show final state
echo ""
echo "=== Status ==="
DONE=$(wc -l < "$ST/completed.txt" 2>/dev/null | tr -d ' ' || echo 0)
FAIL=$(wc -l < "$ST/failed.txt" 2>/dev/null | tr -d ' ' || echo 0)
TOTAL=$(wc -l < "$ST/all_files.txt" 2>/dev/null | tr -d ' ' || echo "?")
echo "  Completed: $DONE"
echo "  Failed:    $FAIL"
echo "  Total:     $TOTAL"

# 4. Optionally stop Windows worker (only if user asks)
if [ "${1:-}" = "--all" ]; then
    echo ""
    echo "Stopping Windows worker..."
    ssh -i "$WKEY" -o ConnectTimeout=5 "$WIN" \
        'taskkill /F /IM python.exe 2>nul; del /Q E:\stt\_job.json 2>nul; del /Q E:\stt\_job.json.done 2>nul; del /Q E:\stt\_t.mp4 2>nul' 2>/dev/null
    echo "  Worker stopped, temp files cleaned"
fi

echo ""
echo "Resume: bash ~/Downloads/stt-project/stt_batch.sh"
echo "Stop everything (incl. Windows worker): bash ~/Downloads/stt-project/stt_stop.sh --all"
