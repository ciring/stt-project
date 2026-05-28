#!/bin/bash
# Deploy stt_worker.py and start.bat to Windows E:\stt\.
# Run on Mac.  Re-run after editing the worker.
set -euo pipefail

WIN="chenruisi@192.168.2.241"
WKEY="$HOME/.ssh/id_rsa_windows"
SRC="$(cd "$(dirname "$0")" && pwd)"

echo "[1/3] Ensure E:\\stt exists ..."
ssh -i "$WKEY" -o ConnectTimeout=10 "$WIN" \
    "if not exist E:\\stt mkdir E:\\stt" || true

echo "[2/3] SCP files to Windows home ..."
scp -q -o StrictHostKeyChecking=no -o ConnectTimeout=15 -i "$WKEY" \
    "$SRC/stt_worker.py" "$SRC/start.bat" "$SRC/status_snapshot.ps1" "${WIN}:"

echo "[3/3] Move to E:\\stt\\ ..."
ssh -i "$WKEY" -o ConnectTimeout=10 "$WIN" \
    "move /Y stt_worker.py        E:\\stt\\stt_worker.py        >nul && \
     move /Y start.bat            E:\\stt\\start.bat            >nul && \
     move /Y status_snapshot.ps1  E:\\stt\\status_snapshot.ps1  >nul && \
     dir E:\\stt\\stt_worker.py E:\\stt\\start.bat E:\\stt\\status_snapshot.ps1 | findstr /R \"stt_worker start status_snapshot\""

echo ""
echo "DONE — double-click E:\\stt\\start.bat on Windows to run"
