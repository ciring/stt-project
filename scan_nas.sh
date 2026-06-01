#!/bin/bash
# Scan Ubuntu NAS for *.mp4 and sync the work list to Windows E:\stt\file_list.txt.
#
# Default (incremental): scan NAS, diff against the file_list.txt already on
#   Windows, and APPEND only the new paths.  The worker skips finished files via
#   done.txt, so it picks up exactly the newly-appended ones.  Safe to re-run
#   after new recordings land on the NAS.
# --full: rebuild file_list.txt from scratch (full overwrite).  Use for first
#   deploy or when you deliberately want to reset the list ordering.
#
# Run on Mac.
set -euo pipefail

MODE="incremental"
if [ "${1:-}" = "--full" ]; then MODE="full"; fi

UBU="crs@192.168.2.117"
WIN="chenruisi@192.168.2.241"
WKEY="$HOME/.ssh/id_rsa_windows"
NAS="/home/crs/nas-disk"

NAS_NOW="$(mktemp)"
CUR_LIST="$(mktemp)"
NEW_ONLY="$(mktemp)"
trap 'rm -f "$NAS_NOW" "$CUR_LIST" "$NEW_ONLY"' EXIT

echo "[1/4] Scan Ubuntu NAS ..."
ssh -o ConnectTimeout=10 "$UBU" \
    "LC_ALL=C find $NAS -name '*.mp4' -type f 2>/dev/null | LC_ALL=C sort | sed 's|^$NAS/||'" \
    > "$NAS_NOW"
N=$(wc -l < "$NAS_NOW" | tr -d ' ')
echo "      NAS has $N mp4 files"
if [ "$N" -lt 100 ]; then
    echo "ERROR: only $N files — refusing to continue (NAS not mounted?)"
    exit 1
fi

push_full() {
    # Overwrite Windows file_list.txt with the full NAS listing.
    echo "[2/4] (full) SCP full list to Windows ..."
    scp -q -o StrictHostKeyChecking=no -o ConnectTimeout=15 -i "$WKEY" \
        "$NAS_NOW" "${WIN}:file_list.txt"
    echo "[3/4] Move to E:\\stt\\file_list.txt ..."
    ssh -i "$WKEY" -o ConnectTimeout=10 "$WIN" \
        "move /Y file_list.txt E:\\stt\\file_list.txt" > /dev/null
}

if [ "$MODE" = "full" ]; then
    push_full
    echo "[4/4] verifying ..."
    ssh -i "$WKEY" -o ConnectTimeout=10 "$WIN" 'dir E:\stt\file_list.txt' \
        | grep -E 'file_list|<DIR>' || true
    echo ""
    echo "DONE (full) — $N files in E:\\stt\\file_list.txt"
    exit 0
fi

# ---- incremental ----
echo "[2/4] Fetch current file_list.txt from Windows ..."
if ! ssh -i "$WKEY" -o ConnectTimeout=10 "$WIN" 'type E:\stt\file_list.txt' \
        > "$CUR_LIST" 2>/dev/null || [ ! -s "$CUR_LIST" ]; then
    echo "      no usable file_list.txt on Windows — falling back to full push"
    push_full
    echo ""
    echo "DONE (full fallback) — $N files in E:\\stt\\file_list.txt"
    exit 0
fi
# Strip CR from the Windows file so comm/sort compare cleanly.
sed -i '' 's/\r$//' "$CUR_LIST" 2>/dev/null || sed -i 's/\r$//' "$CUR_LIST"
CUR_N=$(wc -l < "$CUR_LIST" | tr -d ' ')
echo "      Windows list has $CUR_N files"

# New = in NAS now, not in current Windows list.
LC_ALL=C sort -u "$CUR_LIST" -o "$CUR_LIST"
LC_ALL=C comm -23 "$NAS_NOW" "$CUR_LIST" > "$NEW_ONLY"
NEW_N=$(wc -l < "$NEW_ONLY" | tr -d ' ')

# Gone = in current Windows list, not in NAS now (renamed/deleted — informational).
GONE_N=$(LC_ALL=C comm -13 "$NAS_NOW" "$CUR_LIST" | wc -l | tr -d ' ')
echo "      incremental: +$NEW_N new, $GONE_N missing-from-NAS (kept in list)"

if [ "$NEW_N" -eq 0 ]; then
    echo "[3/4] nothing new — Windows file_list.txt unchanged"
    echo "[4/4] (skipped)"
    echo ""
    echo "DONE (incremental) — no new files, $CUR_N already listed"
    exit 0
fi

echo "      sample of new files:"
head -5 "$NEW_ONLY" | sed 's/^/        /'

echo "[3/4] Append $NEW_N new paths to E:\\stt\\file_list.txt ..."
# Append on Windows: scp the new-only chunk, then 'type chunk >> file_list'.
scp -q -o StrictHostKeyChecking=no -o ConnectTimeout=15 -i "$WKEY" \
    "$NEW_ONLY" "${WIN}:file_list_new.txt"
ssh -i "$WKEY" -o ConnectTimeout=10 "$WIN" \
    "type file_list_new.txt >> E:\\stt\\file_list.txt && del file_list_new.txt" > /dev/null

echo "[4/4] verifying new total ..."
FINAL_N=$(ssh -i "$WKEY" -o ConnectTimeout=10 "$WIN" \
    'powershell -NoProfile -Command "(Get-Content E:\stt\file_list.txt | Measure-Object -Line).Lines"' \
    2>/dev/null | tr -d ' \r')
echo "      E:\\stt\\file_list.txt now has $FINAL_N lines (was $CUR_N, +$NEW_N)"
echo ""
echo "DONE (incremental) — appended $NEW_N new files."
echo "Next: re-run the worker on Windows (double-click start.bat); it resumes via done.txt and processes only the new files."
