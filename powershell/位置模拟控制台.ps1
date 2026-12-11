# 位置模拟控制台（WPF 图形界面）
# 功能：把 iPhone 定位改到指定坐标 / 自定义位置管理（含高德坐标自动换算）/ 当前位置查询
# 关闭本窗口 = 停止模拟并恢复真实定位。

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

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
$libDir = $PSScriptRoot
$customFile = Join-Path $libDir '自定义位置.json'
$recFile = Join-Path $libDir '最后定位.json'

$script:proc = $null
$script:logFile = Join-Path $env:TEMP 'pmd3_loc_out.txt'
$script:errFile = Join-Path $env:TEMP 'pmd3_loc_err.txt'
$script:logOffset = 0
$script:errOffset = 0
$script:rsdSeen = $false
$script:applyTime = $null
$script:customs = @()

# ---------- 坐标换算（GCJ-02 <-> WGS-84，与 gcj2wgs.py 同算法） ----------
function TransformLat([double]$x, [double]$y) {
    $r = -100.0 + 2.0 * $x + 3.0 * $y + 0.2 * $y * $y + 0.1 * $x * $y + 0.2 * [math]::Sqrt([math]::Abs($x))
    $r += (20.0 * [math]::Sin(6.0 * $x * [math]::PI) + 20.0 * [math]::Sin(2.0 * $x * [math]::PI)) * 2.0 / 3.0
    $r += (20.0 * [math]::Sin($y * [math]::PI) + 40.0 * [math]::Sin($y / 3.0 * [math]::PI)) * 2.0 / 3.0
    $r += (160.0 * [math]::Sin($y / 12.0 * [math]::PI) + 320.0 * [math]::Sin($y * [math]::PI / 30.0)) * 2.0 / 3.0
    return $r
}
function TransformLon([double]$x, [double]$y) {
    $r = 300.0 + $x + 2.0 * $y + 0.1 * $x * $x + 0.1 * $x * $y + 0.1 * [math]::Sqrt([math]::Abs($x))
    $r += (20.0 * [math]::Sin(6.0 * $x * [math]::PI) + 20.0 * [math]::Sin(2.0 * $x * [math]::PI)) * 2.0 / 3.0
    $r += (20.0 * [math]::Sin($x * [math]::PI) + 40.0 * [math]::Sin($x / 3.0 * [math]::PI)) * 2.0 / 3.0
    $r += (150.0 * [math]::Sin($x / 12.0 * [math]::PI) + 300.0 * [math]::Sin($x / 30.0 * [math]::PI)) * 2.0 / 3.0
    return $r
}
function Wgs2Gcj([double]$lat, [double]$lon) {
    $A = 6378245.0; $EE = 0.00669342162296594323
    $dLat = TransformLat ($lon - 105.0) ($lat - 35.0)
    $dLon = TransformLon ($lon - 105.0) ($lat - 35.0)
    $radLat = $lat / 180.0 * [math]::PI
    $magic = [math]::Sin($radLat); $magic = 1 - $EE * $magic * $magic
    $sqrtMagic = [math]::Sqrt($magic)
    $dLat = ($dLat * 180.0) / (($A * (1 - $EE)) / ($magic * $sqrtMagic) * [math]::PI)
    $dLon = ($dLon * 180.0) / ($A / $sqrtMagic * [math]::Cos($radLat) * [math]::PI)
    return @(($lat + $dLat), ($lon + $dLon))
}
function Gcj2Wgs([double]$glat, [double]$glon) {
    $wlat = $glat; $wlon = $glon
    for ($i = 0; $i -lt 40; $i++) {
        $g = Wgs2Gcj $wlat $wlon
        $difLat = $g[0] - $glat; $difLon = $g[1] - $glon
        $wlat = $wlat - $difLat; $wlon = $wlon - $difLon
        if ([math]::Abs($difLat) -lt 1e-11 -and [math]::Abs($difLon) -lt 1e-11) { break }
    }
    return @($wlat, $wlon)
}

