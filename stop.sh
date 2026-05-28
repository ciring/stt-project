#!/bin/bash
# Stop the Windows STT worker.  Worker is the only python.exe we run on
# that box for this project, so killing python.exe is safe in this context.
set -u

WIN="chenruisi@192.168.2.241"
WKEY="$HOME/.ssh/id_rsa_windows"

remote() {
    ssh -i "$WKEY" -o ConnectTimeout=8 "$WIN" "$1" 2>/dev/null
}

echo "=== STT Stop ==="

PROCS=$(remote 'tasklist /FI "IMAGENAME eq python.exe" /NH' | grep -i python || true)
if [ -z "$PROCS" ]; then
    echo "No python.exe running on Windows."
else
    echo "Python processes on Windows:"
    echo "$PROCS" | sed 's/^/  /'
    echo ""
    echo "Killing ..."
    remote 'taskkill /F /IM python.exe' || true
fi

echo ""
echo "=== Status ==="
SNAP=$(remote '@echo off & \
for /f %%A in (''find /c /v "" ^< E:\stt\file_list.txt 2^>nul'') do echo TOTAL=%%A & \
for /f %%A in (''find /c /v "" ^< E:\stt\done.txt 2^>nul'')      do echo DONE=%%A & \
for /f %%A in (''find /c /v "" ^< E:\stt\failed.txt 2^>nul'')    do echo FAIL=%%A')

TOTAL=$(echo "$SNAP" | awk -F= '/^TOTAL=/{print $2}' | tr -d ' \r')
DONE=$( echo "$SNAP" | awk -F= '/^DONE=/{ print $2}' | tr -d ' \r')
FAIL=$( echo "$SNAP" | awk -F= '/^FAIL=/{ print $2}' | tr -d ' \r')

printf "  done:   %s\n" "${DONE:-?}"
printf "  failed: %s\n" "${FAIL:-?}"
printf "  total:  %s\n" "${TOTAL:-?}"

echo ""
echo "Resume: double-click E:\\stt\\start.bat on Windows."
