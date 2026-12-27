#!/usr/bin/env python3
"""Animated truecolor ASCII assistant header for the dual-model Antigravity chat widget.
Cross-platform: Linux, macOS (Apple Silicon & Intel), and Windows."""

import getpass
import json
import math
import os
import platform
import random
import re
import shutil
import signal
import subprocess
import sys
import time
from datetime import datetime

OS_NAME = platform.system()
IS_MAC = OS_NAME == "Darwin"
IS_WIN = OS_NAME == "Windows"

# Ensure UTF-8 box/rain glyphs work on Windows consoles and enable VT100 truecolor
if hasattr(sys.stdout, "reconfigure"):
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass

if IS_WIN:
    try:
        import ctypes
        kernel32 = ctypes.windll.kernel32
        handle = kernel32.GetStdHandle(-11)  # STD_OUTPUT_HANDLE
        mode = ctypes.c_uint32()
        if kernel32.GetConsoleMode(handle, ctypes.byref(mode)):
            kernel32.SetConsoleMode(handle, mode.value | 0x0004)  # ENABLE_VIRTUAL_TERMINAL_PROCESSING
    except Exception:
        pass

RESET = "\033[0m"
BG_BLACK = "\033[48;2;0;0;0m"
HIDE_CURSOR = "\033[?25l"
SHOW_CURSOR = "\033[?25h"
ALT_ON = "\033[?1049h"
ALT_OFF = "\033[?1049l"
CLEAR = "\033[2J\033[H"


def fg(r, g, b):
    return f"\033[38;2;{r};{g};{b}m"


def goto(row, col=1):
    return f"\033[{row};{col}H"


C_CYAN = fg(0, 238, 255)
C_CYAN_DIM = fg(0, 108, 130)
C_CYAN_SOFT = fg(145, 248, 255)
C_MAGENTA = fg(255, 58, 168)
C_GREEN = fg(0, 255, 130)
C_WHITE = fg(235, 253, 255)
C_SLATE = fg(98, 132, 140)
C_RAIN = fg(16, 76, 94)
C_RAIN_BRIGHT = fg(85, 222, 245)

BAR_CHARS = " ▁▂▃▄▅▆▇█"
CONFIG_DIR = os.path.expanduser("~/.config/agy-assistant")
PORTRAIT_GEMINI_PATH = os.path.join(CONFIG_DIR, "portrait.json")
PORTRAIT_AGY_PATH = os.path.join(CONFIG_DIR, "portrait-agy.json")
MODE_PATH = os.path.join(CONFIG_DIR, "mode")
ANIM_STATE_PATH = os.path.join(CONFIG_DIR, "anim_state")
LAST_ACTIVITY_PATH = os.path.join(CONFIG_DIR, "last_activity")
ANIM_PID_PATH = os.path.join(CONFIG_DIR, "anim.pid")
IDLE_FREEZE_SECONDS = 15 * 60  # 15 minutes of inactivity auto-freezes portrait
running = True
wake_requested = False


def _stop(_sig, _frame):
    global running
    running = False


def _wake(_sig, _frame):
    global wake_requested
    wake_requested = True


def read_anim_state():
    try:
        with open(ANIM_STATE_PATH, "r", encoding="utf-8") as f:
            st = f.read().strip().lower()
        if st in ("on", "still", "idle"):
            return st
    except Exception:
        pass
    return "on"


def write_anim_state(state):
    try:
        os.makedirs(CONFIG_DIR, exist_ok=True)
        with open(ANIM_STATE_PATH, "w", encoding="utf-8") as f:
            f.write(state + "\n")
    except Exception:
        pass


def read_last_activity():
    try:
        with open(LAST_ACTIVITY_PATH, "r", encoding="utf-8") as f:
            return float(f.read().strip())
    except Exception:
        return time.time()