$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="位置模拟控制台" Height="690" Width="580"
        WindowStartupLocation="CenterScreen" ResizeMode="CanResize"
        Background="#0F1115" FontFamily="Microsoft YaHei UI" Foreground="#E6E9EF">
  <Window.Resources>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="8"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent" Margin="2,0,0,0">
              <Track x:Name="PART_Track" IsDirectionReversed="True">
                <Track.Thumb>
                  <Thumb>
                    <Thumb.Template>
                      <ControlTemplate TargetType="Thumb">
                        <Border Background="#333C52" CornerRadius="4" Margin="1,0"/>
                      </ControlTemplate>
                    </Thumb.Template>
                  </Thumb>
                </Track.Thumb>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="TextBlock">
      <Setter Property="Foreground" Value="#E6E9EF"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#8A93A6"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Margin" Value="0,0,0,4"/>
    </Style>
    <Style x:Key="Field" TargetType="TextBox">
      <Setter Property="Background" Value="#0F1115"/>
      <Setter Property="Foreground" Value="#E6E9EF"/>
      <Setter Property="BorderBrush" Value="#2A3040"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="8,6"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="CaretBrush" Value="#E6E9EF"/>
    </Style>
    <Style x:Key="Primary" TargetType="Button">
      <Setter Property="Background" Value="#3D7BFF"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="0,10"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border Background="{TemplateBinding Background}" CornerRadius="8">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="IsMouseOver" Value="True">
          <Setter Property="Background" Value="#5A91FF"/>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style x:Key="Ghost" TargetType="Button">
      <Setter Property="Background" Value="#1B2030"/>
      <Setter Property="Foreground" Value="#E6E9EF"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="0,10"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="IsMouseOver" Value="True">
          <Setter Property="Background" Value="#262D40"/>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style x:Key="Chip" TargetType="Button" BasedOn="{StaticResource Ghost}">
      <Setter Property="Padding" Value="13,7"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Margin" Value="0,0,8,0"/>
      <Setter Property="Background" Value="#26304A"/>
      <Setter Property="BorderBrush" Value="#3B4A6B"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Foreground" Value="#D6E2FF"/>
    </Style>
    <Style x:Key="Toggle" TargetType="ToggleButton">
      <Setter Property="Background" Value="#1B2030"/>
      <Setter Property="Foreground" Value="#8A93A6"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Padding" Value="12,7"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToggleButton">
            <Border x:Name="bg" Background="{TemplateBinding Background}" CornerRadius="7"
                    BorderBrush="#2A3040" BorderThickness="1">
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="bg" Property="Background" Value="#1E3A6B"/>
                <Setter TargetName="bg" Property="BorderBrush" Value="#3D7BFF"/>
                <Setter Property="Foreground" Value="#BFD3FF"/>
              </Trigger>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bg" Property="BorderBrush" Value="#4C5A78"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="TheItem" TargetType="ListBoxItem">
      <Setter Property="Foreground" Value="#D6DEEC"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Border x:Name="ib" Background="Transparent" CornerRadius="6" Margin="0,0,0,2" Padding="10,7">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="ib" Property="Background" Value="#1B2233"/>
              </Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="ib" Property="Background" Value="#26304A"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
    <Grid Margin="22,18,22,18">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>

      <StackPanel Grid.Row="0" Margin="0,0,0,14">
        <TextBlock Text="位置模拟" FontSize="22" FontWeight="SemiBold"/>
        <TextBlock x:Name="txtDevice" Text="正在检测设备……" FontSize="12" Foreground="#8A93A6" Margin="0,6,0,0"/>
      </StackPanel>

      <Border Grid.Row="1" Background="#171A21" CornerRadius="12" Padding="16" Margin="0,0,0,12">
        <StackPanel>
          <TextBlock Text="常用位置" Style="{StaticResource Label}"/>
          <StackPanel Orientation="Horizontal" Margin="0,0,0,14">
            <Button x:Name="btnPreset1" Content="教学楼9号楼" Style="{StaticResource Chip}"/>
            <Button x:Name="btnPreset2" Content="校区中心" Style="{StaticResource Chip}"/>
            <Button x:Name="btnPreset3" Content="清空" Style="{StaticResource Chip}"/>
          </StackPanel>

          <Grid>
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="12"/>
              <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>
            <StackPanel Grid.Column="0">
              <TextBlock Text="纬度" Style="{StaticResource Label}"/>
              <TextBox x:Name="txtLat" Style="{StaticResource Field}" Text="31.901337"/>
            </StackPanel>
            <StackPanel Grid.Column="2">
              <TextBlock Text="经度" Style="{StaticResource Label}"/>
              <TextBox x:Name="txtLon" Style="{StaticResource Field}" Text="121.850968"/>
            </StackPanel>
          </Grid>

          <Grid Margin="0,12,0,0">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="Auto"/>
              <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>
            <ToggleButton x:Name="chkGcj" Grid.Column="0" Style="{StaticResource Toggle}"
                          Content="上面填的是高德 / 微信坐标（GCJ-02）" VerticalAlignment="Bottom"/>
            <TextBlock Grid.Column="1" x:Name="txtConv" Text="" FontSize="11" Foreground="#6E7789"
                       VerticalAlignment="Center" Margin="10,0,0,0" TextWrapping="Wrap"/>
          </Grid>

          <TextBlock Text="备注名（仅显示用）" Style="{StaticResource Label}" Margin="0,12,0,4"/>
          <TextBox x:Name="txtName" Style="{StaticResource Field}" Text="示例地点"/>
        </StackPanel>
      </Border>

      <Grid Grid.Row="2" Margin="0,0,0,12">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="10"/>
          <ColumnDefinition Width="*"/>
        </Grid.ColumnDefinitions>
        <Button x:Name="btnApply" Grid.Column="0" Content="应用到 iPhone" Style="{StaticResource Primary}"/>
        <Button x:Name="btnClear" Grid.Column="2" Content="恢复真实定位" Style="{StaticResource Ghost}"/>
      </Grid>

      <Border Grid.Row="3" Background="#171A21" CornerRadius="12" Padding="14,12" Margin="0,0,0,12">
        <Grid>
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <Ellipse Grid.Column="0" x:Name="dot" Width="9" Height="9" Fill="#5A6272" VerticalAlignment="Center"/>
          <TextBlock Grid.Column="1" x:Name="txtStatus" Text="未运行" FontSize="13" Margin="10,0,0,0"
                     VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
          <TextBlock Grid.Column="2" x:Name="txtNow" Text="" FontSize="11" Foreground="#7C8699"
                     VerticalAlignment="Center" Margin="8,0,0,0"/>
        </Grid>
      </Border>

      <Border Grid.Row="4" Background="#171A21" CornerRadius="12" Padding="16" Margin="0,0,0,12">
        <StackPanel>
          <TextBlock Text="自定义位置" FontSize="15" FontWeight="SemiBold" Margin="0,0,0,2"/>
          <TextBlock Text="把常用坐标存下来，下次一键取用" FontSize="11" Foreground="#6E7789" Margin="0,0,0,12"/>

          <Grid>
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="8"/>
              <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <TextBox x:Name="txtSaveName" Grid.Column="0" Style="{StaticResource Field}" Text=""/>
            <Button x:Name="btnSave" Grid.Column="2" Content="保存上面的坐标" Style="{StaticResource Chip}"
                    Background="#1E3A6B" BorderBrush="#3D7BFF" Foreground="#BFD3FF" Margin="0"/>
          </Grid>

          <ListBox x:Name="lstCustom" Height="92" Margin="0,12,0,0" Background="#0B0D11"
                   BorderBrush="#1E2431" BorderThickness="1" ItemContainerStyle="{StaticResource TheItem}"
                   ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>

          <Grid Margin="0,10,0,0">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="8"/>
              <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>
            <Button x:Name="btnUse" Grid.Column="0" Content="取用到上方" Style="{StaticResource Ghost}" Padding="0,8" FontSize="13"/>
            <Button x:Name="btnDel" Grid.Column="2" Content="删除选中" Style="{StaticResource Ghost}" Padding="0,8" FontSize="13"/>
          </Grid>
        </StackPanel>
      </Border>

      <Border Grid.Row="5" Background="#171A21" CornerRadius="12" Padding="16" Margin="0,0,0,12">
        <StackPanel>
          <Grid>
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <TextBlock Grid.Column="0" Text="位置查询" FontSize="15" FontWeight="SemiBold" VerticalAlignment="Center"/>
            <Button x:Name="btnQuery" Grid.Column="1" Content="查询当前状态" Style="{StaticResource Chip}"
                    Background="#1B2030" BorderBrush="#333C52" Foreground="#C9D3E6" Margin="0"/>
          </Grid>
          <TextBlock x:Name="txtQuery" Text="点右侧按钮，读取手机与模拟会话的当前状态"
                     FontSize="12" Foreground="#8A93A6" Margin="0,10,0,0" TextWrapping="Wrap" LineHeight="20"/>
        </StackPanel>
      </Border>

      <Border Grid.Row="6" Background="#0B0D11" CornerRadius="12" Padding="12" BorderBrush="#1E2431" BorderThickness="1" Margin="0,0,0,10">
        <DockPanel>
          <TextBlock DockPanel.Dock="Top" Text="日志" FontSize="12" Foreground="#6E7789" Margin="2,0,0,8"/>
          <TextBox x:Name="txtLog" Height="100" Background="Transparent" BorderThickness="0" Foreground="#9AA6BF"
                   FontFamily="Cascadia Mono, Consolas" FontSize="11" IsReadOnly="True"
                   VerticalScrollBarVisibility="Auto" TextWrapping="Wrap" AcceptsReturn="True"/>
        </DockPanel>
      </Border>

      <TextBlock Grid.Row="7" Margin="0,2,0,0" FontSize="11" Foreground="#5F6878"
                 Text="保持本窗口开启才会持续生效；关闭窗口会自动清除模拟位置并还原。"/>
      <TextBlock Grid.Row="8" Margin="0,4,0,0" FontSize="11" Foreground="#5F6878"
                 Text="前提：USB 连接 + iPhone 已开启“开发者模式”。"/>
    </Grid>
  </ScrollViewer>
