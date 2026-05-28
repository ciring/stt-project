# Emits a single-shot status snapshot used by Mac monitor.sh.
# Sections separated by --GPU--, --PROC--, --TAIL-- markers.

$ErrorActionPreference = 'SilentlyContinue'
$base = 'E:\stt'

function LineCount($p) {
    if (Test-Path $p) {
        $c = (Get-Content $p | Measure-Object -Line).Lines
        if ($null -eq $c) { 0 } else { $c }
    } else { 0 }
}

"TOTAL=$(LineCount "$base\file_list.txt")"
"DONE=$(LineCount  "$base\done.txt")"
"FAIL=$(LineCount  "$base\failed.txt")"

"--GPU--"
nvidia-smi --query-gpu=temperature.gpu,utilization.gpu,memory.used --format=csv,noheader,nounits

"--PROC--"
$procs = Get-Process python -ErrorAction SilentlyContinue
if ($procs) {
    foreach ($p in $procs) { "python.exe PID=$($p.Id)" }
}

"--TAIL--"
if (Test-Path "$base\done.txt") {
    Get-Content "$base\done.txt" -Tail 5
}