def write_last_activity(ts=None):
    try:
        os.makedirs(CONFIG_DIR, exist_ok=True)
        with open(LAST_ACTIVITY_PATH, "w", encoding="utf-8") as f:
            f.write(f"{int(ts if ts is not None else time.time())}\n")
    except Exception:
        pass


def write_pid():
    try:
        os.makedirs(CONFIG_DIR, exist_ok=True)
        with open(ANIM_PID_PATH, "w", encoding="utf-8") as f:
            f.write(f"{os.getpid()}\n")
    except Exception:
        pass


def load_portrait(path):
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
    return data["cols"], data["rows"], data["grid"]


def read_mode():
    try:
        with open(MODE_PATH, "r", encoding="utf-8") as f:
            mode = f.read().strip().lower()
        if mode in ("agy", "gemini"):
            return mode
    except Exception:
        pass
    return "agy"


def get_node_label():
    user = getpass.getuser()
    host = platform.node().split(".")[0] or "host"
    if IS_MAC:
        try:
            chip = subprocess.check_output(
                ["sysctl", "-n", "machdep.cpu.brand_string"],
                stderr=subprocess.DEVNULL,
                text=True,
                timeout=1,
            ).strip().replace("Apple ", "").upper() or "MACOS"
        except Exception:
            chip = "MACOS"
        return f"{user}@{host}  {C_SLATE}[{chip}]"
    if IS_WIN:
        return f"{user}@{host}  {C_SLATE}[WINDOWS]"
    session_tag = "WAYLAND" if os.environ.get("WAYLAND_DISPLAY") else ("X11" if os.environ.get("DISPLAY") else "LINUX")
    return f"{user}@{host}  {C_SLATE}[{session_tag}]"


def read_cpu_times():
    if IS_WIN:
        try:
            import ctypes

            class FILETIME(ctypes.Structure):
                _fields_ = [("low", ctypes.c_uint32), ("high", ctypes.c_uint32)]

            def ft_val(ft):
                return (ft.high << 32) | ft.low

            idle, kernel, user = FILETIME(), FILETIME(), FILETIME()
            if ctypes.windll.kernel32.GetSystemTimes(
                ctypes.byref(idle), ctypes.byref(kernel), ctypes.byref(user)
            ):
                k, u, i = ft_val(kernel), ft_val(user), ft_val(idle)
                return k + u, i
        except Exception:
            pass
        return 0, 0
    try:
        with open("/proc/stat", "r", encoding="utf-8") as f:
            parts = f.readline().split()[1:]
        vals = [int(x) for x in parts[:8]]
        idle = vals[3] + (vals[4] if len(vals) > 4 else 0)
        return sum(vals), idle
    except Exception:
        return 0, 0


def read_mac_cpu_pct():
    try:
        out = subprocess.check_output(
            ["ps", "-A", "-o", "%cpu"],
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=1.5,
        )
        total = 0.0
        for line in out.splitlines()[1:]:
            line = line.strip()
            if line:
                try:
                    total += float(line)
                except ValueError:
                    pass
        cores = os.cpu_count() or 1
        return max(0, min(100, int(round(total / cores))))
    except Exception:
        return 0


