@echo off
chcp 65001 >nul
title LabBoost v5.0.0 - 幽灵模式
call "%~dp0..\启动-LabBoost.bat" --self-destruct %*
exit /b %errorlevel%
