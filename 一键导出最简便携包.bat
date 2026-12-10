@echo off
chcp 65001 >nul
title LabBoost v4.4.0 - 导出最简便携包
call "%~dp0一键启动-机房武装神器.bat" --export-lite %*
set "RC=%errorlevel%"
echo.
pause
exit /b %RC%