def read_mem_text():
    if IS_MAC:
        try:
            total_bytes = int(
                subprocess.check_output(
                    ["sysctl", "-n", "hw.memsize"],
                    stderr=subprocess.DEVNULL,
                    text=True,
                    timeout=1,
                ).strip()
            )
            vm = subprocess.check_output(
                ["vm_stat"], stderr=subprocess.DEVNULL, text=True, timeout=1
            )
            ps_match = re.search(r"page size of (\d+) bytes", vm)
            page_size = int(ps_match.group(1)) if ps_match else 16384
            pages = {}
            for line in vm.splitlines():
                m = re.match(r"([^:]+):\s+(\d+)\.", line)
                if m:
                    pages[m.group(1).strip()] = int(m.group(2))
            used_pages = (
                pages.get("Pages active", 0)
                + pages.get("Pages wired down", 0)
                + pages.get("Pages occupied by compressor", 0)
            )
            used_bytes = used_pages * page_size
            pct = int(round(used_bytes * 100 / max(1, total_bytes)))
            return f"{used_bytes / 1073741824:.1f} / {total_bytes / 1073741824:.1f} GiB ({pct}%)"
        except Exception:
            return "n/a"
    if IS_WIN:
        try:
            import ctypes

            class MEMORYSTATUSEX(ctypes.Structure):
                _fields_ = [
                    ("dwLength", ctypes.c_uint32),
                    ("dwMemoryLoad", ctypes.c_uint32),
                    ("ullTotalPhys", ctypes.c_uint64),
                    ("ullAvailPhys", ctypes.c_uint64),
                    ("ullTotalPageFile", ctypes.c_uint64),
                    ("ullAvailPageFile", ctypes.c_uint64),
                    ("ullTotalVirtual", ctypes.c_uint64),
                    ("ullAvailVirtual", ctypes.c_uint64),
                    ("ullAvailExtendedVirtual", ctypes.c_uint64),
                ]

            stat = MEMORYSTATUSEX()
            stat.dwLength = ctypes.sizeof(MEMORYSTATUSEX)
            if ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(stat)):
                total = stat.ullTotalPhys
                used = total - stat.ullAvailPhys
                return f"{used / 1073741824:.1f} / {total / 1073741824:.1f} GiB ({stat.dwMemoryLoad}%)"
        except Exception:
            pass
        return "n/a"
    try:
        info = {}
        with open("/proc/meminfo", "r", encoding="utf-8") as f:
            for line in f:
                k, v = line.split(":", 1)
                info[k] = int(v.strip().split()[0])
        total = info.get("MemTotal", 1)
        avail = info.get("MemAvailable", 0)
        used = total - avail
        pct = int(round(used * 100 / total))
        return f"{used / 1048576:.1f} / {total / 1048576:.1f} GiB ({pct}%)"
    except Exception:
        return "n/a"


def build_rain_drops(rows, cols, count=11):
    rng = random.Random(2049)
    return [
        [rng.randrange(0, cols), rng.uniform(0, rows), rng.uniform(0.28, 0.72)]
        for _ in range(count)
    ]


def step_rain(drops, rows, cols):
    grid = [[0] * cols for _ in range(rows)]
    for d in drops:
        x, y, speed = d
        d[1] = (y + speed) % (rows + 3)
        head = int(d[1])
        if 0 <= head < rows:
            grid[head][x] = 2
        tail = head - 1
        if 0 <= tail < rows:
            grid[tail][x] = 1
    return grid


def clamp8(v):
    if v < 0:
        return 0
    if v > 255:
        return 255
    return int(v)


