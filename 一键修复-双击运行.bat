@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
title Chrome 本地文件访问 一键修复

if not exist "%~dp0ChromeFileAccess.ps1" (
    echo.
    echo [错误] 找不到 ChromeFileAccess.ps1
    echo        请把本 .bat 和 ChromeFileAccess.ps1 放在同一个文件夹里。
    echo.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0ChromeFileAccess.ps1" %*
set "RC=%ERRORLEVEL%"

if not "%RC%"=="0" (
    echo.
    echo [提示] 退出码 = %RC%
    echo        改动注册表全局项需要管理员：右键本文件 -^> 以管理员身份运行
)
echo.
pause
exit /b %RC%
