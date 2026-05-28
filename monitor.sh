#!/bin/bash
# STT Monitor — watch mode, refreshes every 5s.
# Reads done.txt / failed.txt / file_list.txt sizes from Windows; pulls GPU
# state and python process status via SSH.  Read-only.
set -u
export LC_ALL=C       # awk byte-mode; Windows banners may be GBK

WIN="chenruisi@192.168.2.241"
WKEY="$HOME/.ssh/id_rsa_windows"
INTERVAL="${1:-5}"

remote() {
    ssh -i "$WKEY" -o ConnectTimeout=5 -o ServerAliveInterval=10 "$WIN" "$1" 2>/dev/null
}

# Pull everything in one SSH round-trip via a PowerShell snapshot script
# deployed to E:\stt\status_snapshot.ps1 (sent below if missing).
SNAPSHOT_CMD='powershell -NoLogo -NoProfile -ExecutionPolicy Bypass -File E:\stt\status_snapshot.ps1'

prev_done=-1
prev_t=0
init_done=-1
init_t=0

while true; do
    clear
    NOW=$(date '+%F %T')
    SNAP=$(remote "$SNAPSHOT_CMD")

    TOTAL=$(echo "$SNAP" | awk -F= '/^TOTAL=/{print $2; exit}' | tr -d ' \r')
    DONE=$( echo "$SNAP" | awk -F= '/^DONE=/{ print $2; exit}' | tr -d ' \r')
    FAIL=$( echo "$SNAP" | awk -F= '/^FAIL=/{ print $2; exit}' | tr -d ' \r')
    GPU=$(  echo "$SNAP" | awk '/^--GPU--/{f=1;next} /^--/{f=0} f{print; exit}')
    PROC=$( echo "$SNAP" | awk '/^--PROC--/{f=1;next} /^--/{f=0} f{print}' | grep -i python || true)
    TAIL=$( echo "$SNAP" | awk '/^--TAIL--/{f=1;next} f{print}')

    : "${TOTAL:=0}"; : "${DONE:=0}"; : "${FAIL:=0}"

    if [ "$TOTAL" = "0" ]; then
        echo "==========================================="
        echo "  STT Monitor   $NOW"
        echo "==========================================="
        echo ""
        echo "  No file_list.txt on Windows yet."
        echo "  Run:  bash $(dirname "$0")/scan_nas.sh"
        sleep "$INTERVAL"; continue
    fi

    LEFT=$((TOTAL - DONE - FAIL))
    PCT=$(awk -v d="$DONE" -v t="$TOTAL" 'BEGIN{printf "%.2f", d*100/t}')

    BAR_LEN=40
    FILLED=$(awk -v p="$PCT" -v n="$BAR_LEN" 'BEGIN{printf "%d", p*n/100}')
    BAR=$(printf "%${FILLED}s" | tr ' ' '#')
    BAR=$(printf "%-${BAR_LEN}s" "$BAR" | tr ' ' '-')

    NOW_T=$(date +%s)
    if [ "$init_done" -lt 0 ]; then
        init_done="$DONE"; init_t="$NOW_T"
    fi
    DT=$((NOW_T - init_t))
    DD=$((DONE - init_done))
    if [ "$DD" -gt 0 ] && [ "$DT" -gt 0 ]; then
        RATE=$(awk -v d="$DD" -v t="$DT" 'BEGIN{printf "%.2f", d/t*60}')
        ETA_SEC=$(awk -v l="$LEFT" -v d="$DD" -v t="$DT" 'BEGIN{printf "%d", l*t/d}')
        ETA_H=$((ETA_SEC / 3600)); ETA_M=$(( (ETA_SEC % 3600) / 60 ))
        ETA_TXT="${ETA_H}h${ETA_M}m"
    else
        RATE="?"; ETA_TXT="?"
    fi

    if [ -n "${PROC:-}" ]; then
        WSTAT="\033[32mRUNNING\033[0m"
    else
        WSTAT="\033[31mSTOPPED\033[0m"
    fi

    printf "===========================================\n"
    printf "  STT Monitor   %s   (refresh %ss)\n" "$NOW" "$INTERVAL"
    printf "===========================================\n\n"
    printf "  Progress  [%s] %s%%\n" "$BAR" "$PCT"
    printf "  Files     done:%s  failed:%s  left:%s  /  total:%s\n" \
           "$DONE" "$FAIL" "$LEFT" "$TOTAL"
    printf "  Rate      %s files/min   ETA %s\n" "$RATE" "$ETA_TXT"
    printf "  Worker    "; printf "$WSTAT\n"
    if [ -n "${GPU:-}" ]; then
        GPU=$(echo "$GPU" | tr -d '\r')
        T=$(echo "$GPU" | awk -F, '{gsub(/ /,"",$1); print $1}')
        U=$(echo "$GPU" | awk -F, '{gsub(/ /,"",$2); print $2}')
        M=$(echo "$GPU" | awk -F, '{gsub(/ /,"",$3); print $3}')
        printf "  GPU       %s°C  util %s%%  vram %sMiB\n" "$T" "$U" "$M"
    fi
    printf "\n  Last 5 done:\n"
    if [ -n "${TAIL:-}" ]; then
        echo "$TAIL" | sed 's/^/    /' | tr -d '\r'
    else
        printf "    (none yet)\n"
    fi
    printf "\n  Ctrl+C to exit  |  stop worker:  bash $(dirname "$0")/stop.sh\n"

    sleep "$INTERVAL"
done
