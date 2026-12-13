@echo off
cd /d "%~dp0"
where py >nul 2>nul
if errorlevel 1 (
    python "account_server.py"
) else (
    py -3 "account_server.py"
)
if errorlevel 1 pause
