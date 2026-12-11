# 模拟定位到：示例地点 9 号教学楼
# 用法：双击桌面快捷方式“定位到教学楼9号楼”。窗口必须保持开着，关掉窗口即恢复真实定位。
# 前提：iPhone 数据线连着这台电脑、已解锁并“信任此电脑”、开发者模式已开启。

$ErrorActionPreference = 'Stop'
$Host.UI.RawUI.WindowTitle = '模拟定位 - 示例地点（保持窗口开启）'

# 自动定位一个装了 pymobiledevice3 的 Python：
# 1) 环境变量 PMD3_PYTHON  2) PATH 里的 python  3) 常见安装位置
$python = $env:PMD3_PYTHON
if (-not $python -or -not (Test-Path $python)) {
    $cmd = Get-Command python.exe -ErrorAction SilentlyContinue
    if ($cmd) { $python = $cmd.Source }
}
if (-not $python -or -not (Test-Path $python)) {
    foreach ($cand in @("$env:LOCALAPPDATA\Programs\Python\Python312\python.exe",
                        "$env:LOCALAPPDATA\Programs\Python\Python311\python.exe",
                        "$env:ProgramFiles\Python312\python.exe")) {
        if (Test-Path $cand) { $python = $cand; break }
    }
}
if (-not $python -or -not (Test-Path $python)) {
    Write-Host "未找到 python.exe，请先安装 Python 并执行 pip install pymobiledevice3" -ForegroundColor Red
    Read-Host "按回车退出"
    exit 1
}
$lat = 31.901337   # WGS-84 纬度
$lon = 121.850968  # WGS-84 经度

Write-Host ''
Write-Host "  目标：示例地点" -ForegroundColor Cyan
Write-Host "  坐标：$lat, $lon  (WGS-84)" -ForegroundColor DarkGray
Write-Host ''

if (-not (Test-Path -LiteralPath $python)) {
    Write-Host "  找不到 Python：$python" -ForegroundColor Red
    Read-Host '按回车退出'
    exit 1
}

$devices = & $python -m pymobiledevice3 usbmux list 2>$null | Out-String
if ($devices -notmatch 'UniqueDeviceID') {
    Write-Host '  没有检测到 iPhone。请插上数据线、解锁屏幕并点“信任此电脑”。' -ForegroundColor Red
    Read-Host '按回车退出'
    exit 1
}

Write-Host '  已连接，正在建立隧道并下发位置……' -ForegroundColor Green
Write-Host '  ★ 这个窗口不要关，关了位置就回真实。要恢复：关窗口 或 双击“恢复真实定位”。' -ForegroundColor Yellow
Write-Host ''

& $python -m pymobiledevice3 developer dvt simulate-location set $lat $lon