</Window>
'@

$win = [Windows.Markup.XamlReader]::Parse($xaml)

$txtLat = $win.FindName('txtLat')
$txtLon = $win.FindName('txtLon')
$txtName = $win.FindName('txtName')
$txtDevice = $win.FindName('txtDevice')
$txtStatus = $win.FindName('txtStatus')
$txtNow = $win.FindName('txtNow')
$txtLog = $win.FindName('txtLog')
$txtQuery = $win.FindName('txtQuery')
$txtConv = $win.FindName('txtConv')
$txtSaveName = $win.FindName('txtSaveName')
$dot = $win.FindName('dot')
$chkGcj = $win.FindName('chkGcj')
$btnApply = $win.FindName('btnApply')
$btnClear = $win.FindName('btnClear')
$btnPreset1 = $win.FindName('btnPreset1')
$btnPreset2 = $win.FindName('btnPreset2')
$btnPreset3 = $win.FindName('btnPreset3')
$btnSave = $win.FindName('btnSave')
$btnUse = $win.FindName('btnUse')
$btnDel = $win.FindName('btnDel')
$btnQuery = $win.FindName('btnQuery')
$lstCustom = $win.FindName('lstCustom')

function Write-Log([string]$text) {
    if ([string]::IsNullOrWhiteSpace($text)) { return }
    $txtLog.AppendText("$text`r`n")
    $txtLog.ScrollToEnd()
}

