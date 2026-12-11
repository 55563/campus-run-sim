@echo off
chcp 65001 >nul
cd /d "%~dp0"
echo [1/3] 配对本电脑...
python -m pymobiledevice3 lockdown pair
echo.
echo [2/3] 开启 Wi-Fi 连接...
python -m pymobiledevice3 lockdown set True com.apple.mobile.wireless_lockdown EnableWifiConnections
echo.
echo [3/3] 开启无线调试...
python -m pymobiledevice3 lockdown set True com.apple.mobile.wireless_lockdown EnableWifiDebugging
echo.
echo 拔线后手机和电脑连同一 Wi-Fi，等 10 秒再检测设备。
pause
