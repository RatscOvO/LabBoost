@echo off
chcp 65001 >nul
title LabBoost - 幽灵模式
cd /d "%TEMP%"
call "%~dp0一键启动-机房武装神器.bat" --self-destruct %*
exit /b %errorlevel%