function Set-Status([string]$text, [string]$color) {
    $txtStatus.Text = $text
    try {
        $c = [System.Windows.Media.ColorConverter]::ConvertFromString($color.Trim())
        $dot.Fill = (New-Object System.Windows.Media.SolidColorBrush $c)
    } catch {
        Write-Log "[!] 状态色无效：[$color]"
        try {
            $dot.Fill = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#8A93A6')))
        } catch {}
    }
}

function Invoke-Safe([scriptblock]$body) {
    try { & $body }
    catch { Write-Log "[!] 操作出错：$($_.Exception.Message)" ; Set-Status '操作出错，见日志' '#EB5757' }
}

function Get-DeviceInfo {
    try {
        $raw = & $python -m pymobiledevice3 usbmux list 2>$null | Out-String
        if ($raw -notmatch 'UniqueDeviceID') { return $null }
        return ($raw | ConvertFrom-Json)[0]
    } catch { return $null }
}

function Get-DevModeStatus {
    try {
        $raw = (& $python -m pymobiledevice3 amfi developer-mode-status 2>$null | Out-String).Trim()
        if ($raw -match 'true') { return '已开启' }
        if ($raw -match 'false') { return '未开启' }
        return '未知'
    } catch { return '未知' }
}

function Get-LiveSession {
    $p = Get-CimInstance Win32_Process -Filter "Name='python.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and $_.CommandLine -match 'simulate-location' } | Select-Object -First 1
    if (-not $p) { return $null }
    $lat = $null; $lon = $null
    if ($p.CommandLine -match 'simulate-location\s+set\s+([-\d\.]+)\s+([-\d\.]+)') {
        $lat = [double]$Matches[1]; $lon = [double]$Matches[2]
    }
    return [pscustomobject]@{ Pid = $p.ProcessId; Lat = $lat; Lon = $lon; Since = $p.CreationDate }
}

