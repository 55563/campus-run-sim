@echo off
chcp 65001 >nul
cd /d "%~dp0"
where pythonw >nul 2>nul || (
    echo [错误] 没找到 pythonw，请先安装 Python 3.10+ 并勾选 Add to PATH
    pause & exit /b 1
)
start "" pythonw "app.py"
