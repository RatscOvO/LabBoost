@echo off
setlocal
cd /d "%~dp0LabBoost\studio"
if errorlevel 1 goto missing
if not exist "runtime\node.exe" goto missing
if not exist "server.js" goto missing
set NODE_OPTIONS=
set NODE_PATH=
powershell.exe -NoProfile -Command "if ((Get-FileHash -LiteralPath 'runtime\node.exe' -Algorithm SHA256).Hash -ne '63c259c81e5d472b5f11c8d506070130cb04a1ecf84b80377a34ed6ec9048088') {exit 1}"
if errorlevel 1 goto missing
runtime\node.exe server.js
if errorlevel 1 pause
exit /b
:missing
echo Please extract the full Nene OS zip to a new folder.
pause
