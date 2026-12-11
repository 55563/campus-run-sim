# 恢复 iPhone 真实定位（清除模拟位置）
# 用法：双击桌面快捷方式“恢复真实定位”。手机需连着电脑并已解锁、信任。

$ErrorActionPreference = 'Stop'
$Host.UI.RawUI.WindowTitle = '恢复真实定位'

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

Write-Host ''

if (-not (Test-Path -LiteralPath $python)) {
    Write-Host "  找不到 Python：$python" -ForegroundColor Red
    Read-Host '按回车退出'
    exit 1
}

$raw = & $python -m pymobiledevice3 usbmux list 2>$null | Out-String
if ($raw -notmatch 'UniqueDeviceID') {
    Write-Host '  没检测到 iPhone：请插 USB、解锁屏幕、点“信任此电脑”，再运行本程序。' -ForegroundColor Yellow
    Write-Host '  暂时不方便插线的话：直接重启 iPhone，模拟位置一定会清除。' -ForegroundColor Yellow
    Read-Host '按回车关闭'
    exit 1
}

Write-Host '  正在清除模拟定位……' -ForegroundColor Cyan
& $python -m pymobiledevice3 developer dvt simulate-location clear

Write-Host ''
if ($LASTEXITCODE -eq 0) {
    Write-Host '  已清除，位置已回到真实定位。' -ForegroundColor Green
    Write-Host '  提示：拔线本身不保证清除，一定要跑一次本程序，或重启手机。' -ForegroundColor DarkGray
} else {
    Write-Host '  清除失败。可重插 USB 再试一次；仍不行就重启 iPhone。' -ForegroundColor Red
}
Read-Host '按回车关闭'
