#!/bin/bash
# One-shot: scan Ubuntu NAS for *.mp4, write file_list.txt to Windows E:\stt\.
# Run on Mac.  Re-run only if NAS source files change.
set -euo pipefail

UBU="crs@192.168.2.117"
WIN="chenruisi@192.168.2.241"
WKEY="$HOME/.ssh/id_rsa_windows"
NAS="/home/crs/nas-disk"
TMP="/tmp/stt_file_list.txt"

echo "[1/3] Scan Ubuntu NAS ..."
ssh -o ConnectTimeout=10 "$UBU" \
    "LC_ALL=C find $NAS -name '*.mp4' -type f 2>/dev/null | LC_ALL=C sort | sed 's|^$NAS/||'" \
    > "$TMP"

N=$(wc -l < "$TMP" | tr -d ' ')
echo "      found $N mp4 files"
if [ "$N" -lt 100 ]; then
    echo "ERROR: only $N files — refusing to continue"
    rm -f "$TMP"
    exit 1
fi

echo "[2/3] SCP to Windows home ..."
scp -q -o StrictHostKeyChecking=no -o ConnectTimeout=15 -i "$WKEY" \
    "$TMP" "${WIN}:file_list.txt"

echo "[3/3] Move to E:\\stt\\file_list.txt ..."
ssh -i "$WKEY" -o ConnectTimeout=10 "$WIN" \
    "move /Y file_list.txt E:\\stt\\file_list.txt" > /dev/null

echo "      verifying ..."
ssh -i "$WKEY" -o ConnectTimeout=10 "$WIN" \
    'dir E:\stt\file_list.txt' | grep -E 'file_list|<DIR>' || true

rm -f "$TMP"
echo ""
echo "DONE — $N files in E:\\stt\\file_list.txt"