function Stop-LocationProcess {
    if ($script:proc -and -not $script:proc.HasExited) {
        try { $script:proc.Kill() } catch {}
    }
    Get-CimInstance Win32_Process -Filter "Name='python.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and $_.CommandLine -match 'simulate-location' } |
        ForEach-Object { try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } catch {} }
    $script:proc = $null
}

# ---------- 自定义位置存取 ----------
function Load-Customs {
    $script:customs = @()
    if (Test-Path -LiteralPath $customFile) {
        try {
            $raw = Get-Content -LiteralPath $customFile -Raw -Encoding UTF8
            if ($raw -and $raw.Trim()) {
                $data = $raw | ConvertFrom-Json
                $script:customs = @($data | ForEach-Object {
                    [pscustomobject]@{ name = [string]$_.name; lat = [double]$_.lat; lon = [double]$_.lon }
                })
            }
        } catch { $script:customs = @() }
    }
}
function Save-Customs {
    $out = @($script:customs | ForEach-Object { [pscustomobject]@{ name = $_.name; lat = $_.lat; lon = $_.lon } })
    $json = if ($out.Count -eq 0) { '[]' } else { ConvertTo-Json -InputObject $out -Depth 4 }
    [System.IO.File]::WriteAllText($customFile, $json, (New-Object System.Text.UTF8Encoding($false)))
}
function Update-CustomList {
    $items = @($script:customs | ForEach-Object { '{0}   ·   {1:F6}, {2:F6}' -f $_.name, $_.lat, $_.lon })
    $lstCustom.ItemsSource = [string[]]$items
}

