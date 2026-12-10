@echo off
chcp 65001 >nul
title LabBoost v5.1.0 - 导出最简便携包
call "%~dp0..\启动-LabBoost.bat" --export-lite %*
set "RC=%errorlevel%"
echo.
pause
exit /b %RC%
