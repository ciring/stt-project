@echo off
chcp 65001 >nul
title STT Worker
cd /d E:\stt
echo ================================================
echo  STT Worker  (Ctrl+C to stop, re-run to resume)
echo ================================================
echo.
D:\download\stt-20250805\stt-main\stt-main\venv\Scripts\python.exe -u E:\stt\stt_worker.py
echo.
echo ================================================
echo  Worker exited.  Press any key to close.
echo ================================================
pause >nul