# ---------- 最后下发记录（iOS 无法反查，只能靠本地记录） ----------
function Save-Record([double]$lat, [double]$lon, [string]$name, [int]$procId, [bool]$cleared) {
    $g = Wgs2Gcj $lat $lon
    $rec = [pscustomobject]@{
        time    = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        name    = $name
        wgs_lat = [math]::Round($lat, 6)
        wgs_lon = [math]::Round($lon, 6)
        gcj_lat = [math]::Round($g[0], 6)
        gcj_lon = [math]::Round($g[1], 6)
        pid     = $procId
        cleared = $cleared
    }
    try {
        [System.IO.File]::WriteAllText($recFile, (ConvertTo-Json -InputObject $rec -Depth 3), (New-Object System.Text.UTF8Encoding($false)))
    } catch {}
    $script:lastRec = $rec
}
function Get-Record {
    if (-not (Test-Path -LiteralPath $recFile)) { return $null }
    try { return (Get-Content -LiteralPath $recFile -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}
function Update-NowLabel($session) {
    if ($session -and $null -ne $session.Lat) {
        $txtNow.Text = ('{0:F6}, {1:F6}' -f $session.Lat, $session.Lon)
        $txtNow.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#38C172')))
        return
    }
    if (-not $session -and $script:lastRec) {
        $txtNow.Text = ('上次 {0:F6}, {1:F6}' -f [double]$script:lastRec.wgs_lat, [double]$script:lastRec.wgs_lon)
        $txtNow.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#7C8699')))
        return
    }
    $txtNow.Text = ''
}
function Get-EditLatLon {
    $latText = $txtLat.Text.Trim(); $lonText = $txtLon.Text.Trim()
    $lat = 0.0; $lon = 0.0
    if (-not [double]::TryParse($latText, [ref]$lat) -or $lat -lt -90 -or $lat -gt 90) { return $null }
    if (-not [double]::TryParse($lonText, [ref]$lon) -or $lon -lt -180 -or $lon -gt 180) { return $null }
    if ($chkGcj.IsChecked -eq $true) {
        $w = Gcj2Wgs $lat $lon
        return @([math]::Round($w[0], 6), [math]::Round($w[1], 6))
    }
    return @($lat, $lon)
}

function Invoke-Apply {
    $pair = Get-EditLatLon
    if (-not $pair) {
        Set-Status '纬度/经度不合法' '#EB5757'
        Write-Log '[×] 经纬度格式不对：纬度 -90~90，经度 -180~180，用小数点。'
        return
    }
    $lat = $pair[0]; $lon = $pair[1]

    $dev = Get-DeviceInfo
    if (-not $dev) {
        Set-Status '没检测到 iPhone' '#EB5757'
        Write-Log '[×] 未发现设备：请插线、解锁、点“信任此电脑”。'
        return
    }

    if ((Get-DevModeStatus) -eq '未开启') {
        Set-Status '开发者模式未开启' '#EB5757'
        Write-Log '[×] iPhone 的“开发者模式”没开：设置 → 隐私与安全性 → 开发者模式，打开后按提示重启。'
        return
    }

    Stop-LocationProcess
    $script:logOffset = 0
    $script:errOffset = 0
    $script:rsdSeen = $false
    $script:applyTime = Get-Date
    Set-Content -LiteralPath $script:logFile -Value '' -Encoding UTF8
    Set-Content -LiteralPath $script:errFile -Value '' -Encoding UTF8

    if ($chkGcj.IsChecked -eq $true) {
        Write-Log ('[⇄] 已把 GCJ-02 换算成 WGS-84：{0}, {1}' -f $lat, $lon)
    }
    Write-Log "[→] $($txtName.Text.Trim())  $lat, $lon"
    Set-Status '正在建立隧道……' '#F2C94C'

    $argList = @('-m', 'pymobiledevice3', 'developer', 'dvt', 'simulate-location', 'set', [string]$lat, [string]$lon)
    $script:proc = Start-Process -FilePath $python -ArgumentList $argList -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput $script:logFile -RedirectStandardError $script:errFile
    if ($script:proc) {
        Save-Record $lat $lon $txtName.Text.Trim() $script:proc.Id $false
        $txtNow.Text = ('{0:F6}, {1:F6}' -f $lat, $lon)
        $txtNow.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#38C172')))
    }
}

function Invoke-Clear {
    Stop-LocationProcess
    $r = $script:lastRec
    if ($r) { Save-Record ([double]$r.wgs_lat) ([double]$r.wgs_lon) ([string]$r.name) 0 $true }
    $txtNow.Text = ''
    try {
        & $python -m pymobiledevice3 developer dvt simulate-location clear 2>&1 | Out-Null
        Write-Log '[✓] 已清除模拟定位，恢复真实位置。'
        Set-Status '已恢复真实定位' '#38C172'
    } catch {
        Write-Log '[!] 清除命令失败，可插线重试或重启手机。'
        Set-Status '清除失败' '#EB5757'
    }
}

function Invoke-Query {
    $lines = @()
    $dev = Get-DeviceInfo
    if ($dev) {
        $lines += "设备：$($dev.DeviceName) · $($dev.ProductType) · iOS $($dev.ProductVersion)"
        $lines += "开发者模式：$(Get-DevModeStatus)"
        $lines += 'USB：已连接'
    } else {
        $lines += '设备：未连接（插线、解锁并信任此电脑后再查）'
        $lines += '开发者模式：读不到（需要设备在线）'
    }

    $s = Get-LiveSession
    if ($s) {
        $dur = (Get-Date) - $s.Since
        $durText = '{0} 分 {1} 秒' -f [int]$dur.TotalMinutes, $dur.Seconds
        $lines += "当前：模拟中（PID $($s.Pid)，已运行 $durText）"
        if ($null -ne $s.Lat) {
            $g = Wgs2Gcj $s.Lat $s.Lon
            $lines += ('模拟坐标 WGS-84：{0:F6}, {1:F6}' -f $s.Lat, $s.Lon)
            $lines += ('对应 GCJ-02：{0:F6}, {1:F6}（高德/微信显示）' -f $g[0], $g[1])
        }
    } else {
        $lines += '当前：本机没有模拟会话'
    }

    $r = $script:lastRec
    if ($r) {
        $flag = if ($null -eq $r.cleared) { '清除状态未知' } elseif ($r.cleared -eq $true) { '已清除' } else { '未显式清除' }
        $lines += "最后一次下发：$($r.name)（$($r.time)，$flag）"
        $lines += ('  该点 WGS-84：{0:F6}, {1:F6}' -f [double]$r.wgs_lat, [double]$r.wgs_lon)
        $lines += ('  该点 GCJ-02：{0:F6}, {1:F6}' -f [double]$r.gcj_lat, [double]$r.gcj_lon)
        if (-not $s) {
            $lines += '  手机现在停在哪，要开手机地图看蓝点；要放回该点，点「应用到 iPhone」即可。'
        }
    } else {
        $lines += '最后一次下发：这台电脑上暂无记录'
    }

    $txtQuery.Text = ($lines -join "`r`n")
    foreach ($l in $lines) { Write-Log "[?] $l" }
    Set-Status '已刷新状态' '#8A93A6'
}

# ---------- 事件 ----------
$btnPreset1.Add_Click({
    $txtLat.Text = '31.901337'; $txtLon.Text = '121.850968'
    $txtName.Text = '示例地点'
    $chkGcj.IsChecked = $false; $txtConv.Text = ''
})
$btnPreset2.Add_Click({
    $txtLat.Text = '31.904675'; $txtLon.Text = '121.852265'
    $txtName.Text = '示例地点'
    $chkGcj.IsChecked = $false; $txtConv.Text = ''
})
$btnPreset3.Add_Click({
    $txtLat.Text = ''; $txtLon.Text = ''; $txtName.Text = ''
    $chkGcj.IsChecked = $false; $txtConv.Text = ''
})
$chkGcj.Add_Checked({
    $lat = 0.0; $lon = 0.0
    if ([double]::TryParse($txtLat.Text.Trim(), [ref]$lat) -and [double]::TryParse($txtLon.Text.Trim(), [ref]$lon)) {
        $w = Gcj2Wgs $lat $lon
        $txtConv.Text = ('→ WGS-84：{0:F6}, {1:F6}' -f $w[0], $w[1])
    } else { $txtConv.Text = '填好经纬度后显示换算结果' }
})
$chkGcj.Add_Unchecked({ $txtConv.Text = '' })
$btnApply.Add_Click({ Invoke-Apply })
$btnClear.Add_Click({ Invoke-Clear })
$btnQuery.Add_Click({ Invoke-Query })

$btnSave.Add_Click({
    $name = $txtSaveName.Text.Trim()
    if (-not $name) { $name = $txtName.Text.Trim() }
    if (-not $name) {
        Set-Status '先给这个位置起个名字' '#EB5757'
        Write-Log '[×] 在“保存上面的坐标”左边输入一个名字。'
        return
    }
    $pair = Get-EditLatLon
    if (-not $pair) { Set-Status '经纬度不合法' '#EB5757'; return }

    $kept = @($script:customs | Where-Object { $_.name -ne $name })
    $script:customs = @($kept + @([pscustomobject]@{ name = $name; lat = $pair[0]; lon = $pair[1] }))
    Save-Customs
    Update-CustomList
    $txtSaveName.Text = ''
    Write-Log ('[＋] 已保存自定义位置：{0}  {1}, {2}' -f $name, $pair[0], $pair[1])
    Set-Status "已保存：$name" '#38C172'
})

$btnUse.Add_Click({
    $i = $lstCustom.SelectedIndex
    if ($i -lt 0 -or $i -ge $script:customs.Count) { Set-Status '先在列表里选一项' '#EB5757'; return }
    $c = $script:customs[$i]
    $chkGcj.IsChecked = $false
    $txtConv.Text = ''
    $txtLat.Text = ('{0:F6}' -f $c.lat)
    $txtLon.Text = ('{0:F6}' -f $c.lon)
    $txtName.Text = $c.name
    Write-Log ('[↺] 已取用《{0}》 {1:F6}, {2:F6}' -f $c.name, $c.lat, $c.lon)
    Set-Status "已填入：$($c.name)，点「应用到 iPhone」生效" '#8A93A6'
})

$btnDel.Add_Click({
    $i = $lstCustom.SelectedIndex
    if ($i -lt 0 -or $i -ge $script:customs.Count) { Set-Status '先在列表里选一项' '#EB5757'; return }
    $name = $script:customs[$i].name
    $script:customs = @($script:customs | Where-Object { $_.name -ne $name })
    Save-Customs
    Update-CustomList
    Write-Log "[－] 已删除：$name"
    Set-Status "已删除：$name" '#8A93A6'
})

# ---------- 定时器 ----------
$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(1)
$timer.Add_Tick({
    $dev = Get-DeviceInfo
    if ($dev) {
        $txtDevice.Text = "设备：$($dev.DeviceName) · iOS $($dev.ProductVersion) · USB 已连接"
        $txtDevice.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#38C172')))
    } else {
        $txtDevice.Text = '设备：未连接（插线、解锁并信任此电脑）'
        $txtDevice.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#EB5757')))
    }

    if (Test-Path -LiteralPath $script:logFile) {
        $text = Get-Content -LiteralPath $script:logFile -Raw -ErrorAction SilentlyContinue
        if ($text -and $text.Length -gt $script:logOffset) {
            $new = $text.Substring($script:logOffset)
            $script:logOffset = $text.Length
            foreach ($line in ($new -split "`r?`n")) { if ($line.Trim()) { Write-Log $line } }
        }
    }

    if (Test-Path -LiteralPath $script:errFile) {
        $etext = Get-Content -LiteralPath $script:errFile -Raw -ErrorAction SilentlyContinue
        if ($etext -and $etext.Length -gt $script:errOffset) {
            $enew = $etext.Substring($script:errOffset)
            $script:errOffset = $etext.Length
            foreach ($line in ($enew -split "`r?`n")) {
                if (-not $line.Trim()) { continue }
                if ($line -match 'Trying again over a no-root userspace tunnel') { continue }
                if ($line -match 'RSD established') {
                    $script:rsdSeen = $true
                    Write-Log '[✓] 隧道已建立，坐标已下发。'
                    Set-Status '已生效：位置已锁定（关窗口即还原）' '#38C172'
                    continue
                }
                if ($line -match 'Traceback|No device|Unable to|ERROR') { Set-Status '出错，见下方日志' '#EB5757' }
                Write-Log $line
            }
        }
    }

    $alive = $false
    if ($script:proc) {
        if ($script:proc.HasExited) {
            Set-Status '进程已退出，位置已回真实' '#EB5757'
            $script:proc = $null; $script:applyTime = $null
        } else { $alive = $true }
    }
    if (-not $alive) {
        $ls = Get-LiveSession
        $alive = [bool]$ls
        Update-NowLabel $ls
    }
    if ($alive -and -not $script:rsdSeen) {
        $elapsed = 99
        if ($script:applyTime) { $elapsed = ((Get-Date) - $script:applyTime).TotalSeconds }
        if ($elapsed -gt 8) {
            $script:rsdSeen = $true
            Write-Log '[✓] 会话已建立，位置已锁定。'
            Set-Status '已生效：位置已锁定（关窗口即还原）' '#38C172'
        } else {
            Set-Status '隧道建立中……（约 5~20 秒）' '#F2C94C'
        }
    }
    if (-not $alive -and $script:rsdSeen) {
        $script:rsdSeen = $false
        Set-Status '已停止，位置已回真实' '#8A93A6'
    }
})
$timer.Start()

# ---------- 初始化 ----------
$workH = [System.Windows.SystemParameters]::WorkArea.Height
$win.Height = [math]::Min(690, [math]::Max(520, $workH - 24))
$win.Width = [math]::Min(580, [System.Windows.SystemParameters]::WorkArea.Width - 24)

Load-Customs
Update-CustomList
$script:lastRec = Get-Record
Update-NowLabel $null

$existing = Get-LiveSession
if ($existing) { Set-Status '已生效（检测到正在运行的会话）' '#38C172'; $script:rsdSeen = $true }

$win.Add_Closing({
    $timer.Stop()
    Write-Log '[…] 正在清除模拟位置，恢复真实定位……'
    $txtStatus.Text = '正在恢复真实定位……'
    $dev = Get-DeviceInfo
    if ($dev) {
        $clr = Start-Process -FilePath $python -WindowStyle Hidden -PassThru `
            -ArgumentList @('-m', 'pymobiledevice3', 'developer', 'dvt', 'simulate-location', 'clear')
        try { $clr | Wait-Process -Timeout 15 -ErrorAction Stop } catch {}
        if (-not $clr.HasExited) { try { $clr.Kill() } catch {} }
    } elseif ($script:rsdSeen) {
        [void][System.Windows.MessageBox]::Show(
            "手机已断开连接，无法下发清除指令。`n`n模拟位置可能仍停留在设备上：请插上 USB 后点桌面「恢复真实定位」，或直接重启 iPhone（重启必定清除）。",
            '手机不在线', 'OK', 'Warning')
    }
    Stop-LocationProcess
})

[void]$win.ShowDialog()
