@echo off
chcp 65001 >nul
title LabBoost v5.1.0 - 安全全自动
call "%~dp0..\启动-LabBoost.bat" --auto %*
set "RC=%errorlevel%"
echo.
pause
exit /b %RC%