def render_portrait_line(row_data, row_idx, p_rows, p_cols, tick, glitch_rows, rain_grid, mode="agy"):
    out = []
    last_col = None
    scan_pos = (tick * 0.65) % (p_rows + 8)
    dist = abs(row_idx - scan_pos)
    scan_boost = max(0.0, 1.0 - dist / 2.2) * 0.38
    pulse = 1.0
    is_glitch = row_idx in glitch_rows
    shift = glitch_rows[row_idx] if is_glitch else 0

    for col in range(p_cols):
        src_col = col - shift
        if 0 <= src_col < p_cols:
            ch, r, g, b = row_data[src_col]
        else:
            ch, r, g, b = " ", 0, 0, 0

        if ch == " ":
            rv = rain_grid[row_idx][col]
            if rv == 2:
                if last_col != "RB":
                    out.append(C_RAIN_BRIGHT)
                    last_col = "RB"
                out.append("│")
            elif rv == 1:
                if last_col != "R":
                    out.append(C_RAIN)
                    last_col = "R"
                out.append("┊")
            else:
                out.append(" ")
            continue

        if is_glitch:
            if mode == "agy":
                if col % 2 == 0:
                    rr, gg, bb = clamp8(r + 120), clamp8(g * 0.45), clamp8(b * 0.6 + 20)
                else:
                    rr, gg, bb = clamp8(r * 0.65 + 60), clamp8(g + 25), clamp8(b + 35)
            else:
                if col % 2 == 0:
                    rr, gg, bb = clamp8(r + 120), clamp8(g * 0.5), clamp8(b + 80)
                else:
                    rr, gg, bb = clamp8(r * 0.3), clamp8(g + 90), clamp8(b + 100)
            glyph = ch
        else:
            mult = pulse + scan_boost
            if mode == "agy":
                rr = clamp8(r * mult + (42 if scan_boost > 0.15 else 0))
                gg = clamp8(g * mult + (16 if scan_boost > 0.15 else 0))
                bb = clamp8(b * mult + (18 if scan_boost > 0.15 else 0))
            else:
                rr = clamp8(r * mult + (18 if scan_boost > 0.15 else 0))
                gg = clamp8(g * mult + (32 if scan_boost > 0.15 else 0))
                bb = clamp8(b * mult + (42 if scan_boost > 0.15 else 0))
            if ch in "#%@" and (tick + col + row_idx) % 23 == 0:
                rr, gg, bb = clamp8(rr + 50), clamp8(gg + 50), clamp8(bb + 50)
                glyph = "*"
            else:
                glyph = ch
        # Quantize slightly to 4-step buckets so adjacent characters reuse ANSI codes (cuts PTY bytes ~70%)
        key = (rr & 0xFC, gg & 0xFC, bb & 0xFC)
        if last_col != key:
            out.append(f"\033[38;2;{key[0]};{key[1]};{key[2]}m")
            last_col = key
        out.append(glyph)
    return "".join(out)


def render_still_portrait_line(row_data, row_idx, p_cols, mode="agy"):
    """Crisp, serene still portrait with clean high-contrast lighting and subtle static starlight."""
    out = []
    last_col = None
    # Subtle curated static starlight dots in background corners so the still feels atmospheric & complete
    STATIC_STARS = {(4, 2), (33, 3), (3, 13), (35, 11), (31, 1)}
    for col in range(p_cols):
        ch, r, g, b = row_data[col]
        if ch == " ":
            if (col, row_idx) in STATIC_STARS:
                if last_col != "STAR":
                    out.append(C_CYAN_DIM)
                    last_col = "STAR"
                out.append("·")
            else:
                out.append(" ")
            continue
        # Harmonious lifted still tone (no scanline band, no glitch jitter)
        if mode == "agy":
            rr = clamp8(r * 1.06 + 8)
            gg = clamp8(g * 1.04 + 4)
            bb = clamp8(b * 1.05 + 5)
        else:
            rr = clamp8(r * 1.04 + 4)
            gg = clamp8(g * 1.06 + 8)
            bb = clamp8(b * 1.08 + 10)
        key = (rr & 0xFC, gg & 0xFC, bb & 0xFC)
        if last_col != key:
            out.append(f"\033[38;2;{key[0]};{key[1]};{key[2]}m")
            last_col = key
        out.append(ch)
    return "".join(out)


