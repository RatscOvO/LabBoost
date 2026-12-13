@echo off
setlocal
cd /d "%~dp0studio" || goto fail
where node.exe >nul 2>nul || goto neednode
where npm.cmd >nul 2>nul || goto neednode
if not exist node_modules\ssh2\package.json (
  call npm.cmd ci --omit=optional --ignore-scripts --no-audit --no-fund
  if errorlevel 1 goto fail
)
node.exe server.js
if errorlevel 1 goto fail
exit /b 0
:neednode
echo Install Node.js 24 with npm and retry.
:fail
echo Cannot start Nene OS. See README.md.
pause
exit /b 1
