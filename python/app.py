"""iOS 校园跑模拟器 —— 通过 DVT 服务把轨迹推给 USB 连接的 iPhone。

运行前置条件：
  1. iPhone 已用数据线连上这台电脑并「信任此电脑」
  2. iPhone 已开启 设置 → 隐私与安全性 → 开发者模式（iOS 16+）
  3. 已安装 Apple Mobile Device Support（iTunes / Apple 设备）
"""
import json
import os
import queue
import re
import subprocess
import sys
import threading
import time
import tkinter as tk
from tkinter import messagebox, ttk

import gen_gpx

HERE = os.path.dirname(os.path.abspath(__file__))
PY = sys.executable
CREATE_NO_WINDOW = 0x08000000 if os.name == "nt" else 0

MAX_LAPS = 200        # 200 圈 ≈ 83 km，足够任何考核；防止误填导致几十天时长
MIN_SPEED = 0.5
MAX_SPEED = 20.0

# pymobiledevice3 默认写 %USERPROFILE%\.pymobiledevice3，本机该目录写不进去，
# 改指向工程内目录；子进程会继承这个环境变量。
_HOME_OVERRIDE = os.path.abspath(os.path.join(HERE, "..", "..", "_src", "_toolchain", "ios-home"))
try:
    os.makedirs(_HOME_OVERRIDE, exist_ok=True)
    os.environ["USERPROFILE"] = _HOME_OVERRIDE
    os.environ.setdefault("DSH_GH_MIRROR", "https://ghfast.top/")
except Exception:  # noqa: BLE001
    pass


def run_cmd(args, timeout=180):
    """执行 pymobiledevice3 子命令，返回 (returncode, text)。"""
    try:
        p = subprocess.run(
            [PY, "-m", "pymobiledevice3"] + args,
            capture_output=True, text=True, encoding="utf-8", errors="replace",
            timeout=timeout, creationflags=CREATE_NO_WINDOW,
        )
        return p.returncode, (p.stdout or "") + (p.stderr or "")
    except subprocess.TimeoutExpired:
        return -1, "命令超时：%s" % " ".join(args)
    except Exception as e:  # noqa: BLE001
        return -1, "执行失败：%s" % e