def render_hud_lines(width, height, tick, cpu_pct, mem_text, now_str, date_str, node_label, mode="agy", is_still=False):
    rule = f"{C_CYAN_DIM}" + ("─" * max(0, min(width - 2, 58)))
    title = "GEMINI" if mode == "gemini" else "ANTIGRAVITY"
    if is_still:
        status_line = f"{C_CYAN}◈ STILL   {C_SLATE}|  {C_CYAN_SOFT}GHOST IN THE SHELL{RESET}{BG_BLACK}"
    else:
        pulse = "●" if (tick // 5) % 2 == 0 else "○"
        status_line = f"{C_GREEN}{pulse} ONLINE  {C_SLATE}|  {C_CYAN_SOFT}GHOST IN THE SHELL{RESET}{BG_BLACK}"

    lines = [
        "",
        "",
        f"{C_CYAN}{title} {C_MAGENTA}// {C_WHITE}ASSISTANT{RESET}{BG_BLACK}",
        status_line,
        rule,
        f"{C_CYAN_DIM}TIME   {C_WHITE}{now_str}  {C_SLATE}//  {C_CYAN_SOFT}{date_str}",
        f"{C_CYAN_DIM}NODE   {C_GREEN}{node_label}",
        f"{C_CYAN_DIM}CPU    {C_CYAN_SOFT}{cpu_pct:2d}%   {C_CYAN_DIM}MEM  {C_GREEN}{mem_text}",
        rule,
        "",
        f"{C_MAGENTA}>> {C_CYAN_SOFT}Ready when you are.{RESET}{BG_BLACK}",
        "",
        "",
        "",
        "",
        "",
    ]
    while len(lines) < height:
        lines.append("")
    return lines[:height]


def is_on_battery_mac():
    if not IS_MAC:
        return False
    try:
        out = subprocess.check_output(["pmset", "-g", "ps"], stderr=subprocess.DEVNULL, text=True, timeout=1)
        return "Battery Power" in out
    except Exception:
        return False


def is_display_asleep_mac():
    if not IS_MAC:
        return False
    try:
        out = subprocess.check_output(
            ["ioreg", "-r", "-d", "1", "-n", "IODisplayWrangler"],
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=1,
        )
        # CurrentPowerState < 4 means display is dimmed/asleep
        m = re.search(r'"CurrentPowerState"\s*=\s*(\d+)', out)
        return bool(m and int(m.group(1)) < 4)
    except Exception:
        return False


def sleep_interruptible(seconds):
    """Sleep in small chunks that exit immediately when SIGUSR1 or SIGTERM arrives."""
    global wake_requested
    deadline = time.monotonic() + seconds
    while running and not wake_requested:
        rem = deadline - time.monotonic()
        if rem <= 0:
            break
        time.sleep(min(0.15, rem))


def main():
    global wake_requested
    signal.signal(signal.SIGINT, _stop)
    if hasattr(signal, "SIGTERM"):
        signal.signal(signal.SIGTERM, _stop)
    if hasattr(signal, "SIGUSR1"):
        signal.signal(signal.SIGUSR1, _wake)

    write_pid()
    if not os.path.exists(ANIM_STATE_PATH):
        write_anim_state("on")
    if not os.path.exists(LAST_ACTIVITY_PATH):
        write_last_activity()

    p_gemini = load_portrait(PORTRAIT_GEMINI_PATH)
    p_agy = load_portrait(PORTRAIT_AGY_PATH) if os.path.exists(PORTRAIT_AGY_PATH) else p_gemini
    portraits = {"gemini": p_gemini, "agy": p_agy}
    mode = read_mode()
    p_cols, p_rows, p_grid = portraits[mode]
    drops = build_rain_drops(p_rows, p_cols, count=11)
    node_label = get_node_label()

    sys.stdout.write(ALT_ON + HIDE_CURSOR + BG_BLACK + CLEAR)
    sys.stdout.flush()

    prev_total, prev_idle = read_cpu_times()
    cpu_pct = read_mac_cpu_pct() if IS_MAC else 0
    mem_text = read_mem_text()
    tick = 0
    next_glitch = random.randint(20, 45)
    active_glitch = {}
    glitch_end = -1
    last_stat = time.monotonic()
    last_power_check = 0.0
    on_battery = is_on_battery_mac()
    display_asleep = False
    prev_size = (0, 0)
    prev_rows_rendered = {}

    try:
        while running:
            wake_requested = False
            now = time.monotonic()

            # Check power state & display sleep every 10s
            if now - last_power_check >= 10.0:
                on_battery = is_on_battery_mac()
                display_asleep = is_display_asleep_mac()
                last_power_check = now

            if display_asleep:
                sleep_interruptible(2.0)
                continue

            # Determine animation state + 15-minute inactivity auto-freeze
            anim_state = read_anim_state()
            if anim_state == "on":
                idle_elapsed = time.time() - read_last_activity()
                if idle_elapsed >= IDLE_FREEZE_SECONDS:
                    anim_state = "idle"
                    write_anim_state("idle")

            is_still = anim_state in ("still", "idle")

            term = shutil.get_terminal_size((106, 18))
            cols, rows = term.columns, term.lines
            if (cols, rows) != prev_size:
                prev_size = (cols, rows)
                prev_rows_rendered.clear()
                sys.stdout.write(BG_BLACK + CLEAR)

            # Refresh CPU / MEM every 5s when live, or every 30s when still
            stat_interval = 30.0 if is_still else 5.0
            if now - last_stat >= stat_interval:
                if IS_MAC:
                    cpu_pct = read_mac_cpu_pct()
                else:
                    cur_total, cur_idle = read_cpu_times()
                    dt = cur_total - prev_total
                    di = cur_idle - prev_idle
                    if dt > 0:
                        cpu_pct = max(0, min(100, int(round((dt - di) * 100 / dt))))
                    prev_total, prev_idle = cur_total, cur_idle
                mem_text = read_mem_text()
                last_stat = now

            dt_now = datetime.now()
            # In still mode show HH:MM (updates once per minute -> near-zero PTY traffic & 0% CPU)
            now_str = dt_now.strftime("%H:%M") if is_still else dt_now.strftime("%H:%M:%S")
            date_str = dt_now.strftime("%Y-%m-%d")

            mode = read_mode()
            p_cols, p_rows, p_grid = portraits[mode]
            hud_width = max(10, cols - p_cols - 3)
            hud = render_hud_lines(
                hud_width, p_rows, tick, cpu_pct, mem_text, now_str, date_str, node_label, mode=mode, is_still=is_still
            )

            if not is_still:
                if tick == next_glitch:
                    base = random.randrange(2, p_rows - 3)
                    shift = random.choice([-1, 1])
                    active_glitch = {base: shift, base + 1: -shift}
                    glitch_end = tick + 1
                    next_glitch = tick + random.randint(25, 55)
                elif tick >= glitch_end:
                    active_glitch = {}
                rain_grid = step_rain(drops, p_rows, p_cols)
            else:
                active_glitch = {}
                rain_grid = None

            # Diff-only rendering: emit only lines whose rendered content changed!
            buf = []
            pad_top = 1 if rows >= p_rows + 1 else 0
            max_p = min(p_rows, max(0, rows - pad_top))
            for r in range(max_p):
                if is_still:
                    p_line = render_still_portrait_line(p_grid[r], r, p_cols, mode=mode)
                else:
                    p_line = render_portrait_line(p_grid[r], r, p_rows, p_cols, tick, active_glitch, rain_grid, mode=mode)
                h_line = hud[r] if cols >= p_cols + 18 else ""
                sep = "  " if cols >= p_cols + 18 else ""
                full_line = p_line + sep + h_line
                if prev_rows_rendered.get(r) != full_line:
                    prev_rows_rendered[r] = full_line
                    buf.append(goto(pad_top + r + 1, 1) + BG_BLACK + full_line + BG_BLACK + "\033[K")

            if buf:
                sys.stdout.write("".join(buf) + RESET)
                sys.stdout.flush()

            if is_still:
                # Zero-CPU idle wait; wakes immediately on SIGUSR1 (click portrait or typing!)
                sleep_interruptible(2.0)
            else:
                tick += 1
                sleep_interruptible(0.55 if on_battery else 0.28)
    finally:
        sys.stdout.write(RESET + SHOW_CURSOR + ALT_OFF)
        sys.stdout.flush()


if __name__ == "__main__":
    main()
