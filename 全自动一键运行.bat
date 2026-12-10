@echo off
chcp 65001 >nul
title LabBoost v4.3.1 - 安全全自动
call "%~dp0一键启动-机房武装神器.bat" --auto %*
set "RC=%errorlevel%"
echo.
pause
exit /b %RC%
