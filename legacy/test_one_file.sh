#!/bin/bash
# Test: transfer ONE mp4 from NAS to Windows, transcribe it
# Usage: bash test_one_file.sh
WIN="chenruisi@192.168.2.241"
UBU="crs@192.168.2.117"
WKEY="$HOME/.ssh/id_rsa_windows"

# Pick file
F=$(ssh "$UBU" "find /home/crs/nas-disk/zhibo2026-5-17 -name '*.mp4' -size +800M -size -1200M 2>/dev/null | head -1")
REL="${F#/home/crs/nas-disk/}"
NAME="${REL##*/}"
SIZE=$(ssh "$UBU" "stat -c%s '$F'")
echo "File: $NAME ($((SIZE/1048576))MB)"
echo ""

# 1. SCP: Ubuntu → Mac
echo -n "1. Ubuntu→Mac... "
scp -q -o StrictHostKeyChecking=no -o ConnectTimeout=60 "$UBU:$F" /tmp/_test.mp4 2>/dev/null || { echo "FAIL"; exit 1; }
echo "OK"

# 2. SCP: Mac → Windows (relative path → C:\Users\chenruisi\_test.mp4)
echo -n "2. Mac→Windows... "
scp -q -o StrictHostKeyChecking=no -o ConnectTimeout=60 -i "$WKEY" /tmp/_test.mp4 "${WIN}:_test.mp4" 2>/dev/null || { echo "FAIL"; exit 1; }

# 3. Move from C: to E: on Windows
echo -n "3. Move C: → E:... "
ssh -i "$WKEY" -o ConnectTimeout=10 "$WIN" "move /Y _test.mp4 E:\stt\_t.mp4 2>nul" 2>/dev/null || { echo "FAIL"; exit 1; }
rm -f /tmp/_test.mp4
echo "OK"

# 4. Submit job
echo -n "4. Submit job... "
rel_txt="${REL%.mp4}.txt"
python3 -c "import json; json.dump({'video':'E:/stt/_t.mp4','output':'E:/stt/transcripts/${rel_txt}','rel':'$REL'}, open('/tmp/_j.json','w'))"
scp -q -o StrictHostKeyChecking=no -o ConnectTimeout=10 -i "$WKEY" /tmp/_j.json "${WIN}:_j.json" 2>/dev/null
ssh -i "$WKEY" -o ConnectTimeout=10 "$WIN" "move /Y _j.json E:\stt\_job.json 2>nul" 2>/dev/null || { echo "FAIL"; exit 1; }
echo "OK"

# 5. Wait for worker
echo -n "5. Transcribing... "
for w in $(seq 1 80); do
    sleep 10
    R=$(ssh -i "$WKEY" -o ConnectTimeout=5 "$WIN" 'if exist E:\stt\_job.json.done (type E:\stt\_job.json.done) else (echo NF)' 2>/dev/null)
    echo "$R" | grep -q '"ok": true' && { echo "OK"; break; }
    echo "$R" | grep -q '"ok": false' && { echo "WORKER_ERR"; break; }
    [ $w -eq 1 ] && echo -n "."
done

echo ""
echo "=== Done ==="
ssh -i "$WKEY" -o ConnectTimeout=5 "$WIN" 'type E:\stt\_worker_state.json 2>nul' 2>/dev/null
