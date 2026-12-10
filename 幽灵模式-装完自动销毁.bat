@echo off
chcp 65001 >nul
title LabBoost v4.4.0 - 幽灵模式
call "%~dp0一键启动-机房武装神器.bat" --self-destruct %*
exit /b %errorlevel%