class App(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title("iOS 校园跑模拟器 · 南通大学启东校区")
        self.geometry("720x520")
        self.minsize(640, 460)

        self.devices = []
        self.ios_major = None
        self.player = None
        self.holder = None
        self.current_pos = None
        self.total_seconds = 0.0
        self.started_at = 0.0
        self.log_q = queue.Queue()
        self.running = False

        self._build_ui()
        self.after(120, self._drain_log)
        self.after(300, self._tick)
        # 启动时抢到最前面，避免用户以为没打开
        try:
            self.deiconify()
            self.lift()
            self.attributes("-topmost", True)
            self.after(800, lambda: self.attributes("-topmost", False))
            self.focus_force()
        except Exception:  # noqa: BLE001
            pass
        threading.Thread(target=self.refresh_devices, daemon=True).start()

    # ---------------- UI ----------------
    def _build_ui(self):
        pad = {"padx": 10, "pady": 6}

        top = ttk.LabelFrame(self, text="设备")
        top.pack(fill="x", **pad)

        self.dev_label = ttk.Label(top, text="正在检测…", foreground="#b00")
        self.dev_label.pack(side="left", padx=8, pady=8)

        ttk.Button(top, text="检测手机", command=lambda: threading.Thread(target=self.refresh_devices, daemon=True).start()).pack(side="right", padx=8, pady=8)
        ttk.Button(top, text="检查开发者模式", command=self.check_developer_mode).pack(side="right", pady=8)

        cfg = ttk.LabelFrame(self, text="参数")
        cfg.pack(fill="x", **pad)

        ttk.Label(cfg, text="速度 (m/s)").grid(row=0, column=0, padx=8, pady=8, sticky="w")
        self.speed_var = tk.StringVar(value="3.0")
        ttk.Entry(cfg, textvariable=self.speed_var, width=8).grid(row=0, column=1, sticky="w")

        ttk.Label(cfg, text="圈数").grid(row=0, column=2, padx=(18, 4), pady=8, sticky="w")
        self.laps_var = tk.StringVar(value="5")
        ttk.Entry(cfg, textvariable=self.laps_var, width=6).grid(row=0, column=3, sticky="w")

        self.info_label = ttk.Label(cfg, text="每圈 417 m")
        self.info_label.grid(row=0, column=4, padx=14, sticky="w")

        ttk.Button(cfg, text="按参数刷新预估", command=self.update_estimate).grid(row=0, column=5, padx=8)

        ctrl = ttk.Frame(self)
        ctrl.pack(fill="x", **pad)
        self.btn_start = ttk.Button(ctrl, text="▶  开始模拟", command=self.start)
        self.btn_start.pack(side="left", padx=(0, 8))
        self.btn_stop = ttk.Button(ctrl, text="■  停止", command=self.stop, state="disabled")
        self.btn_stop.pack(side="left", padx=8)
        ttk.Button(ctrl, text="清除模拟定位", command=self.clear_location).pack(side="left", padx=8)

        prog = ttk.Frame(self)
        prog.pack(fill="x", **pad)
        self.bar = ttk.Progressbar(prog, mode="determinate", maximum=100)
        self.bar.pack(fill="x", side="left", expand=True)
        self.time_label = ttk.Label(prog, text="00:00 / 00:00", width=14, anchor="e")
        self.time_label.pack(side="right", padx=(8, 0))

        logf = ttk.LabelFrame(self, text="日志")
        logf.pack(fill="both", expand=True, **pad)
        self.log = tk.Text(logf, height=10, wrap="word", state="disabled", font=("Consolas", 9))
        self.log.pack(fill="both", expand=True, side="left")
        sb = ttk.Scrollbar(logf, command=self.log.yview)
        sb.pack(side="right", fill="y")
        self.log.configure(yscrollcommand=sb.set)

        self.update_estimate()

    def log_line(self, msg):
        self.log_q.put("%s  %s" % (time.strftime("%H:%M:%S"), msg))

    def _drain_log(self):
        while True:
            try:
                msg = self.log_q.get_nowait()
            except queue.Empty:
                break
            self.log.configure(state="normal")
            self.log.insert("end", msg + "\n")
            self.log.see("end")
            self.log.configure(state="disabled")
        self.after(120, self._drain_log)

    # ---------------- 设备 ----------------
    def refresh_devices(self):
        rc, out = run_cmd(["usbmux", "list"], timeout=25)
        try:
            self.devices = json.loads(out) if out.strip().startswith("[") else []
        except Exception:
            self.devices = []

        if self.devices:
            d = self.devices[0]
            serial = d.get("SerialNumber") or d.get("UniqueDeviceID") or "未知"
            conn = d.get("ConnectionType", "USB")
            ver = d.get("ProductVersion") or "?"
            m = re.match(r"(\d+)", str(ver))
            if m:
                self.ios_major = int(m.group(1))
            text = "已连接：%s  iOS %s  (%s)" % (serial[:24], ver, conn)
            color = "#080"
        else:
            text = "未检测到 iPhone —— 请用数据线连接并「信任此电脑」"
            color = "#b00"
        # tkinter 不是线程安全的，界面更新必须回到主线程
        has_dev = bool(self.devices)
        self.after(0, lambda: self._apply_device_ui(text, color, has_dev))

    def _apply_device_ui(self, text, color, has_dev):
        self.dev_label.configure(text=text, foreground=color)
        self.log_line("设备列表：" + (text if has_dev else "无"))

    def _query_ios_version(self):
        return self.ios_major

    def _sim_base(self):
        """iOS 17+ 走 dvt，17 以下走 legacy 命令。"""
        if self.ios_major is not None and self.ios_major < 17:
            return ["developer", "simulate-location"]
        return ["developer", "dvt", "simulate-location"]

    def check_developer_mode(self):
        def work():
            rc, out = run_cmd(["amfi", "developer-mode-status"], timeout=30)
            txt = (out or "").strip().splitlines()[-1] if (out or "").strip() else ""
            self.log_line("开发者模式状态：" + (txt or "(无输出)"))
            enabled = "true" in txt.lower()
            self.after(0, lambda: self._on_dm_status(enabled, txt))

        threading.Thread(target=work, daemon=True).start()

    def _on_dm_status(self, enabled, txt):
        if enabled:
            messagebox.showinfo("开发者模式", "已开启 ✓\n\n可以点「开始模拟」了。")
            return
        # iOS 26 上没连过 Xcode 的话，这个开关在设置里根本不显示
        if messagebox.askyesno(
            "开发者模式未开启",
            "检测到开发者模式没开。\n\n"
            "iOS 26 上如果设置里看不到这个开关，可以让我直接从电脑打开。\n"
            "注意：手机会重启一次。\n\n现在开启吗？",
        ):
            self.log_line("正在让开关显示出来…")
            threading.Thread(target=self._enable_dm, daemon=True).start()

    def _enable_dm(self):
        rc, out = run_cmd(["amfi", "reveal-developer-mode"], timeout=120)
        self.log_line("reveal: %s" % out.strip()[:200])
        rc, out = run_cmd(["amfi", "enable-developer-mode"], timeout=240)
        self.log_line("enable: %s" % out.strip()[:300])
        self.log_line("如果手机重启了，重启完再点一次「检测手机」，然后点「开始模拟」。")

    # ---------------- 参数 ----------------
    def update_estimate(self):
        try:
            speed = float(self.speed_var.get())
            laps = int(self.laps_var.get())
            if speed <= 0 or laps <= 0:
                raise ValueError
        except ValueError:
            self.info_label.configure(text="参数不合法")
            return
        if laps > MAX_LAPS:
            self.laps_var.set(str(MAX_LAPS))
            laps = MAX_LAPS
            self.info_label.configure(text="圈数已按上限 %d 修正" % MAX_LAPS)
            return
        if speed > MAX_SPEED or speed < MIN_SPEED:
            speed = max(MIN_SPEED, min(MAX_SPEED, speed))
            self.speed_var.set("%.1f" % speed)
        _, lap_len, total_t = gen_gpx.build(laps, speed)
        self.total_seconds = total_t
        self.info_label.configure(
            text="每圈 %.0f m  总里程 %.2f km  预计 %d 分 %02d 秒"
            % (lap_len, lap_len * laps / 1000, total_t // 60, total_t % 60)
        )

    # ---------------- 运行 ----------------
    def start(self):
        if not self.devices:
            messagebox.showerror("没有设备", "没检测到 iPhone。\n请用数据线连接手机，解锁屏幕并点「信任」。")
            return
        try:
            speed = float(self.speed_var.get())
            laps = int(self.laps_var.get())
            assert speed > 0 and laps > 0
        except Exception:
            messagebox.showerror("参数错误", "速度和圈数必须是正数。")
            return
        if laps > MAX_LAPS:
            messagebox.showerror("圈数太大", "圈数最多 %d 圈（约 %.0f 公里）。\n请改小后重试。"
                                 % (MAX_LAPS, MAX_LAPS * 0.417))
            return

        self.update_estimate()
        self.btn_start.configure(state="disabled")
        self.btn_stop.configure(state="normal")
        self.running = True
        self.bar["value"] = 0
        self.run_id = getattr(self, "run_id", 0) + 1
        rid = self.run_id
        # GPX 放完后进程会停在最后一点，这里只是把界面状态切回来
        self.after(int(self.total_seconds * 1000) + 4000, lambda: self._on_playback_done(rid))
        threading.Thread(target=self._run_flow, args=(laps, speed), daemon=True).start()

    def _on_playback_done(self, rid):
        if rid != getattr(self, "run_id", 0) or not self.running:
            return
        self.running = False
        self.bar["value"] = 100
        self.log_line("播放结束：位置已固定在最后一点，不会退回真实坐标")
        self.btn_start.configure(state="normal")
        self.btn_stop.configure(state="normal")

    def _run_flow(self, laps, speed):
        self.log_line("正在准备开发者镜像（首次会自动下载，可能需要几分钟）…")
        rc, out = run_cmd(["mounter", "auto-mount"], timeout=420)
        tail = [l for l in out.strip().splitlines() if l.strip()][-3:]
        for line in tail:
            self.log_line("  " + line)
        if rc != 0:
            self.log_line("镜像挂载失败（若提示已挂载可忽略）：%s" % out.strip()[:200])

        rows, lap_len, total_t = gen_gpx.build(laps, speed)
        gpx_path = os.path.join(HERE, "_current.gpx")
        gen_gpx.write_gpx(gpx_path, rows)
        self.total_seconds = total_t
        self.log_line("路线已生成：%d 圈 / %.0f m / %d 点，预计 %d 分 %02d 秒"
                      % (laps, lap_len * laps, len(rows), total_t // 60, total_t % 60))

        self.started_at = time.time()
        self.log_line("开始推送定位…")
        try:
            self.player = subprocess.Popen(
                [PY, "-m", "pymobiledevice3"] + self._sim_base() + ["play", gpx_path, "120"],
                stdin=subprocess.PIPE,   # 关键：保持打开，GPX 放完后进程停在最后一点，不会退回真实定位
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                encoding="utf-8", errors="replace", creationflags=CREATE_NO_WINDOW,
            )
            for line in self.player.stdout:
                line = line.strip()
                if not line:
                    continue
                m = re.search(r"set location to ([\-\d.]+)\s+([\-\d.]+)", line)
                if m:
                    self.current_pos = (float(m.group(1)), float(m.group(2)))
                    continue  # 坐标刷屏不往日志里灌
                self.log_line("  " + line)
            self.player.wait()
        except Exception as e:  # noqa: BLE001
            self.log_line("启动失败：%s" % e)
        finally:
            self.running = False
            self.player = None
            self._hold_current()

    def _tick(self):
        if self.running and self.started_at:
            elapsed = time.time() - self.started_at
            total = max(self.total_seconds, 1)
            self.bar["value"] = min(100, elapsed / total * 100)
            self.time_label.configure(text="%02d:%02d / %02d:%02d"
                                      % (elapsed // 60, elapsed % 60, total // 60, total % 60))
        self.after(500, self._tick)

    def stop(self):
        """停止推送，但把位置固定在最后一点——绝不能让手机退回真实坐标。"""
        self.log_line("停止推送，切换为「固定位置」…")
        if self.player:
            try:
                self.player.terminate()
            except Exception:
                pass
            self.player = None
        self.running = False
        self._hold_current()
        self.btn_stop.configure(state="disabled")
        self.btn_start.configure(state="normal")

    def _hold_current(self):
        """起一个只 set 固定坐标的会话，手机就停在最后位置，不会跳回真实定位。"""
        if not self.current_pos:
            return
        self._kill_holder()
        try:
            self.holder = subprocess.Popen(
                [PY, "-m", "pymobiledevice3"] + self._sim_base()
                + ["set", str(self.current_pos[0]), str(self.current_pos[1])],
                stdin=subprocess.PIPE,          # 保持打开，否则命令立刻返回、会话失效
                stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT,
                creationflags=CREATE_NO_WINDOW,
            )
            self.log_line("已固定位置：%.6f, %.6f（真实坐标不会暴露）" % self.current_pos)
        except Exception as e:  # noqa: BLE001
            self.log_line("固定位置失败：%s" % e)

    def _kill_holder(self):
        if self.holder:
            try:
                self.holder.terminate()
            except Exception:
                pass
            self.holder = None

    def clear_location(self):
        def work():
            self._kill_holder()
            if self.player:
                try:
                    self.player.terminate()
                except Exception:
                    pass
                self.player = None
            self.current_pos = None
            rc, out = run_cmd(self._sim_base() + ["clear"], timeout=30)
            self.log_line("清除定位：%s" % ("已恢复真实定位" if rc == 0 else out.strip()[:150]))
        threading.Thread(target=work, daemon=True).start()

    def on_close(self):
        for p in (self.player, self.holder):
            if p:
                try:
                    p.terminate()
                except Exception:
                    pass
        self.destroy()


_MUTEX = None


def _single_instance():
    """只允许一个实例；重复启动时提示而不是默默开第二个窗口。"""
    global _MUTEX
    try:
        import ctypes
        _MUTEX = ctypes.windll.kernel32.CreateMutexW(None, False, "Local\\dsh_ios_run_sim")
        if ctypes.windll.kernel32.GetLastError() == 183:   # ERROR_ALREADY_EXISTS
            ctypes.windll.user32.MessageBoxW(
                0,
                "程序已经在运行了。\n\n如果没看到窗口，请按 Alt+Tab，或看任务栏。",
                "iOS 校园跑模拟器",
                0x40)
            return False
    except Exception:  # noqa: BLE001
        pass
    return True


if __name__ == "__main__":
    if _single_instance():
        App().mainloop()
