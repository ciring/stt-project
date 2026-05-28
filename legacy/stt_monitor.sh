#!/bin/bash
# STT Monitor — read-only, shows batch progress
WIN="chenruisi@192.168.2.241"; UBU="crs@192.168.2.117"
WKEY="$HOME/.ssh/id_rsa_windows"; ST="$HOME/stt_state"

echo "========================================="
echo "  STT Monitor  $(date '+%F %T')"
echo "========================================="

# Get state from Mac
COMPLETED=$(wc -l < "$ST/done.txt" 2>/dev/null | tr -d ' ' || echo 0)
TOTAL=$(wc -l < "$ST/files.txt" 2>/dev/null | tr -d ' ' || echo 0)
[ "$TOTAL" = "0" ] && TOTAL=$(wc -l < "$ST/all_files.txt" 2>/dev/null | tr -d ' ' || echo "?")
FAILED=${3:-0}
if [ "$TOTAL" = "?" ] || [ "$TOTAL" = "0" ]; then
    echo "  No files.txt — batch hasn't started yet."
    echo "  Run: bash ~/Downloads/stt-project/stt_run.sh"
    exit 0
fi

PCT=$(python3 -c "print(f'{$COMPLETED * 100 / $TOTAL:.1f}')" 2>/dev/null || echo "0")

# Progress bar
BAR_LEN=30; FILLED=$(python3 -c "print(int($PCT * $BAR_LEN / 100))" 2>/dev/null || echo 0)
BAR=""; for i in $(seq 1 $BAR_LEN); do
    [ "$i" -le "${FILLED:-0}" ] 2>/dev/null && BAR="${BAR}#" || BAR="${BAR}-"
done

echo ""
echo "  Progress: [${BAR}] ${PCT}%"
echo "  Files:    ${COMPLETED} / ${TOTAL} done  |  ${FAILED} failed"
echo ""

# Temps
GT=$(ssh -i "$WKEY" -o ConnectTimeout=5 "$WIN" \
    'nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader' 2>/dev/null | tr -d ' \r')
CT=$(ssh -o ConnectTimeout=5 "$UBU" \
    "sensors 2>/dev/null | awk '/Package id 0:/{print \$4}' | tr -d '+°C'" 2>/dev/null || echo "?")
echo "  GPU temp: ${GT:-?}C   CPU temp: ${CT:-?}C"

# Worker state
WS=$(ssh -i "$WKEY" -o ConnectTimeout=5 "$WIN" \
    "type E:/stt/_worker_state.json 2>nul || echo ''" 2>/dev/null)
STS=$(echo "$WS" | python3 -c "import json,sys;print(json.load(sys.stdin).get('status','?'))" 2>/dev/null || echo "?")
LF=$(echo "$WS" | python3 -c "import json,sys;d=json.load(sys.stdin);print(d.get('last','')[:60])" 2>/dev/null || echo "")
echo "  Worker:  ${STS}"
[ -n "$LF" ] && echo "  Last:    ${LF}"

# Batch process status
echo ""
PID_FILE="$ST/stt_batch.pid"
if [ -f "$PID_FILE" ]; then
    PID=$(cat "$PID_FILE")
    if kill -0 "$PID" 2>/dev/null; then
        echo "  Batch:   RUNNING (PID $PID)"
    else
        echo "  Batch:   STOPPED (stale PID file: $PID)"
    fi
else
    echo "  Batch:   NOT RUNNING"
fi

# ETA from last completed timestamp
echo ""
echo "  Commands:"
echo "    Start batch:  bash ~/Downloads/stt-project/stt_batch.sh"
echo "    Stop batch:   bash ~/Downloads/stt-project/stt_stop.sh"
echo "    Monitor:      bash ~/Downloads/stt-project/stt_monitor.sh"
echo "    View log:     tail -f ~/stt_state/stt_batch.log"
echo "========================================="
