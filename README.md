# 校园跑定位模拟工具集

> 通过苹果 DVT 调试通道或安卓模拟定位，把手机 GPS 改到指定路线。
> 三个独立工具，按平台自选。

<p align="center">
  <b>iOS</b> · Python 图形界面 ｜ <b>iOS</b> · PowerShell 控制台 ｜ <b>Android</b> · APK
</p>

---

## 目录

- [原理](#原理)
- [iOS 版（Python 图形界面）](#ios-版python-图形界面)
- [iOS 版（PowerShell 控制台）](#ios-版powershell-控制台)
- [Android 版](#android-版)
- [坐标系统说明](#坐标系统说明)
- [常见问题](#常见问题)

---

## 原理

| 平台 | 通道 | 是否需要 root / 越狱 |
|---|---|---|
| iOS | DVT 调试协议（`developer dvt simulate-location`） | 否，但**必须插线**且开启开发者模式 |
| Android | 系统 mock location API（`LocationManager.addTestProvider`） | 否，但需在开发者选项里指定本应用 |

iOS 的位置由系统定位服务底层注入，**应用无法识别**；安卓写入的位置带 mock 标记，部分 App 会过滤。

---

## iOS 版（Python 图形界面）

### 环境要求

- Windows 10/11
- 已安装 **iTunes** 或微软商店的「Apple 设备」（提供 Apple Mobile Device Support 驱动）
- Python 3.10+
- iPhone 已开启**开发者模式**（设置 → 隐私与安全性 → 开发者模式）

### 安装

```bash
pip install -r requirements.txt
```

### 使用

```bash
python python/app.py
```

或双击 `python/启动iOS模拟器.bat`。

1. 数据线连接 iPhone，点「信任此电脑」
2. 点「检测手机」，显示 `已连接：UDID iOS xx.x (USB)`
3. 点「检查开发者模式」，按提示操作
4. 填速度、圈数，点「开始模拟」
5. 手机上打开跑步 App，位置会沿内置轨迹移动
6. 跑完点「停止」——位置固定在最后一点，不会跳回
7. 确认成绩后点「清除模拟定位」恢复真实定位

### 无线使用

先插线跑一次 `python/开启无线调试.bat`，之后手机和电脑连同一 Wi-Fi 即可拔线。

### 首次运行

需要下载开发者镜像（约 17 MB），默认走 `ghfast.top` 镜像加速。

---

## iOS 版（PowerShell 控制台）

不需要安装 Python 依赖，纯 PowerShell + WPF 界面。

### 前置

```powershell
pip install pymobiledevice3
```

脚本会自动查找 python.exe，也可用环境变量指定：

```powershell
$env:PMD3_PYTHON = "C:\Python312\python.exe"
```

### 使用

右键 `powershell/位置模拟控制台.ps1` → 使用 PowerShell 运行。

功能：

- 输入经纬度直接定位
- 自定义位置库（保存常用地点）
- **高德坐标（GCJ-02）↔ WGS-84 自动换算**
- 关闭窗口 = 自动恢复真实定位

辅助脚本：

| 文件 | 作用 |
|---|---|
| `恢复真实定位.ps1` | 立即清除模拟 |
| `示例-定位到指定坐标.ps1` | 固定坐标的模板，改两行即可 |

---

## Android 版

直接下载：[**FakeRun-NTUQidong-v9-debug.apk**](https://github.com/55563/campus-run-sim/releases/download/v9/FakeRun-NTUQidong-v9-debug.apk)（6.3 MB）

### 安装

1. 传到手机，点开安装（需允许「未知来源」）
2. 设置 → 关于手机 → 连点版本号 7 次，开启开发者选项
3. **开发者选项 → 选择模拟位置信息应用 → 选 FakeGPS**
4. 打开 App，授予定位权限

### 使用

| 参数 | 建议值 | 说明 |
|---|---|---|
| 速度 (m/s) | 3.0 | 5'33"/km，最接近真人 |
| 重复次数 | 0 | 无限循环，手动停 |
| 广播间隔 (s) | 0.3 | 不要小于 0.1 |

点「开始」后，下拉通知栏能看到实时里程：

```
FakeGPS 模拟中
已跑 312 米 / 0.31 公里  速度 3.0 m/s（无限循环）
```

### 注意

- 必须把 FakeGPS 加入**电池优化白名单**，否则会被系统冻结
- 小米/华为还需打开「自启动」并在任务栏锁定
- 部分 App 会检测 mock 标记并丢弃数据，此时需要 root + 隐藏模块

---

## 坐标系统说明

| 坐标系 | 用途 | 文件 |
|---|---|---|
| WGS-84 | GPS 原始坐标，iOS/安卓系统层使用 | `python/track-WGS84.kml` |
| GCJ-02 | 高德/腾讯地图显示的坐标（偏移约 500 m） | `python/track-GCJ02.kml` |

**位置偏移到马路对面/建筑里**，基本就是坐标系用错了，换另一个文件即可。

PowerShell 控制台内置了换算函数，直接输入 GCJ-02 坐标会自动转成 WGS-84 再注入。

---

## 常见问题

<details>
<summary>检测不到手机</summary>

- 换 USB 口（优先主板后置口，别用 Hub）
- 换数据线（必须是能传数据的，纯充电线不行）
- 手机上重新点「信任此电脑」
- 确认「Apple Mobile Device Service」服务在运行
</details>

<details>
<summary>提示未开启开发者模式</summary>

iOS 16+ 每次重启后开发者模式会重置，需要重新到设置里确认一次。
</details>

<details>
<summary>位置不动 / 一会儿跳回真实位置</summary>

- iOS：手机是否锁屏、数据线是否松动、电脑是否休眠
- 安卓：FakeGPS 是否被系统冻结（看通知栏还在不在）；是否被 Wi-Fi 定位覆盖（开飞行模式测试）
</details>

<details>
<summary>轨迹是多边形而不是圆弧</summary>

位置更新间隔太大，两个采样点之间被连成直线。把广播间隔调到 0.3 秒以内。
</details>

<details>
<summary>跑步 App 里程不涨</summary>

该 App 可能过滤了 mock 位置。安卓需要 root + LSPosed 隐藏模块；iOS 的 DVT 方案没有这个问题。
</details>

---

## 免责声明

本项目仅供**定位技术学习与研究**使用，包括 iOS DVT 协议、Android 定位框架、坐标系转换等。

使用本工具伪造运动记录可能违反学校规定或相关服务条款，由此产生的一切后果由使用者自行承担。请勿用于任何商业用途或欺诈场景。
