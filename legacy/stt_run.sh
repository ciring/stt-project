#!/bin/bash
# Minimal STT controller — just the core loop
WIN="chenruisi@192.168.2.241"
UBU="crs@192.168.2.117"
WKEY="$HOME/.ssh/id_rsa_windows"
NAS="/home/crs/nas-disk"
ST="$HOME/stt_state"

mkdir -p "$ST"
cd "$ST"

# Scan once (re-scan with --rescan)
[ ! -f files.txt ] && ssh "$UBU" "find $NAS -name '*.mp4' -type f 2>/dev/null | sort | sed 's|^$NAS/||'" > files.txt
touch done.txt

TOTAL=$(wc -l < files.txt | tr -d ' ')
DONE=$(wc -l < done.txt | tr -d ' ')

echo "=== STT Batch ==="
echo "Total:$TOTAL | Done:$DONE | Left:$((TOTAL-DONE))"
echo ""

while IFS= read -r rel; do
    [ -z "$rel" ] && continue
    # Skip if already done
    grep -qFx "$rel" done.txt 2>/dev/null && continue

    PCT=$(((DONE+1) * 100 / TOTAL))
    echo -n "[$((DONE+1))/$TOTAL ${PCT}%] ${rel##*/}  "

    # Clean any stale job files FIRST
    ssh -i "$WKEY" -o ConnectTimeout=5 "$WIN" "del /Q E:\stt\_job.json 2>nul & del /Q E:\stt\_job.json.done 2>nul & del /Q E:\stt\_t.mp4 2>nul" 2>/dev/null

    # CORE: transfer from Ubuntu→Windows via scp to home dir, then move to E:
    # Windows OpenSSH scp can only write to C:\Users\chenruisi\, NOT E:\
    FULL="$NAS/$rel"
    if ! ssh "$UBU" "scp -q -o StrictHostKeyChecking=no -o ConnectTimeout=60 '$FULL' chenruisi@192.168.2.241:_t.mp4" 2>/dev/null; then echo "SCP_FAIL"; continue; fi
    if ! ssh -i "$WKEY" -o ConnectTimeout=10 "$WIN" "move /Y _t.mp4 E:\stt\_t.mp4 2>nul" 2>/dev/null; then echo "MOVE_FAIL"; continue; fi
    echo -n "tx "

    # Submit job (same approach: scp to C:\, move to E:\)
    rel_txt="${rel%.mp4}.txt"
    python3 -c "import json; json.dump({'video':'E:/stt/_t.mp4','output':'E:/stt/transcripts/${rel_txt}','rel':'$rel'}, open('/tmp/_j.json','w'))"
    scp -q -o StrictHostKeyChecking=no -o ConnectTimeout=10 -i "$WKEY" /tmp/_j.json "${WIN}:_j.json" 2>/dev/null
    if ! ssh -i "$WKEY" -o ConnectTimeout=10 "$WIN" "move /Y _j.json E:\stt\_job.json 2>nul" 2>/dev/null; then echo "JOB_FAIL"; continue; fi
    rm -f /tmp/_j.json

    # Wait for worker (check fast first 2min, then slow)
    OK=0
    for w in $(seq 1 60); do
        [ $w -le 24 ] && sleep 5 || sleep 15   # 5s x 24 = 2min, then 15s
        RESULT=$(ssh -i "$WKEY" -o ConnectTimeout=5 "$WIN" \
            'if exist E:\stt\_job.json.done (type E:\stt\_job.json.done) else (echo NF)' 2>/dev/null)
        [ -z "$RESULT" ] && continue
        echo "$RESULT" | grep -q NF && continue
        echo "$RESULT" | grep -q '"ok": true' && { OK=1; break; }
        echo "$RESULT" | grep -q '"ok": false' && { echo -n "ERR:$(echo $RESULT | python3 -c 'import json,sys;print(json.load(sys.stdin).get("error","?"))' 2>/dev/null) "; break; }
        if [ $w -eq 1 ]; then echo -n "..."; fi
    done
    [ "$OK" = "0" ] && { echo "FAIL"; continue; }

    echo "OK"
    echo "$rel" >> done.txt
    DONE=$((DONE + 1))

done < files.txt

echo "=== DONE ==="
