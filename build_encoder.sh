#!/bin/bash
set -e
export MACOSX_DEPLOYMENT_TARGET="11.0"

echo "=================================================="
echo "   🚀 Building Standalone MediaEngine        "
echo "=================================================="

# Define Path to Custom Icon
ICON_SRC="$HOME/Desktop/Personal/CRF Encode.png"

# 1. Detect Python with Tkinter
PYTHON_EXEC=""
for candidate in python3.12 python3.11 python3.13 python3 /opt/homebrew/bin/python3 /usr/local/bin/python3; do
    if command -v "$candidate" >/dev/null 2>&1; then
        if "$candidate" -c "import tkinter" >/dev/null 2>&1; then
            PYTHON_EXEC="$(command -v "$candidate")"
            echo "✔ Found compatible Python: $PYTHON_EXEC"
            break
        fi
    fi
done

if [ -z "$PYTHON_EXEC" ]; then
    echo "❌ ERROR: No Python with Tkinter found. Run: brew install python-tk"
    exit 1
fi

WORKDIR="$HOME/Desktop/EncoderBuild"
VENV_DIR="/tmp/encoder_build_venv"
BIN_CACHE="$HOME/Desktop/static_bin"

rm -rf "$WORKDIR" "$VENV_DIR"
mkdir -p "$WORKDIR" "$BIN_CACHE"
cd "$WORKDIR"

# 2. Acquire True Static FFmpeg & FFprobe Binaries
echo "📦 Checking standalone FFmpeg/FFprobe binaries..."
ARCH=$(uname -m)

if [ ! -f "$BIN_CACHE/ffmpeg" ] || [ ! -f "$BIN_CACHE/ffprobe" ]; then
    echo "⬇️ Downloading standalone static FFmpeg binaries with VideoToolbox for $ARCH..."
    if [ "$ARCH" = "arm64" ]; then
        URL_FFMPEG="https://ffmpeg.martin-riedl.de/redirect/latest/macos/arm64/release/ffmpeg.zip"
        URL_FFPROBE="https://ffmpeg.martin-riedl.de/redirect/latest/macos/arm64/release/ffprobe.zip"
    else
        URL_FFMPEG="https://ffmpeg.martin-riedl.de/redirect/latest/macos/amd64/release/ffmpeg.zip"
        URL_FFPROBE="https://ffmpeg.martin-riedl.de/redirect/latest/macos/amd64/release/ffprobe.zip"
    fi
    (curl -L -f -o /tmp/ffmpeg.zip "$URL_FFMPEG" && unzip -o /tmp/ffmpeg.zip -d "$BIN_CACHE/" && rm -f /tmp/ffmpeg.zip) || true
    (curl -L -f -o /tmp/ffprobe.zip "$URL_FFPROBE" && unzip -o /tmp/ffprobe.zip -d "$BIN_CACHE/" && rm -f /tmp/ffprobe.zip) || true
    if [ "$ARCH" != "arm64" ] && { [ ! -f "$BIN_CACHE/ffmpeg" ] || [ ! -f "$BIN_CACHE/ffprobe" ]; }; then
        echo "⬇️ Falling back to GitHub & static release mirrors for Intel..."
        (curl -L -f -o /tmp/ffmpeg.zip "https://ffmpeg.martin-riedl.de/redirect/latest/macos/amd64/snapshot/ffmpeg.zip" && unzip -o /tmp/ffmpeg.zip -d "$BIN_CACHE/" && rm -f /tmp/ffmpeg.zip) || true
        (curl -L -f -o /tmp/ffprobe.zip "https://ffmpeg.martin-riedl.de/redirect/latest/macos/amd64/snapshot/ffprobe.zip" && unzip -o /tmp/ffprobe.zip -d "$BIN_CACHE/" && rm -f /tmp/ffprobe.zip) || true
        if [ ! -f "$BIN_CACHE/ffmpeg" ] || [ ! -f "$BIN_CACHE/ffprobe" ]; then
            (curl -L -f -o /tmp/ffmpeg.gz "https://github.com/eugeneware/ffmpeg-static/releases/download/b6.1.1/ffmpeg-darwin-x64.gz" && gzip -d -c /tmp/ffmpeg.gz > "$BIN_CACHE/ffmpeg" && rm -f /tmp/ffmpeg.gz) || true
            (curl -L -f -o /tmp/ffprobe.gz "https://github.com/eugeneware/ffmpeg-static/releases/download/b6.1.1/ffprobe-darwin-x64.gz" && gzip -d -c /tmp/ffprobe.gz > "$BIN_CACHE/ffprobe" && rm -f /tmp/ffprobe.gz) || true
        fi
        if [ ! -f "$BIN_CACHE/ffmpeg" ] || [ ! -f "$BIN_CACHE/ffprobe" ]; then
            (curl -L -f -o /tmp/ffmpeg.zip "https://www.osxexperts.net/ffmpeg80intel.zip" && unzip -o /tmp/ffmpeg.zip -d "$BIN_CACHE/" && rm -f /tmp/ffmpeg.zip) || true
            (curl -L -f -o /tmp/ffprobe.zip "https://www.osxexperts.net/ffprobe80intel.zip" && unzip -o /tmp/ffprobe.zip -d "$BIN_CACHE/" && rm -f /tmp/ffprobe.zip) || true
        fi
    fi
    find "$BIN_CACHE" -mindepth 2 -type f -name "ffmpeg" -exec mv -f {} "$BIN_CACHE/ffmpeg" \; 2>/dev/null || true
    find "$BIN_CACHE" -mindepth 2 -type f -name "ffprobe" -exec mv -f {} "$BIN_CACHE/ffprobe" \; 2>/dev/null || true
    if [ ! -f "$BIN_CACHE/ffmpeg" ] || [ ! -f "$BIN_CACHE/ffprobe" ]; then
        echo "❌ ERROR: Failed to download static FFmpeg/FFprobe binaries from CDN."
        exit 1
    fi
    chmod +x "$BIN_CACHE/ffmpeg" "$BIN_CACHE/ffprobe" 2>/dev/null || true
fi

# 3. Setup Virtualenv & Build Dependencies
echo "📦 Setting up virtual build environment..."
"$PYTHON_EXEC" -m venv "$VENV_DIR"
"$VENV_DIR/bin/pip" install --upgrade pip --quiet
if [ "$ARCH" = "arm64" ]; then
    "$VENV_DIR/bin/pip" install pyinstaller customtkinter tkinterdnd2-universal pillow --quiet || \
    "$VENV_DIR/bin/pip" install pyinstaller customtkinter tkinterdnd2 pillow --quiet
else
    "$VENV_DIR/bin/pip" install pyinstaller customtkinter tkinterdnd2 pillow --quiet || \
    "$VENV_DIR/bin/pip" install pyinstaller customtkinter tkinterdnd2-universal pillow --quiet
fi

# PyInstaller hook for tkinterdnd2
cat << 'HOOKEOF' > hook-tkinterdnd2.py
from PyInstaller.utils.hooks import collect_data_files, collect_dynamic_libs
datas = collect_data_files('tkinterdnd2')
binaries = collect_dynamic_libs('tkinterdnd2')
HOOKEOF

# 4. Write Python Code
cat << 'PYEOF' > video_encoder_gui.py
import os
import sys
import re
import json
import math
import struct
import urllib.parse
import unicodedata
import errno
import shutil
import signal
import subprocess
import threading
import queue
from collections import deque
import time
import atexit
import traceback
import tkinter as tk
from tkinter import messagebox, filedialog, colorchooser, font as tkfont
import customtkinter as ctk
import webbrowser
try:
    from PIL import Image, ImageTk
    HAS_PIL = True
except ImportError:
    HAS_PIL = False

_GLOBAL_APP_INSTANCE = None

def safe_killpg(proc_or_pid, *sigs):
    if not proc_or_pid:
        return
    if not sigs:
        sigs = (signal.SIGKILL,)
    try:
        pid = proc_or_pid.pid if hasattr(proc_or_pid, "pid") else int(proc_or_pid)
        my_pgrp = os.getpgrp()
        try:
            pgid = os.getpgid(pid)
            if pgid == my_pgrp or pgid <= 1:
                # Same process group: kill ONLY the single child PID, never the group!
                for sig in sigs:
                    os.kill(pid, sig)
            else:
                for sig in sigs:
                    os.killpg(pgid, sig)
        except (ProcessLookupError, OSError):
            for sig in sigs:
                os.kill(pid, sig)
    except Exception:
        pass

def cleanup_system_ffmpeg(force_all=False):
    """Aggressively clean up orphaned or stuck ffmpeg/ffprobe processes belonging to MediaEngine."""
    try:
        my_pid = os.getpid()
        res = subprocess.run(["ps", "-axww", "-o", "pid,ppid,command"], capture_output=True, text=True, errors="replace")
        if res.returncode == 0:
            for line in res.stdout.strip().splitlines()[1:]:
                parts = line.strip().split(None, 2)
                if len(parts) >= 3:
                    pid_s, ppid_s, cmd_line = parts[0], parts[1], parts[2]
                    cmd_lower = cmd_line.lower()
                    if "ffmpeg" not in cmd_lower and "ffprobe" not in cmd_lower:
                        continue
                    try:
                        pid = int(pid_s)
                        ppid = int(ppid_s)
                    except ValueError:
                        continue
                    if pid == my_pid:
                        continue
                    cmd_str = parts[2].lower()
                    is_child = (ppid == my_pid)
                    is_app_binary = ("mediaengine.app" in cmd_str or "encoderbuild" in cmd_str)
                    is_match = is_child or is_app_binary
                    if is_match:
                        parent_dead = (ppid == 1)
                        if not parent_dead and not is_child:
                            try:
                                os.kill(ppid, 0)
                            except OSError:
                                parent_dead = True
                        if is_child or parent_dead or (force_all and is_app_binary):
                            safe_killpg(pid, signal.SIGCONT, signal.SIGKILL)
    except Exception:
        pass

# cleanup_system_ffmpeg deferred to preflight_check to eliminate launch lag

# Neutralize default CTk wheel bindings to prevent interference with kinetic physics
try:
    import customtkinter.windows.widgets.ctk_scrollable_frame as ctk_sf
    import customtkinter.windows.widgets.ctk_textbox as ctk_tb
    import customtkinter.windows.widgets.ctk_slider as ctk_sl

    ctk_sf.CTkScrollableFrame._set_mouse_wheel_for_children = lambda self, widget, enable=True: None
    ctk_sf.CTkScrollableFrame._enable_mouse_wheel_for_children = lambda self, widget: None
    ctk_sf.CTkScrollableFrame._mouse_wheel_all = lambda self, event: None
    ctk_sf.CTkScrollableFrame._mouse_wheel_windows = lambda self, event: None
    ctk_sf.CTkScrollableFrame._mouse_wheel_linux = lambda self, event: None
    ctk_tb.CTkTextbox._mouse_wheel_all = lambda self, event: None
    for _m in ("_set_mouse_wheel", "_enable_mouse_wheel", "_mouse_wheel", "_mouse_wheel_all", "_mouse_wheel_windows", "_mouse_wheel_linux", "_on_mouse_wheel", "scrolled", "_scrolled"):
        if hasattr(ctk_sl.CTkSlider, _m):
            setattr(ctk_sl.CTkSlider, _m, lambda self, *args, **kwargs: None)
except Exception:
    pass

if getattr(sys, 'frozen', False):
    base_dir = getattr(sys, '_MEIPASS', os.path.dirname(sys.executable))
    parent_dir = os.path.dirname(base_dir)
    for sub in [
        os.path.join(base_dir, "_internal", "tkinterdnd2", "tkdnd"),
        os.path.join(base_dir, "_internal", "tkdnd"),
        os.path.join(base_dir, "tkinterdnd2", "tkdnd"),
        os.path.join(base_dir, "tkdnd"),
        os.path.join(parent_dir, "Resources", "tkdnd"),
        os.path.join(parent_dir, "Resources", "tkinterdnd2", "tkdnd"),
        os.path.join(parent_dir, "Frameworks", "tkinterdnd2", "tkdnd"),
    ]:
        if os.path.isdir(sub):
            os.environ["TKDND_LIBRARY"] = sub
            break

try:
    from tkinterdnd2 import TkinterDnD, DND_FILES
    HAS_TKDND = True
except ImportError:
    HAS_TKDND = False

if getattr(sys, 'frozen', False):
    BUNDLE_DIR = os.path.dirname(sys.executable)
else:
    BUNDLE_DIR = os.path.dirname(os.path.abspath(__file__))
INTERNAL_BIN = os.path.join(BUNDLE_DIR, "bin")

os.environ["PATH"] = f"{BUNDLE_DIR}:{INTERNAL_BIN}:/opt/homebrew/bin:/usr/local/bin:/usr/bin:{os.environ.get('PATH', '')}"

def find_binary(name):
    for candidate_dir in (BUNDLE_DIR, INTERNAL_BIN):
        internal = os.path.join(candidate_dir, name)
        if os.path.exists(internal) and os.access(internal, os.X_OK):
            return internal
    found = shutil.which(name)
    if found and os.path.exists(found):
        return found
    return name

FFMPEG_BIN = find_binary("ffmpeg")
FFPROBE_BIN = find_binary("ffprobe")
SOUND_CHIME = "/System/Library/Sounds/Purr.aiff"
LOG_FILE = os.path.expanduser("~/Library/Logs/MediaEngine.log")
LOG_LOCK = threading.RLock()

def rotate_log_file():
    with LOG_LOCK:
        try:
            if os.path.exists(LOG_FILE) and os.path.getsize(LOG_FILE) > 10 * 1024 * 1024:
                backup = f"{LOG_FILE}.1"
                if os.path.exists(backup):
                    os.remove(backup)
                os.rename(LOG_FILE, backup)
        except Exception:
            pass

rotate_log_file()
USER_PRESETS_DIR = os.path.expanduser("~/Library/Application Support/MediaEngine")
USER_PRESETS_FILE = os.path.join(USER_PRESETS_DIR, "presets.json")
LAST_PRESET_FILE = os.path.join(USER_PRESETS_DIR, "last_preset.txt")
SETTINGS_STATE_FILE = os.path.join(USER_PRESETS_DIR, "settings_expanded.txt")
BATCH_STATE_FILE = os.path.join(USER_PRESETS_DIR, "batch_expanded.txt")
BATCH_HEIGHT_FILE = os.path.join(USER_PRESETS_DIR, "batch_height.txt")
LAST_OUTPUT_DIR_FILE = os.path.join(USER_PRESETS_DIR, "last_output_dir.txt")
THEME_FILE = os.path.join(USER_PRESETS_DIR, "theme_color.txt")
CONCURRENCY_FILE = os.path.join(USER_PRESETS_DIR, "concurrency.txt")
AUTO_START_FILE = os.path.join(USER_PRESETS_DIR, "auto_start.txt")
IDLE_ONLY_FILE = os.path.join(USER_PRESETS_DIR, "idle_only.txt")
IDLE_DELAY_FILE = os.path.join(USER_PRESETS_DIR, "idle_delay.txt")
TAG_SETTINGS_FILE = os.path.join(USER_PRESETS_DIR, "tag_settings.txt")
QUEUE_STATE_FILE = os.path.join(USER_PRESETS_DIR, "queue_state.json")

_CG_IDLE_FN = None
try:
    import ctypes as _ctypes
    _cg_lib = _ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    _cg_lib.CGEventSourceSecondsSinceLastEventType.argtypes = [_ctypes.c_uint32, _ctypes.c_uint32]
    _cg_lib.CGEventSourceSecondsSinceLastEventType.restype = _ctypes.c_double
    _CG_IDLE_FN = _cg_lib.CGEventSourceSecondsSinceLastEventType
except Exception:
    _CG_IDLE_FN = None

def get_system_idle_seconds():
    if _CG_IDLE_FN is not None:
        try:
            val = float(_CG_IDLE_FN(1, 0xFFFFFFFF))
            if not math.isnan(val) and val >= 0.0:
                return val
        except Exception:
            pass
    try:
        res = subprocess.run(["ioreg", "-c", "IOHIDSystem"], capture_output=True, text=True, timeout=1)
        m = re.search(r'"HIDIdleTime"\s*=\s*(\d+)', res.stdout)
        if m:
            return int(m.group(1)) / 1_000_000_000.0
    except Exception:
        pass
    return 9999.0

def get_active_pro_app_busy(cpu_threshold=35.0):
    try:
        res = subprocess.run(["ps", "-axo", "%cpu,comm"], capture_output=True, text=True, errors="replace", timeout=1)
        if res.returncode != 0:
            return None
        pro_apps = (
            ("final cut pro", "FCP"),
            ("compressor", "Compressor"),
            ("motion", "Motion"),
            ("davinci resolve", "Resolve"),
            ("adobe premiere pro", "Premiere"),
            ("after effects", "After Effects"),
        )
        for line in res.stdout.splitlines()[1:]:
            parts = line.strip().split(None, 1)
            if len(parts) < 2:
                continue
            try:
                cpu = float(parts[0])
            except ValueError:
                continue
            if cpu < cpu_threshold:
                continue
            cmd_l = parts[1].lower()
            for key, short_name in pro_apps:
                if key in cmd_l and "mediaengine" not in cmd_l:
                    return short_name
    except Exception:
        pass
    return None

SUPPORTED_EXTENSIONS = (
    ".mp4", ".mov", ".mkv", ".m4v", ".avi",
    ".wmv", ".flv", ".webm", ".ts", ".mts", ".m2ts"
)

MEDIA_INSPECT_EXTENSIONS = (
    ".mp4", ".mov", ".mkv", ".m4v", ".avi", ".wmv", ".flv",
    ".webm", ".ts", ".mts", ".m2ts", ".vob", ".ogv", ".m2v", ".mxf",
    ".jpg", ".jpeg", ".png", ".tiff", ".tif", ".webp", ".heic", ".bmp", ".gif", ".dng",
    ".mp3", ".wav", ".aac", ".m4a", ".flac", ".aiff", ".aif", ".ogg", ".wma", ".opus", ".m4r"
)

def format_date_str(val):
    if not val:
        return None
    s = str(val).strip()
    if ";" in s:
        s = s.split(";")[0].strip()
    elif "," in s and "T" in s:
        s = s.split(",")[0].strip()
    s = re.sub(r"\.\d+", "", s)
    if s.endswith("Z"):
        s = s[:-1].replace("T", " ") + " UTC"
    else:
        s = s.replace("T", " ")
    return s.strip()

def format_detailed_duration(seconds):
    if seconds is None or seconds < 0:
        return "N/A"
    try:
        s = float(seconds)
    except (ValueError, TypeError):
        return str(seconds)
    total_sec = int(s)
    ms = int(round((s - total_sec) * 1000))
    hours = total_sec // 3600
    mins = (total_sec % 3600) // 60
    secs = total_sec % 60
    parts = []
    if hours > 0:
        parts.append(f"{hours} h")
    if mins > 0 or hours > 0:
        parts.append(f"{mins} min")
    parts.append(f"{secs} s")
    if ms > 0 and hours == 0:
        parts.append(f"{ms} ms")
    human = " ".join(parts)
    clock = f"{hours:02d}:{mins:02d}:{secs:02d}.{ms:03d}" if hours > 0 else f"{mins:02d}:{secs:02d}.{ms:03d}"
    return f"{human} ({clock})"

def format_bitrate_str(bps):
    if not bps:
        return "N/A"
    try:
        b = float(bps)
    except (ValueError, TypeError):
        return str(bps)
    if b >= 1_000_000_000:
        return f"{b / 1_000_000_000:.2f} Gb/s"
    elif b >= 1_000_000:
        return f"{b / 1_000_000:.1f} Mb/s"
    elif b >= 1_000:
        return f"{b / 1_000:.1f} kb/s"
    return f"{int(b)} b/s"

def format_bytes_size_str(n_bytes, total_bytes=None):
    if not n_bytes:
        return "N/A"
    try:
        b = float(n_bytes)
    except (ValueError, TypeError):
        return str(n_bytes)
    if b >= (1024**3):
        h_str = f"{b / (1024**3):.2f} GiB"
    elif b >= (1024**2):
        h_str = f"{b / (1024**2):.1f} MiB"
    elif b >= 1024:
        h_str = f"{b / 1024:.1f} KiB"
    else:
        h_str = f"{int(b)} Bytes"
    comma_b = f"{int(b):,}"
    if total_bytes and total_bytes > 0:
        pct = (b / total_bytes) * 100.0
        return f"{h_str} ({comma_b} bytes, {pct:.1f}%)"
    return f"{h_str} ({comma_b} bytes)"

def get_common_resolution_label(width, height):
    try:
        w, h = int(width), int(height)
    except Exception:
        return ""
    mapping = {
        (8192, 4320): "8K DCI", (4320, 8192): "Vertical 8K DCI",
        (7680, 4320): "8K UHD", (3840, 2160): "4K UHD", (4096, 2160): "DCI 4K",
        (2560, 1440): "2K QHD", (2048, 1080): "2K DCI", (1920, 1080): "Full HD 1080p",
        (1280, 720): "HD 720p", (720, 480): "NTSC 480p", (720, 576): "PAL 576p",
        (1080, 1920): "Vertical Full HD", (2160, 3840): "Vertical 4K"
    }
    label = mapping.get((w, h))
    return f" ({label})" if label else ""

def analyze_pix_fmt(pix_fmt, raw_bits=None):
    pf = str(pix_fmt or "").lower()
    bit_depth = None
    if raw_bits:
        try:
            bit_depth = f"{int(raw_bits)}-Bit"
        except (ValueError, TypeError):
            pass
    if not bit_depth:
        if pf in ("nv12", "nv21", "nv16", "yuv420p", "yuv422p", "yuv444p"):
            bit_depth = "8-Bit"
        elif any(x in pf for x in ("16le", "16be", "16")):
            bit_depth = "16-Bit"
        elif any(x in pf for x in ("12le", "12be", "12")):
            bit_depth = "12-Bit"
        elif any(x in pf for x in ("10le", "10be", "10", "p010", "p210")):
            bit_depth = "10-Bit"
        elif any(x in pf for x in ("9le", "9be", "9")):
            bit_depth = "9-Bit"
        elif pf:
            bit_depth = "8-Bit"
        else:
            bit_depth = "N/A"

    chroma = "N/A"
    if any(x in pf for x in ("420", "nv12", "nv21", "p010", "yuvj420")):
        chroma = "4:2:0"
    elif any(x in pf for x in ("422", "nv16", "p210", "yuvj422")):
        chroma = "4:2:2"
    elif any(x in pf for x in ("444", "nv24", "yuvj444", "rgb", "bgr")):
        chroma = "4:4:4"
    elif "411" in pf:
        chroma = "4:1:1"
    elif any(x in pf for x in ("gray", "ya8", "ya16")):
        chroma = "Monochrome (4:0:0)"
    return chroma, bit_depth

def get_codec_config_box(codec_name, codec_tag):
    cn = str(codec_name or "").lower()
    ct = str(codec_tag or "").strip()
    if "hevc" in cn or "h265" in cn or "hvc1" in ct or "hev1" in ct:
        return "hvcC"
    elif "h264" in cn or "avc" in cn or "avc1" in ct:
        return "avcC"
    elif "vp9" in cn or "vp09" in ct:
        return "vpcC"
    elif "av1" in cn or "av01" in ct:
        return "av1C"
    elif "prores" in cn or "apc" in ct:
        return "fiel / colr"
    elif "mp4v" in ct:
        return "esds"
    elif "aac" in cn or "mp4a" in ct:
        return "esds"
    elif "ac3" in cn or "ac-3" in cn:
        return "dac3"
    elif "eac3" in cn:
        return "dec3"
    return ct or "N/A"

def get_frame_rate_mode(stream):
    r_str = stream.get("r_frame_rate", "")
    avg_str = stream.get("avg_frame_rate", "")
    if r_str and avg_str and r_str != "0/0" and avg_str != "0/0":
        if r_str == avg_str:
            return "Constant (CFR)"
        try:
            def _parse_fps(s):
                if "/" in s:
                    n, d = s.split("/", 1)
                    return float(n) / float(d) if float(d) > 0 else 0.0
                return float(s)
            rf, af = _parse_fps(r_str), _parse_fps(avg_str)
            if rf > 0 and af > 0:
                return "Constant (CFR)" if abs(rf - af) < 0.05 else "Variable (VFR)"
        except Exception:
            pass
        return "Variable (VFR)"
    return "Constant (CFR)"

def calculate_bpp(bitrate, width, height, fps):
    try:
        b = float(bitrate)
        w = float(width)
        h = float(height)
        f = float(fps)
        if w > 0 and h > 0 and f > 0 and b > 0:
            return round(b / (w * h * f), 3)
    except Exception:
        pass
    return None

def parse_stream_fps_val(stream):
    for k in ("avg_frame_rate", "r_frame_rate"):
        val = stream.get(k)
        if val and val != "0/0" and val != "N/A":
            if "/" in val:
                num, den = val.split("/", 1)
                try:
                    den_f = float(den)
                    if den_f > 0:
                        return float(num) / den_f
                except (ValueError, ZeroDivisionError):
                    pass
            else:
                try:
                    return float(val)
                except ValueError:
                    pass
    return None

INSPECTOR_EXTENSIONS = (
    ".mp4", ".mov", ".mkv", ".m4v", ".avi", ".wmv", ".flv",
    ".webm", ".ts", ".mts", ".m2ts", ".wav", ".mp3", ".aac", ".flac", ".m4a",
    ".jpg", ".jpeg", ".png", ".tiff", ".webp", ".bmp", ".heic", ".exr"
)

_VT_PROBE_LOCK = threading.Lock()
_VT_422_SUPPORT = None
def check_vt_422_support():
    global _VT_422_SUPPORT
    if _VT_422_SUPPORT is not None:
        return _VT_422_SUPPORT
    with _VT_PROBE_LOCK:
        if _VT_422_SUPPORT is not None:
            return _VT_422_SUPPORT
        try:
            ffmpeg_exec = find_binary("ffmpeg")
            test_cmd = [
                ffmpeg_exec, "-f", "lavfi", "-i", "color=c=black:s=256x256:d=0.12:r=25,format=p210le",
                "-color_range", "tv", "-c:v", "hevc_videotoolbox", "-profile:v", "main42210",
                "-pix_fmt", "p210le", "-allow_sw", "0", "-f", "null", "-"
            ]
            res = subprocess.run(test_cmd, capture_output=True, text=True, timeout=15)
            if res.returncode != 0 and os.uname().machine == "arm64":
                time.sleep(0.25)
                res = subprocess.run(test_cmd, capture_output=True, text=True, timeout=15)
            _VT_422_SUPPORT = (res.returncode == 0)
        except Exception:
            _VT_422_SUPPORT = False
    return _VT_422_SUPPORT

HAS_VT_422 = True
DEFAULT_CHROMA = "10-Bit 4:2:2"

_VT_SPATIAL_AQ_SUPPORT = None
def check_vt_spatial_aq_support():
    global _VT_SPATIAL_AQ_SUPPORT
    if _VT_SPATIAL_AQ_SUPPORT is not None:
        return _VT_SPATIAL_AQ_SUPPORT
    with _VT_PROBE_LOCK:
        if _VT_SPATIAL_AQ_SUPPORT is not None:
            return _VT_SPATIAL_AQ_SUPPORT
        try:
            ffmpeg_exec = find_binary("ffmpeg")
            res = subprocess.run([ffmpeg_exec, "-h", "encoder=hevc_videotoolbox"], capture_output=True, text=True, timeout=15)
            _VT_SPATIAL_AQ_SUPPORT = "spatial_aq" in (res.stdout + res.stderr)
        except Exception:
            _VT_SPATIAL_AQ_SUPPORT = False
    return _VT_SPATIAL_AQ_SUPPORT

HAS_VT_SPATIAL_AQ = True

def get_default_presets():
    chroma = "10-Bit 4:2:2" if HAS_VT_422 else "10-Bit 4:2:0"
    return {
        "Log Footage": {
            "codec": "HEVC (H.265)",
            "encoder": "AppleMediaEngine",
            "chroma": chroma,
            "resolution": "Original",
            "framerate": "Original",
            "container": "Auto",
            "quality": "69",
            "quality_encoder": "AppleMediaEngine",
            "audio": "Auto",
            "denoise": True
        },
        "Non-Log Footage": {
            "codec": "HEVC (H.265)",
            "encoder": "AppleMediaEngine",
            "chroma": "10-Bit 4:2:0",
            "resolution": "Original",
            "framerate": "Original",
            "container": "Auto",
            "quality": "58",
            "quality_encoder": "AppleMediaEngine",
            "audio": "AAC",
            "denoise": True
        },
        "Screen Recordings": {
            "codec": "HEVC (H.265)",
            "encoder": "AppleMediaEngine",
            "chroma": "10-Bit 4:2:0",
            "resolution": "Original",
            "framerate": "29.97 fps",
            "container": "Auto",
            "quality": "52",
            "quality_encoder": "AppleMediaEngine",
            "audio": "AAC"
        },
        "H.264 MP4": {
            "codec": "H.264",
            "encoder": "CPU",
            "chroma": "8-Bit 4:2:0",
            "resolution": "4K UHD (2160p)",
            "framerate": "Original",
            "container": "MP4",
            "quality": "18",
            "quality_encoder": "CPU",
            "audio": "AAC"
        },
        "H.265 MP4 10-Bit": {
            "codec": "HEVC (H.265)",
            "encoder": "AppleMediaEngine",
            "chroma": "10-Bit 4:2:0",
            "resolution": "Original",
            "framerate": "Original",
            "container": "MP4",
            "quality": "69",
            "quality_encoder": "AppleMediaEngine",
            "audio": "AAC"
        },
        "Alpha Split (Fill + Matte)": {
            "codec": "HEVC (H.265)",
            "encoder": "AppleMediaEngine",
            "chroma": chroma,
            "resolution": "Original",
            "framerate": "Original",
            "container": "MOV",
            "quality": "72",
            "quality_encoder": "AppleMediaEngine",
            "audio": "Copy (Original)",
            "denoise": False,
            "alpha_split": True
        },
        "Custom": {
            "codec": "HEVC (H.265)",
            "encoder": "AppleMediaEngine",
            "chroma": chroma,
            "resolution": "Original",
            "framerate": "Original",
            "container": "Auto",
            "quality": "69",
            "quality_encoder": "AppleMediaEngine",
            "audio": "Auto"
        }
    }

DEFAULT_PRESETS = get_default_presets()

PRIMARIES_MAP = {
    "bt709": 1, "bt470m": 4, "bt470bg": 5, "smpte170m": 6, "smpte240m": 7,
    "film": 8, "bt2020": 9, "bt2020-10": 9, "bt2020-12": 9, "bt2020_10": 9,
    "bt2020_12": 9, "smpte428": 10, "smpte431": 11, "smpte432": 12,
    "dci-p3": 11, "dci_p3": 11, "p3": 12, "display-p3": 12, "display_p3": 12, "jedec-p22": 22
}

TRANSFER_MAP = {
    "bt709": 1, "gamma22": 4, "gamma28": 5, "smpte170m": 6, "smpte240m": 7,
    "linear": 8, "log100": 9, "log316": 10, "iec61966-2-4": 11, "bt1361e": 12,
    "iec61966-2-1": 13, "srgb": 13, "bt2020": 14, "bt2020-10": 14, "bt2020-12": 15,
    "bt2020_10": 14, "bt2020_12": 15, "smpte2084": 16, "pq": 16, "smpte428": 17,
    "arib-std-b67": 18, "arib_std_b67": 18, "hlg": 18
}

MATRIX_MAP = {
    "gbr": 0, "rgb": 0, "bt709": 1, "fcc": 4, "bt470bg": 5, "smpte170m": 6,
    "smpte240m": 7, "ycgco": 8, "bt2020nc": 9, "bt2020_ncl": 9, "bt2020": 9,
    "bt2020c": 10, "bt2020_cl": 10, "bt2020_c": 10, "smpte2085": 11,
    "chroma-derived-nc": 12, "chroma-derived-c": 13, "ictcp": 14
}

FFMPEG_CANONICAL_PRIMARIES = {
    "bt709": "bt709", "bt470m": "bt470m", "bt470bg": "bt470bg", "smpte170m": "smpte170m",
    "smpte240m": "smpte240m", "film": "film", "bt2020": "bt2020", "bt2020-10": "bt2020",
    "bt2020-12": "bt2020", "bt2020_10": "bt2020", "bt2020_12": "bt2020", "smpte428": "smpte428",
    "smpte431": "smpte431", "dci-p3": "smpte431", "dci_p3": "smpte431",
    "smpte432": "smpte432", "p3": "smpte432", "display-p3": "smpte432", "display_p3": "smpte432",
    "jedec-p22": "jedec-p22", "ebu3213": "jedec-p22"
}

FFMPEG_CANONICAL_TRC = {
    "bt709": "bt709", "gamma22": "gamma22", "gamma28": "gamma28", "smpte170m": "smpte170m",
    "smpte240m": "smpte240m", "linear": "linear", "log100": "log100", "log316": "log316",
    "iec61966-2-4": "iec61966-2-4", "bt1361e": "bt1361e", "iec61966-2-1": "iec61966-2-1",
    "srgb": "iec61966-2-1", "bt2020": "bt2020-10", "bt2020-10": "bt2020-10", "bt2020_10": "bt2020-10",
    "bt2020-12": "bt2020-12", "bt2020_12": "bt2020-12", "smpte2084": "smpte2084", "pq": "smpte2084",
    "smpte428": "smpte428", "arib-std-b67": "arib-std-b67", "arib_std_b67": "arib-std-b67", "hlg": "arib-std-b67"
}

FFMPEG_CANONICAL_SPACE = {
    "gbr": "gbr", "rgb": "gbr", "bt709": "bt709", "fcc": "fcc", "bt470bg": "bt470bg",
    "smpte170m": "smpte170m", "smpte240m": "smpte240m", "ycgco": "ycgco",
    "bt2020nc": "bt2020nc", "bt2020_ncl": "bt2020nc", "bt2020": "bt2020nc",
    "bt2020c": "bt2020c", "bt2020_cl": "bt2020c", "bt2020_c": "bt2020c",
    "smpte2085": "smpte2085", "chroma-derived-nc": "chroma-derived-nc",
    "chroma-derived-c": "chroma-derived-c", "ictcp": "ictcp"
}

def vt_to_crf(vt_q):
    try: v = float(vt_q)
    except Exception: v = 69.0
    if v >= 100: return 0
    elif v >= 70: return int(round(18.0 * (100.0 - v) / 30.0))
    else: return min(51, int(round(18.0 + (70.0 - v) * (33.0 / 69.0))))

def crf_to_vt(crf_val):
    try: c = float(crf_val)
    except Exception: c = 18.0
    if c <= 0: return 100
    elif c <= 18: return int(round(100.0 - (c / 18.0) * 30.0))
    else: return max(1, int(round(70.0 - ((c - 18.0) / 33.0) * 69.0)))

def get_quality_description(val, encoder):
    try:
        q = int(round(float(val)))
    except Exception:
        q = 69
    is_vt = (encoder == "AppleMediaEngine")
    if is_vt:
        if q >= 90: return f"{q} (Lossless)"
        elif q >= 75: return f"{q} (Master)"
        elif q >= 65: return f"{q} (High)"
        elif q >= 55: return f"{q} (Balanced)"
        elif q >= 40: return f"{q} (Medium)"
        elif q >= 25: return f"{q} (Low)"
        else: return f"{q} (Draft)"
    else:
        if q == 0: return f"CRF {q} (Lossless)"
        elif q <= 14: return f"CRF {q} (Master)"
        elif q <= 18: return f"CRF {q} (High)"
        elif q <= 23: return f"CRF {q} (Balanced)"
        elif q <= 29: return f"CRF {q} (Medium)"
        elif q <= 36: return f"CRF {q} (Low)"
        else: return f"CRF {q} (Draft)"

def get_hardware_media_profile():
    brand = ""
    try:
        res = subprocess.run(["sysctl", "-n", "machdep.cpu.brand_string"], capture_output=True, text=True, errors="replace", timeout=3)
        if res.returncode == 0:
            brand = res.stdout.strip()
    except Exception:
        pass
    b_lower = brand.lower()
    if "ultra" in b_lower:
        return 4, brand or "Apple Silicon Ultra"
    elif "max" in b_lower:
        return 2, brand or "Apple Silicon Max"
    elif any(k in b_lower for k in ("pro", "apple m", "apple")):
        return 1, brand or "Apple Silicon"
    else:
        return 1, (brand or "Generic Mac")

HARDWARE_MEDIA_ENGINES, HARDWARE_CHIP_NAME = 1, "Apple Silicon"

def format_time_duration(seconds, force_hours=False):
    if seconds is None or seconds < 0:
        return "--:--"
    total_sec = int(round(seconds))
    hours = total_sec // 3600
    mins = (total_sec % 3600) // 60
    secs = total_sec % 60
    if hours > 0 or force_hours:
        return f"{hours:02d}:{mins:02d}:{secs:02d}"
    return f"{mins:02d}:{secs:02d}"

def format_eta_str(seconds):
    if seconds is None or seconds < 0 or math.isnan(seconds) or math.isinf(seconds):
        return "ETA: --:--"
    total_sec = int(round(seconds))
    hours = total_sec // 3600
    mins = (total_sec % 3600) // 60
    secs = total_sec % 60
    if hours > 0:
        return f"ETA: {hours:02d}:{mins:02d}:{secs:02d}"
    return f"ETA: {mins:02d}:{secs:02d}"

def format_bytes(size):
    if size is None or size <= 0:
        return "0 B"
    for unit in ['B', 'KB', 'MB', 'GB', 'TB']:
        if size < 1024.0:
            return f"{size:.2f} {unit}" if unit in ('MB', 'GB', 'TB') else f"{int(size)} {unit}"
        size /= 1024.0
    return f"{size:.2f} PB"

def format_bitrate(bps):
    if bps is None or bps <= 0:
        return "--"
    if bps >= 1_000_000:
        return f"{bps / 1_000_000:.1f} Mb/s"
    elif bps >= 1_000:
        return f"{bps / 1_000:.0f} kb/s"
    return f"{bps} b/s"

def clean_file_path(raw_path):
    p = str(raw_path).strip()
    is_url = p.startswith("file://")
    if is_url:
        if p.startswith("file://localhost/"):
            p = "/" + p[17:]
        elif p.startswith("file:///"):
            p = "/" + p[8:]
        elif p.startswith("file://"):
            p = "/" + p[7:].lstrip("/")
        p = urllib.parse.unquote(p)

    # Strip wrapping quotes or brackets
    changed = True
    while changed:
        changed = False
        for open_c, close_c in [('{', '}'), ('"', '"'), ("'", "'")]:
            if p.startswith(open_c) and p.endswith(close_c) and len(p) >= 2:
                p = p[1:-1].strip()
                changed = True

    if is_url:
        p = urllib.parse.unquote(p)
    return unicodedata.normalize('NFC', p).strip()

_GOPRO_COLOR_MAP = {
    "LOGRAL": "GP-Log (LOGRAL)", "FLAT": "Flat", "GOPRO": "GoPro Colour",
    "NATU": "Natural", "VIBR": "Vibrant"
}
_GOPRO_FOV_MAP = {
    "W": "Wide", "L": "Linear", "S": "SuperView", "N": "Narrow",
    "H": "HyperView", "M": "Max SuperView", "HL": "Linear + Horizon Lock"
}
_GOPRO_OREN_MAP = {"U": "Up", "D": "Down", "A": "Auto"}

def _infer_gopro_model_from_fw(fw):
    f = str(fw or "").upper()
    if f.startswith("H24."): return "HERO13 Black"
    if f.startswith("H23."): return "HERO12 Black"
    if f.startswith("H22."): return "HERO11 Black"
    if f.startswith("H21."): return "HERO10 Black"
    if f.startswith("HD9."): return "HERO9 Black"
    if f.startswith("HD8."): return "HERO8 Black"
    if f.startswith("HD7."): return "HERO7"
    if f.startswith("HD6."): return "HERO6 Black"
    if f.startswith("HD5."): return "HERO5"
    if f.startswith("HD4."): return "HERO4"
    if f.startswith("HD3.1") or f.startswith("HD3.2"): return "HERO3+"
    if f.startswith("HD3."): return "HERO3"
    if f.startswith("HD2."): return "HERO2"
    if f.startswith("HX1."): return "HERO Session"
    return "GoPro Camera"

def _parse_gpmf_kv(data, out=None, depth=0):
    if out is None:
        out = {}
    if depth > 6 or not data:
        return out
    pos = 0
    n = len(data)
    fmt_map = {
        ord('B'): ('B', 1), ord('b'): ('b', 1),
        ord('S'): ('H', 2), ord('s'): ('h', 2),
        ord('L'): ('I', 4), ord('l'): ('i', 4),
        ord('f'): ('f', 4), ord('d'): ('d', 8),
        ord('J'): ('Q', 8), ord('j'): ('q', 8),
    }
    while pos + 8 <= n:
        try:
            fourcc = data[pos:pos + 4].decode("ascii")
        except UnicodeDecodeError:
            break
        if not all(32 <= ord(c) <= 126 for c in fourcc):
            break
        vtype = data[pos + 4]
        struct_sz = data[pos + 5]
        repeat = struct.unpack(">H", data[pos + 6:pos + 8])[0]
        payload_len = struct_sz * repeat
        pos += 8
        if pos + payload_len > n:
            break
        payload = data[pos:pos + payload_len]
        pos += (payload_len + 3) & ~3

        if vtype == 0:
            _parse_gpmf_kv(payload, out, depth + 1)
        elif vtype == ord('c'):
            s = payload.split(b"\x00", 1)[0].decode("utf-8", errors="replace").strip()
            if s and fourcc not in out:
                out[fourcc] = s
        elif vtype == ord('F'):
            s = payload.decode("ascii", errors="replace").strip("\x00 ")
            if s and fourcc not in out:
                out[fourcc] = s
        elif vtype in fmt_map:
            fc, unit = fmt_map[vtype]
            if struct_sz == unit and repeat >= 1 and payload_len >= unit:
                vals = struct.unpack(f">{repeat}{fc}", payload[:repeat * unit])
                if fourcc not in out:
                    out[fourcc] = vals[0] if len(vals) == 1 else list(vals)
            elif struct_sz > unit and struct_sz % unit == 0 and repeat >= 1:
                cnt = (struct_sz // unit) * repeat
                if payload_len >= cnt * unit:
                    vals = struct.unpack(f">{cnt}{fc}", payload[:cnt * unit])
                    if fourcc not in out:
                        out[fourcc] = list(vals)
    return out

def _iter_mp4_boxes(f, start, end):
    pos = start
    while pos + 8 <= end:
        f.seek(pos)
        hdr = f.read(8)
        if len(hdr) < 8:
            break
        size, btype = struct.unpack(">I4s", hdr)
        bname = btype.decode("latin1")
        hdr_size = 8
        if size == 1:
            ext = f.read(8)
            if len(ext) < 8:
                break
            size = struct.unpack(">Q", ext)[0]
            hdr_size = 16
        elif size == 0:
            size = end - pos
        if size < hdr_size or pos + size > end:
            break
        yield bname, pos, pos + hdr_size, pos + size
        pos += size

def _decode_udta_text(data):
    if not data:
        return ""
    if len(data) >= 4 and data[0] == 0 and data[1] > 0:
        qlen = struct.unpack(">H", data[0:2])[0]
        if 1 <= qlen <= len(data) - 4:
            sub = data[4:4 + qlen]
            txt = sub.split(b"\x00", 1)[0].decode("utf-8", errors="ignore").strip()
            if txt and all(ord(c) >= 32 for c in txt):
                return txt
    trimmed = data.lstrip(b"\x00")
    s = trimmed.split(b"\x00", 1)[0].decode("utf-8", errors="ignore")
    return "".join(c for c in s if ord(c) >= 32).strip()

def _parse_exif_tiff(tiff_data, info):
    if not tiff_data or len(tiff_data) < 8:
        return
    if tiff_data[:4] == b"II\x2a\x00":
        endian = "<"
    elif tiff_data[:4] == b"MM\x00\x2a":
        endian = ">"
    else:
        return
    type_sizes = {1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 7: 1, 9: 4, 10: 8}

    def read_ifd(ifd_off):
        out = {}
        if ifd_off < 8 or ifd_off + 2 > len(tiff_data):
            return out
        cnt = struct.unpack_from(endian + "H", tiff_data, ifd_off)[0]
        for i in range(min(cnt, 256)):
            epos = ifd_off + 2 + i * 12
            if epos + 12 > len(tiff_data):
                break
            tag, typ, count = struct.unpack_from(endian + "HHI", tiff_data, epos)
            vbytes = tiff_data[epos + 8:epos + 12]
            tsz = type_sizes.get(typ)
            if not tsz or count <= 0 or count > 65536:
                continue
            total = tsz * count
            if total <= 4:
                raw = vbytes[:total]
            else:
                doff = struct.unpack_from(endian + "I", vbytes, 0)[0]
                if doff + total > len(tiff_data):
                    continue
                raw = tiff_data[doff:doff + total]
            if typ == 2:
                out[tag] = raw.split(b"\x00", 1)[0].decode("utf-8", errors="ignore").strip()
            elif typ == 3:
                out[tag] = struct.unpack_from(f"{endian}{count}H", raw, 0)
            elif typ == 4:
                out[tag] = struct.unpack_from(f"{endian}{count}I", raw, 0)
            elif typ in (5, 10):
                fc = "I" if typ == 5 else "i"
                vals = []
                for j in range(count):
                    num, den = struct.unpack_from(f"{endian}2{fc}", raw, j * 8)
                    vals.append((num / den) if den else 0.0)
                out[tag] = tuple(vals)
        return out

    ifd0_off = struct.unpack_from(endian + "I", tiff_data, 4)[0]
    ifd0 = read_ifd(ifd0_off)
    if not ifd0:
        return

    if isinstance(ifd0.get(0x010F), str) and ifd0[0x010F]:
        info.setdefault("make", ifd0[0x010F])
    if isinstance(ifd0.get(0x0110), str) and ifd0[0x0110]:
        info.setdefault("model", ifd0[0x0110])
    if isinstance(ifd0.get(0x0131), str) and ifd0[0x0131]:
        info.setdefault("firmware", ifd0[0x0131])
    if isinstance(ifd0.get(0x013B), str) and ifd0[0x013B]:
        info.setdefault("artist", ifd0[0x013B])

    exif_ptr = ifd0.get(0x8769)
    if isinstance(exif_ptr, tuple) and exif_ptr:
        exif = read_ifd(exif_ptr[0])
        if isinstance(exif.get(0x9003), str) and exif[0x9003]:
            info.setdefault("date_original", exif[0x9003])
        exp = exif.get(0x829A)
        if isinstance(exp, tuple) and exp and exp[0] > 0:
            ev = exp[0]
            info.setdefault("shutter", f"1/{int(round(1.0 / ev))} s" if ev < 0.5 else f"{ev:.2f}".rstrip("0").rstrip(".") + " s")
        fn = exif.get(0x829D)
        if isinstance(fn, tuple) and fn and fn[0] > 0:
            info.setdefault("aperture", f"f/{fn[0]:.1f}".rstrip("0").rstrip("."))
        iso = exif.get(0x8827) or exif.get(0x8833)
        if isinstance(iso, tuple) and iso:
            info.setdefault("iso", str(iso[0]))
        fl = exif.get(0x920A)
        if isinstance(fl, tuple) and fl and fl[0] > 0:
            info.setdefault("focal_length", f"{fl[0]:.1f}".rstrip("0").rstrip(".") + " mm")
        lmake = exif.get(0xA433) if isinstance(exif.get(0xA433), str) else ""
        lmod = exif.get(0xA434) if isinstance(exif.get(0xA434), str) else ""
        if lmod:
            full_lens = lmod if (not lmake or lmake.lower() in lmod.lower()) else f"{lmake} {lmod}"
            info.setdefault("lens", full_lens)
        if isinstance(exif.get(0xA431), str) and exif[0xA431]:
            info.setdefault("serial", exif[0xA431])

    gps_ptr = ifd0.get(0x8825)
    if isinstance(gps_ptr, tuple) and gps_ptr:
        gps = read_ifd(gps_ptr[0])
        lat_v, lon_v = gps.get(0x0002), gps.get(0x0004)
        if isinstance(lat_v, tuple) and len(lat_v) >= 3 and isinstance(lon_v, tuple) and len(lon_v) >= 3:
            lat = lat_v[0] + lat_v[1] / 60.0 + lat_v[2] / 3600.0
            lon = lon_v[0] + lon_v[1] / 60.0 + lon_v[2] / 3600.0
            if str(gps.get(0x0001, "")).upper().startswith("S"):
                lat = -abs(lat)
            if str(gps.get(0x0003, "")).upper().startswith("W"):
                lon = -abs(lon)
            if lat != 0.0 or lon != 0.0:
                alt_v = gps.get(0x0006)
                alt_s = f" ({alt_v[0]:.0f}m)" if (isinstance(alt_v, tuple) and alt_v and alt_v[0] > 0) else ""
                info.setdefault("gps", f"{lat:.4f}, {lon:.4f}{alt_s}")

def _extract_xml_camera_tags(blob, info):
    if b"<NonRealTimeMeta" in blob or b"<Device " in blob:
        txt = blob.decode("utf-8", errors="ignore")
        m_dev = re.search(r'<Device\b([^>]+)>', txt)
        if m_dev:
            attrs = m_dev.group(1)
            mk = re.search(r'manufacturer="([^"]+)"', attrs)
            md = re.search(r'modelName="([^"]+)"', attrs)
            sn = re.search(r'serialNo="([^"]+)"', attrs)
            if mk: info.setdefault("make", mk.group(1).strip())
            if md: info.setdefault("model", md.group(1).strip())
            if sn: info.setdefault("serial", sn.group(1).strip())
        m_lens = re.search(r'<Lens\b[^>]*modelName="([^"]+)"', txt)
        if m_lens:
            info.setdefault("lens", m_lens.group(1).strip())
        m_gam = re.search(r'<Item\b[^>]*name="CaptureGammaEquation"[^>]*value="([^"]+)"', txt)
        if m_gam:
            info.setdefault("color_profile", m_gam.group(1).strip())
    if b"<ClipMain" in blob or b"<ModelName>" in blob:
        txt = blob.decode("utf-8", errors="ignore")
        for pat, key in [
            (r'<Manufacturer>([^<]+)</Manufacturer>', "make"),
            (r'<ModelName>([^<]+)</ModelName>', "model"),
            (r'<SerialNo>([^<]+)</SerialNo>', "serial"),
            (r'<FirmwareVersion>([^<]+)</FirmwareVersion>', "firmware"),
            (r'<Gamma>([^<]+)</Gamma>', "color_profile"),
        ]:
            m = re.search(pat, txt)
            if m and m.group(1).strip():
                info.setdefault(key, m.group(1).strip())
    if b"tiff:Make" in blob or b"tiff:Model" in blob or b"<?xpacket" in blob:
        txt = blob.decode("utf-8", errors="ignore")
        for pat, key in [
            (r'<tiff:Make>([^<]+)</tiff:Make>|tiff:Make="([^"]+)"', "make"),
            (r'<tiff:Model>([^<]+)</tiff:Model>|tiff:Model="([^"]+)"', "model"),
            (r'<(?:exifEX:LensModel|aux:Lens)>([^<]+)</(?:exifEX:LensModel|aux:Lens)>|(?:exifEX:LensModel|aux:Lens)="([^"]+)"', "lens"),
            (r'<xmp:CreatorTool>([^<]+)</xmp:CreatorTool>|xmp:CreatorTool="([^"]+)"', "software"),
        ]:
            m = re.search(pat, txt)
            if m:
                val = (m.group(1) or m.group(2) or "").strip()
                if val:
                    info.setdefault(key, val)
    if b"CNCV" in blob:
        m_cn = re.search(rb'CNCV(Canon[^\x00]{3,48})', blob)
        if m_cn:
            info.setdefault("make", "Canon")
            info.setdefault("software", m_cn.group(1).decode("ascii", errors="ignore").strip())
    ex_idx = blob.find(b"Exif\x00\x00")
    if ex_idx != -1:
        _parse_exif_tiff(blob[ex_idx + 6:], info)
    elif b"CMT1" in blob:
        for hdr_sig in (b"II\x2a\x00", b"MM\x00\x2a"):
            t_idx = blob.find(hdr_sig)
            if t_idx != -1:
                _parse_exif_tiff(blob[t_idx:], info)
                break

def _probe_mp4_camera_metadata(filepath):
    ext = os.path.splitext(filepath)[1].lower()
    if ext not in (".mp4", ".mov", ".m4v", ".360", ".lrv", ".m4a", ".crm"):
        return {}
    info = {}
    def _walk_udta(f, mstart, mend):
        for uname, _, ustart, uend in _iter_mp4_boxes(f, mstart, mend):
            ulen = uend - ustart
            if ulen <= 0 or ulen > 2097152:
                continue
            f.seek(ustart)
            data = f.read(ulen)
            if uname == "GPMF":
                gpmf = _parse_gpmf_kv(data)
                if gpmf:
                    info["gpmf"] = gpmf
                    info.setdefault("make", "GoPro")
                    if "MINF" in gpmf:
                        info["model"] = str(gpmf["MINF"])
                    if "FMWR" in gpmf:
                        info["firmware"] = str(gpmf["FMWR"])
                        info.setdefault("model", _infer_gopro_model_from_fw(gpmf["FMWR"]))
                    if "CASN" in gpmf:
                        info["serial"] = str(gpmf["CASN"])
            elif uname == "FIRM":
                fw = _decode_udta_text(data)
                if fw:
                    info.setdefault("make", "GoPro")
                    info.setdefault("firmware", fw)
                    info.setdefault("model", _infer_gopro_model_from_fw(fw))
            elif uname in ("manu", "\xa9mak"):
                val = _decode_udta_text(data)
                if val: info.setdefault("make", val)
            elif uname in ("modl", "\xa9mod", "CNMN"):
                val = _decode_udta_text(data)
                if val:
                    if uname == "CNMN": info.setdefault("make", "Canon")
                    info.setdefault("model", val)
            elif uname in ("CNFV", "\xa9swr"):
                val = _decode_udta_text(data)
                if val: info.setdefault("firmware", val)
            elif uname == "CNCV":
                val = _decode_udta_text(data)
                if val:
                    info.setdefault("make", "Canon")
                    info.setdefault("software", val)
            elif uname == "\xa9xyz":
                val = _decode_udta_text(data)
                if val: info.setdefault("gps_raw", val)
            else:
                _extract_xml_camera_tags(data, info)
    try:
        file_len = os.path.getsize(filepath)
        with open(filepath, "rb") as f:
            for bname, _, bstart, bend in _iter_mp4_boxes(f, 0, file_len):
                if bname in ("uuid", "XMP_", "xml ") and (bend - bstart) <= 1048576:
                    f.seek(bstart)
                    _extract_xml_camera_tags(f.read(bend - bstart), info)
                elif bname == "moov" and (bend - bstart) <= 33554432:
                    for mname, _, mstart, mend in _iter_mp4_boxes(f, bstart, bend):
                        if mname == "udta" and (mend - mstart) <= 4194304:
                            _walk_udta(f, mstart, mend)
                        elif mname == "meta" and (mend - mstart) <= 1048576:
                            f.seek(mstart)
                            peek = f.read(min(8, mend - mstart))
                            sub_start = mstart + (4 if len(peek) >= 8 and peek[0:4] == b"\x00\x00\x00\x00" else 0)
                            for sname, _, sstart, send in _iter_mp4_boxes(f, sub_start, mend):
                                if sname in ("XMP_", "uuid", "xml ") and (send - sstart) <= 1048576:
                                    f.seek(sstart)
                                    _extract_xml_camera_tags(f.read(send - sstart), info)
                        elif mname in ("uuid", "XMP_", "xml ", "skip") and (mend - mstart) <= 1048576:
                            f.seek(mstart)
                            _extract_xml_camera_tags(f.read(mend - mstart), info)
    except Exception:
        pass
    return info

def _format_iso6709(loc_str):
    if not loc_str:
        return None
    m = re.match(r"([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)?", str(loc_str).strip())
    if not m:
        return str(loc_str).strip()
    lat = float(m.group(1))
    lon = float(m.group(2))
    alt = m.group(3)
    res = f"{lat:.4f}, {lon:.4f}"
    if alt:
        try:
            res += f" ({float(alt):.0f}m)"
        except ValueError:
            pass
    return res

def _extract_camera_and_extra_meta(filepath, fmt, fmt_tags, streams):
    all_tags = dict(fmt_tags)
    for s in streams:
        for k, v in (s.get("tags") or {}).items():
            kl = str(k).lower()
            if kl not in all_tags and v is not None:
                all_tags[kl] = v

    mp4_info = _probe_mp4_camera_metadata(filepath)
    gpmf = mp4_info.get("gpmf", {})

    make = (
        mp4_info.get("make")
        or all_tags.get("com.apple.quicktime.make")
        or all_tags.get("com.android.manufacturer")
        or all_tags.get("make")
        or all_tags.get("manufacturer")
    )
    model = (
        mp4_info.get("model")
        or all_tags.get("com.apple.quicktime.model")
        or all_tags.get("com.blackmagic-design.camera.model")
        or all_tags.get("com.android.model")
        or all_tags.get("camera_model_name")
        or all_tags.get("model_name")
        or all_tags.get("model")
    )
    firmware = (
        mp4_info.get("firmware")
        or all_tags.get("com.apple.quicktime.software")
        or all_tags.get("com.android.version")
        or all_tags.get("firmware")
    )
    software = mp4_info.get("software") or all_tags.get("encoder") or all_tags.get("writing_library")
    if software and str(software).lower().startswith("lavf"):
        software = None

    if not model and not make:
        enc = str(all_tags.get("encoder") or "")
        hdl = str(all_tags.get("handler_name") or "")
        for hint in (enc, hdl):
            hl = hint.lower()
            if "dji" in hl:
                make = "DJI"
                if len(hint) > 4: model = hint
                break
            elif "gopro" in hl:
                make = "GoPro"
                break
            elif "canon" in hl:
                make = "Canon"
                break
            elif "fuji" in hl:
                make = "FUJIFILM"
                break

    if make and str(make).lower() == "apple" and not model:
        model = "Apple Device"

    lens = (
        mp4_info.get("lens")
        or all_tags.get("com.apple.quicktime.camera.lens_model")
        or all_tags.get("com.blackmagic-design.camera.lens")
        or all_tags.get("lens_model")
        or all_tags.get("lens")
    )
    if not lens and "VFOV" in gpmf:
        vf = str(gpmf["VFOV"])
        lens = _GOPRO_FOV_MAP.get(vf, vf)

    serial = mp4_info.get("serial") or all_tags.get("serial_number")
    gps = mp4_info.get("gps") or _format_iso6709(mp4_info.get("gps_raw") or all_tags.get("com.apple.quicktime.location.iso6709") or all_tags.get("location"))

    color_prof = mp4_info.get("color_profile")
    if not color_prof and "PTCL" in gpmf:
        ptcl = str(gpmf["PTCL"])
        color_prof = _GOPRO_COLOR_MAP.get(ptcl, ptcl)

    stab = None
    if "EISA" in gpmf:
        eisa = str(gpmf["EISA"])
        stab = "HyperSmooth (HS EIS)" if eisa == "HS EIS" else eisa
    elif gpmf.get("EISE") == "N":
        stab = "Off"

    protune = "On" if gpmf.get("PRTN") == "Y" else ("Off" if gpmf.get("PRTN") == "N" else None)
    wb = str(gpmf["PTWB"]) if "PTWB" in gpmf else None
    sharp = str(gpmf["PTSH"]) if "PTSH" in gpmf else None
    iso_range = mp4_info.get("iso")
    if not iso_range and "PIMN" in gpmf and "PIMX" in gpmf:
        iso_range = f"{gpmf['PIMN']} - {gpmf['PIMX']}"
    elif not iso_range and all_tags.get("com.blackmagic-design.camera.iso"):
        iso_range = str(all_tags.get("com.blackmagic-design.camera.iso"))

    ev_comp = f"{gpmf['PTEV']:+.1f}" if isinstance(gpmf.get("PTEV"), (int, float)) else (str(gpmf["PTEV"]) if "PTEV" in gpmf else None)
    zoom_val = f"{gpmf['DZMX']:.2f}x" if isinstance(gpmf.get("DZMX"), (int, float)) and gpmf.get("DZOM") == "Y" else None
    orient = _GOPRO_OREN_MAP.get(str(gpmf.get("OREN", "")), gpmf.get("OREN")) if "OREN" in gpmf else None
    aperture = mp4_info.get("aperture")
    shutter = mp4_info.get("shutter")
    focal_length = mp4_info.get("focal_length")

    if make and model:
        badge_name = model if str(make).lower() in str(model).lower() else f"{make} {model}"
    else:
        badge_name = model or make or None

    raw_export = {}
    for k, v in (
        ("make", make), ("model", model), ("firmware", firmware), ("serial", serial),
        ("lens_fov", lens), ("focal_length", focal_length), ("aperture", aperture),
        ("shutter", shutter), ("stabilization", stab), ("color_profile", color_prof),
        ("protune", protune), ("white_balance", wb), ("sharpness", sharp),
        ("iso", iso_range), ("ev_comp", ev_comp), ("digital_zoom", zoom_val),
        ("orientation", orient), ("gps", gps), ("software", software)
    ):
        if v is not None:
            raw_export[k] = v

    return {
        "badge_name": badge_name,
        "make": make,
        "model": model,
        "firmware": firmware,
        "serial": serial,
        "lens": lens,
        "focal_length": focal_length,
        "aperture": aperture,
        "shutter": shutter,
        "stab": stab,
        "color_prof": color_prof,
        "protune": protune,
        "wb": wb,
        "sharp": sharp,
        "iso_range": iso_range,
        "ev_comp": ev_comp,
        "zoom": zoom_val,
        "orient": orient,
        "gps": gps,
        "software": software,
        "title": all_tags.get("title"),
        "artist": mp4_info.get("artist") or all_tags.get("artist"),
        "has_details": bool(raw_export or all_tags.get("title") or all_tags.get("artist") or mp4_info.get("artist")),
        "raw": raw_export,
    }

def _iter_mem_boxes(buf, start, end):
    pos = start
    while pos + 8 <= end:
        size, btype = struct.unpack_from(">I4s", buf, pos)
        hdr_len = 8
        if size == 1:
            if pos + 16 > end:
                break
            size = struct.unpack_from(">Q", buf, pos + 8)[0]
            hdr_len = 16
        elif size == 0:
            size = end - pos
        if size < hdr_len or pos + size > end:
            break
        yield btype, pos, pos + hdr_len, pos + size
        pos += size

def _patch_moov_chunk_offsets(buf, start, end, boundary, delta):
    pos = start
    while pos + 8 <= end:
        size, btype = struct.unpack_from(">I4s", buf, pos)
        hdr_len = 8
        if size == 1:
            if pos + 16 > end:
                break
            size = struct.unpack_from(">Q", buf, pos + 8)[0]
            hdr_len = 16
        elif size == 0:
            size = end - pos
        if size < hdr_len or pos + size > end:
            break
        c_start = pos + hdr_len
        c_end = pos + size
        if btype in (b"trak", b"mdia", b"minf", b"stbl"):
            _patch_moov_chunk_offsets(buf, c_start, c_end, boundary, delta)
        elif btype == b"stco" and c_start + 8 <= c_end:
            cnt = struct.unpack_from(">I", buf, c_start + 4)[0]
            if c_start + 8 + cnt * 4 <= c_end:
                for i in range(cnt):
                    off_pos = c_start + 8 + i * 4
                    off = struct.unpack_from(">I", buf, off_pos)[0]
                    if off >= boundary:
                        new_off = off + delta
                        if new_off < 0 or new_off > 0xFFFFFFFF:
                            raise OverflowError("stco 32-bit offset overflow")
                        struct.pack_into(">I", buf, off_pos, new_off)
        elif btype == b"co64" and c_start + 8 <= c_end:
            cnt = struct.unpack_from(">I", buf, c_start + 4)[0]
            if c_start + 8 + cnt * 8 <= c_end:
                for i in range(cnt):
                    off_pos = c_start + 8 + i * 8
                    off = struct.unpack_from(">Q", buf, off_pos)[0]
                    if off >= boundary:
                        new_off = off + delta
                        if new_off < 0:
                            raise OverflowError("co64 offset underflow")
                        struct.pack_into(">Q", buf, off_pos, new_off)
        pos += size

def _transplant_mp4_udta_and_uuid(src_file, dst_file):
    src_ext = os.path.splitext(src_file)[1].lower()
    if src_ext not in (".mp4", ".mov", ".m4v", ".360", ".lrv"):
        return False
    skip_udta = {b"free", b"skip", b"wide", b"meta", b"chpl", b"\xa9too", b"\xa9enc", b"WLOC", b"LOOP", b"SelO", b"AllF"}
    src_udta_children = []
    src_moov_uuids = []
    src_top_uuids = []
    try:
        src_len = os.path.getsize(src_file)
        with open(src_file, "rb") as sf:
            for bname, box_start, bstart, bend in _iter_mp4_boxes(sf, 0, src_len):
                if bname in ("uuid", "XMP_", "xml ") and (bend - box_start) <= 1048576:
                    sf.seek(box_start)
                    src_top_uuids.append(sf.read(bend - box_start))
                elif bname == "moov" and (bend - bstart) <= 33554432:
                    for mname, m_box_start, mstart, mend in _iter_mp4_boxes(sf, bstart, bend):
                        if mname == "udta" and (mend - mstart) <= 4194304:
                            for uname, _, ustart, uend in _iter_mp4_boxes(sf, mstart, mend):
                                ulen = uend - ustart
                                if ulen < 0 or ulen > 2097152:
                                    continue
                                fcc = uname.encode("latin1")
                                if fcc in skip_udta:
                                    continue
                                sf.seek(ustart)
                                payload = sf.read(ulen)
                                box_bytes = struct.pack(">I4s", 8 + len(payload), fcc) + payload
                                src_udta_children.append((fcc, box_bytes))
                        elif mname in ("uuid", "XMP_", "xml ") and (mend - m_box_start) <= 1048576:
                            sf.seek(m_box_start)
                            src_moov_uuids.append(sf.read(mend - m_box_start))
                        elif mname == "meta" and (mend - mstart) <= 1048576:
                            sf.seek(mstart)
                            pk = sf.read(min(8, mend - mstart))
                            sub_s = mstart + (4 if len(pk) >= 8 and pk[0:4] == b"\x00\x00\x00\x00" else 0)
                            for sname, s_box_start, sstart, send in _iter_mp4_boxes(sf, sub_s, mend):
                                if sname in ("uuid", "XMP_", "xml ") and (send - s_box_start) <= 1048576:
                                    sf.seek(s_box_start)
                                    src_moov_uuids.append(sf.read(send - s_box_start))
                        elif mname == "skip" and (mend - mstart) <= 1048576:
                            sf.seek(mstart)
                            sk_data = sf.read(mend - mstart)
                            if any(sig in sk_data for sig in (b"CNCV", b"CNMN", b"Exif", b"XMP", b"PANA", b"<NonRealTimeMeta")):
                                src_udta_children.append((b"CNTH" if b"CNTH" in sk_data else b"XMP_", struct.pack(">I4s", 8 + len(sk_data), b"CNTH" if b"CNTH" in sk_data else b"XMP_") + sk_data))
    except Exception:
        return False

    if not src_udta_children and not src_moov_uuids and not src_top_uuids:
        return False

    tmp_path = dst_file + ".meta_tmp"
    try:
        dst_len = os.path.getsize(dst_file)
        moov_loc = None
        dst_top_boxes = set()
        with open(dst_file, "rb") as df:
            for bname, box_start, bstart, bend in _iter_mp4_boxes(df, 0, dst_len):
                if bname in ("uuid", "XMP_", "xml ") and (bend - box_start) <= 1048576:
                    df.seek(box_start)
                    dst_top_boxes.add(df.read(bend - box_start))
                elif bname == "moov" and (bend - bstart) <= 67108864:
                    moov_loc = (box_start, bstart, bend)

            if not moov_loc:
                return False
            moov_box_start, moov_data_start, moov_box_end = moov_loc
            df.seek(moov_data_start)
            old_moov_body = df.read(moov_box_end - moov_data_start)

        new_moov_body = bytearray()
        has_udta = False
        added_any = False
        dst_moov_extra = set()

        for btype, _, c_start, c_end in _iter_mem_boxes(old_moov_body, 0, len(old_moov_body)):
            if btype in (b"uuid", b"XMP_", b"xml "):
                dst_moov_extra.add(bytes(old_moov_body[_:c_end]))

        for btype, c_box_start, c_start, c_end in _iter_mem_boxes(old_moov_body, 0, len(old_moov_body)):
            if btype == b"udta" and not has_udta:
                has_udta = True
                existing_fccs = set()
                udta_payload = bytearray()
                for ubtype, ub_start, u_cstart, u_cend in _iter_mem_boxes(old_moov_body, c_start, c_end):
                    existing_fccs.add(ubtype)
                    udta_payload.extend(old_moov_body[ub_start:u_cend])
                for fcc, box_bytes in src_udta_children:
                    if fcc not in existing_fccs:
                        udta_payload.extend(box_bytes)
                        existing_fccs.add(fcc)
                        added_any = True
                new_moov_body.extend(struct.pack(">I4s", 8 + len(udta_payload), b"udta"))
                new_moov_body.extend(udta_payload)
            else:
                new_moov_body.extend(old_moov_body[c_box_start:c_end])

        if not has_udta and src_udta_children:
            udta_payload = bytearray()
            seen_fccs = set()
            for fcc, box_bytes in src_udta_children:
                if fcc not in seen_fccs:
                    udta_payload.extend(box_bytes)
                    seen_fccs.add(fcc)
                    added_any = True
            new_moov_body.extend(struct.pack(">I4s", 8 + len(udta_payload), b"udta"))
            new_moov_body.extend(udta_payload)

        for ub in src_moov_uuids:
            if ub not in dst_moov_extra:
                new_moov_body.extend(ub)
                added_any = True

        extra_top = [tb for tb in src_top_uuids if tb not in dst_top_boxes]
        if not added_any and not extra_top:
            return False

        if added_any:
            if 8 + len(new_moov_body) <= 0xFFFFFFFF:
                new_moov_hdr = struct.pack(">I4s", 8 + len(new_moov_body), b"moov")
            else:
                new_moov_hdr = struct.pack(">I4sQ", 1, b"moov", 16 + len(new_moov_body))
            new_moov_box = bytearray(new_moov_hdr) + new_moov_body
            delta = len(new_moov_box) - (moov_box_end - moov_box_start)
            if delta != 0:
                _patch_moov_chunk_offsets(new_moov_box, len(new_moov_hdr), len(new_moov_box), moov_box_end, delta)

        with open(dst_file, "rb") as df, open(tmp_path, "wb") as tf:
            if added_any:
                rem = moov_box_start
                while rem > 0:
                    chunk = df.read(min(4194304, rem))
                    if not chunk:
                        break
                    tf.write(chunk)
                    rem -= len(chunk)
                tf.write(new_moov_box)
                df.seek(moov_box_end)
            while True:
                chunk = df.read(4194304)
                if not chunk:
                    break
                tf.write(chunk)
            for tb in extra_top:
                tf.write(tb)
            tf.flush()
        os.replace(tmp_path, dst_file)
        return True
    except Exception:
        return False
    finally:
        if os.path.exists(tmp_path):
            try:
                os.remove(tmp_path)
            except OSError:
                pass

def get_safe_output_folder(source_dir, dest_root):
    dest_root = os.path.expanduser(dest_root)
    base_name = os.path.basename(os.path.normpath(source_dir))
    if not base_name:
        base_name = "Encoded_Output"

    counter = 0
    while counter < 5000:
        cand_name = base_name if counter == 0 else f"{base_name} {counter}"
        cand_path = os.path.join(dest_root, cand_name)
        if os.path.abspath(cand_path) == os.path.abspath(source_dir) or os.path.exists(cand_path):
            counter += 1
            continue
        try:
            os.makedirs(cand_path, exist_ok=False)
            return cand_name
        except OSError:
            counter += 1
            continue
    return base_name

def normalize_audio_choice(val):
    v = str(val or "Auto").strip()
    vl = v.lower()
    if vl in ("none", "no audio", "remove", "remove audio", "mute", "off"):
        return "Remove Audio"
    if vl in ("lpcm", "lpcm 24-bit", "lpcm (24-bit)", "pcm", "24-bit lpcm", "24-bit pcm"):
        return "LPCM (24-bit)"
    if vl in ("copy", "copy (original)", "passthrough", "original"):
        return "Copy (Original)"
    if vl == "aac":
        return "AAC"
    return "Auto"

def get_settings_filename_tag(settings):
    if not settings:
        return ""
    c_raw = settings.get("codec", "HEVC")
    c_name = "HEVC" if "HEVC" in c_raw else ("H.264" if "H.264" in c_raw else c_raw)
    enc = settings.get("encoder", "AppleMediaEngine")
    codec_tag = f"{c_name} CPU" if enc == "CPU" else c_name
    parts = [codec_tag]
    chroma = settings.get("chroma", "")
    if chroma:
        clean_chroma = chroma.replace("-Bit", "bit").replace(":", "")
        parts.append(clean_chroma)
    res_tag = settings.get("resolution", "")
    if "4K DCI" in res_tag or "4096" in res_tag:
        parts.append("4K-DCI")
    elif "4K" in res_tag or "2160" in res_tag:
        parts.append("4K")
    elif "1080" in res_tag:
        parts.append("1080p")
    elif "720" in res_tag:
        parts.append("720p")
    fps_tag = settings.get("framerate", "")
    if fps_tag and fps_tag != "Original":
        parts.append(fps_tag.replace(" ", ""))
    aud_tag = normalize_audio_choice(settings.get("audio", "Auto"))
    if aud_tag == "Remove Audio":
        parts.append("NoAudio")
    elif aud_tag == "LPCM (24-bit)":
        parts.append("LPCM")
    elif aud_tag == "Copy (Original)":
        parts.append("AudioCopy")
    elif aud_tag == "AAC":
        parts.append("AAC")
    q = settings.get("quality")
    if q is not None:
        try:
            q_int = int(q)
            q_enc = settings.get("quality_encoder", enc)
            if enc == "AppleMediaEngine":
                vt_q = crf_to_vt(q_int) if q_enc == "CPU" else q_int
                parts.append(f"Q{vt_q}")
            else:
                crf_val = vt_to_crf(q_int) if q_enc == "AppleMediaEngine" else q_int
                parts.append(f"CRF{crf_val}")
        except Exception:
            pass
    dn = settings.get("denoise", False)
    if dn in ("light", "Denoise: Light"):
        parts.append("NR-L")
    elif dn:
        parts.append("NR")
    return " ".join(parts)

RESERVED_OUTPUT_PATHS = set()
RESERVED_PATHS_LOCK = threading.Lock()

def release_output_path(path):
    if path:
        with RESERVED_PATHS_LOCK:
            RESERVED_OUTPUT_PATHS.discard(os.path.abspath(path))

def is_valid_encoded_file(filepath):
    try:
        if not filepath or not os.path.isfile(filepath) or os.path.getsize(filepath) <= 0:
            return False
        res = subprocess.run(
            [FFPROBE_BIN, "-v", "error", "-show_format", "-show_streams", "-of", "json", filepath],
            capture_output=True, text=True, timeout=10
        )
        if res.returncode != 0 or not res.stdout.strip():
            return False
        data = json.loads(res.stdout)
        streams = data.get("streams", [])
        if not streams:
            return False
        dur = 0.0
        try:
            dur = float(data.get("format", {}).get("duration") or 0)
        except (ValueError, TypeError):
            dur = 0.0
        if dur <= 0:
            for s in streams:
                try:
                    dur = max(dur, float(s.get("duration") or 0))
                except (ValueError, TypeError):
                    pass
        return dur > 0.0
    except Exception:
        return False

def find_existing_output_folders(source_dir, dest_root):
    dest_root = os.path.expanduser(dest_root)
    if not os.path.isdir(dest_root):
        return []
    base_name = os.path.basename(os.path.normpath(source_dir)) or "Encoded_Output"
    src_abs = os.path.abspath(source_dir)
    matches = []
    try:
        for entry in os.listdir(dest_root):
            if entry == base_name or (entry.startswith(base_name + " ") and entry[len(base_name) + 1:].isdigit()):
                cand = os.path.join(dest_root, entry)
                if os.path.isdir(cand) and os.path.abspath(cand) != src_abs:
                    has_files = any(not fn.startswith(".") for _, _, fns in os.walk(cand) for fn in fns)
                    if has_files:
                        matches.append(entry)
    except Exception:
        pass
    matches.sort(key=lambda n: os.path.getmtime(os.path.join(dest_root, n)), reverse=True)
    return matches

def find_existing_encoded_match(target_dir, source_file, settings):
    if not os.path.isdir(target_dir):
        return None
    stem, _ = os.path.splitext(os.path.basename(source_file))
    stems = []
    if settings and settings.get("tag_settings", False):
        tag = get_settings_filename_tag(settings)
        if tag:
            stems.append(f"{stem} [{tag.strip()}]")
    stems.append(stem)
    src_abs = os.path.abspath(source_file)
    for s in stems:
        for ext in (".mov", ".mp4", ".MOV", ".MP4"):
            cand = os.path.join(target_dir, f"{s}{ext}")
            if os.path.isfile(cand) and os.path.abspath(cand) != src_abs:
                return cand
    return None

def generate_safe_output_path(source_file, dest_folder, rel_dir="", ext=".mp4", suffix="", replace_corrupt=False):
    dest_folder = os.path.expanduser(dest_folder)
    target_dir = os.path.join(dest_folder, rel_dir) if rel_dir else dest_folder
    os.makedirs(target_dir, exist_ok=True)
    file_stem, _ = os.path.splitext(os.path.basename(source_file))
    if suffix:
        file_stem = f"{file_stem} [{suffix.strip()}]"

    with RESERVED_PATHS_LOCK:
        counter = 0
        while counter < 5000:
            candidate = os.path.join(target_dir, f"{file_stem}{ext}") if counter == 0 else os.path.join(target_dir, f"{file_stem} {counter}{ext}")
            abs_cand = os.path.abspath(candidate)
            if os.path.abspath(source_file) == abs_cand:
                counter += 1
                continue

            if abs_cand not in RESERVED_OUTPUT_PATHS:
                if not os.path.exists(candidate):
                    RESERVED_OUTPUT_PATHS.add(abs_cand)
                    return candidate, abs_cand
                elif replace_corrupt and counter == 0 and not is_valid_encoded_file(candidate):
                    try:
                        os.remove(candidate)
                    except OSError:
                        pass
                    if not os.path.exists(candidate):
                        RESERVED_OUTPUT_PATHS.add(abs_cand)
                        return candidate, abs_cand
            counter += 1
    raise RuntimeError(f"Could not generate safe output path in {target_dir}")

ctk.set_appearance_mode("dark")
ctk.set_default_color_theme("dark-blue")

BG_MAIN = "#080808"
CARD_BG = "#121212"
CARD_BORDER = "#1e1e1e"
TEXT_PRIMARY = "#dedede"
TEXT_MUTED = "#828282"
ACCENT_BLUE = "#46748A"
ACCENT_BLUE_HOVER = "#5b96b3"
NEUTRAL_BTN = "#1a1a1a"
NEUTRAL_BTN_HOVER = "#262626"
DEFAULT_THEME_COLOR = "#46748A"
ULTRA_BG = "#0f191e"
ULTRA_BG_HOVER = "#16252c"
ULTRA_BORDER = "#1c2e37"
ULTRA_TEXT = "#46748A"
ULTRA_TEXT_HOVER = "#5b96b3"
DONE_GREEN = "#30d158"
DONE_BG = "#0a2618"
DONE_BORDER = "#184a2b"
HOLD_TEXT = "#91afbd"
HOLD_BG = "#0e171b"
HOLD_BG_HOVER = "#132026"
HOLD_BORDER = "#1a2c34"

def apply_theme_colors(hex_code):
    global ULTRA_BG, ULTRA_BG_HOVER, ULTRA_BORDER, ULTRA_TEXT, ULTRA_TEXT_HOVER
    global HOLD_TEXT, HOLD_BG, HOLD_BG_HOVER, HOLD_BORDER
    try:
        h = hex_code.lstrip('#')
        if len(h) == 6:
            r, g, b = int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)
            ULTRA_TEXT = f"#{h}"
            ULTRA_TEXT_HOVER = f"#{min(255, int(r * 1.3)):02x}{min(255, int(g * 1.3)):02x}{min(255, int(b * 1.3)):02x}"
            ULTRA_BG = f"#{int(r * 0.22):02x}{int(g * 0.22):02x}{int(b * 0.22):02x}"
            ULTRA_BG_HOVER = f"#{int(r * 0.32):02x}{int(g * 0.32):02x}{int(b * 0.32):02x}"
            ULTRA_BORDER = f"#{int(r * 0.40):02x}{int(g * 0.40):02x}{int(b * 0.40):02x}"
            HOLD_TEXT = f"#{min(255, int(r * 0.65 + 100)):02x}{min(255, int(g * 0.65 + 100)):02x}{min(255, int(b * 0.65 + 100)):02x}"
            HOLD_BG = f"#{int(r * 0.20):02x}{int(g * 0.20):02x}{int(b * 0.20):02x}"
            HOLD_BG_HOVER = f"#{int(r * 0.28):02x}{int(g * 0.28):02x}{int(b * 0.28):02x}"
            HOLD_BORDER = f"#{int(r * 0.38):02x}{int(g * 0.38):02x}{int(b * 0.38):02x}"
    except Exception:
        pass

def load_saved_theme():
    try:
        if os.path.exists(THEME_FILE):
            with open(THEME_FILE, "r", encoding="utf-8") as f:
                c = f.read().strip()
                if c and c.lower() != "#f5a623":
                    apply_theme_colors(c)
                    return
    except Exception:
        pass
    apply_theme_colors(DEFAULT_THEME_COLOR)

load_saved_theme()

# ============================================================
# 120 FPS UNIVERSAL SUB-PIXEL QUARTZ KINETIC SCROLL ENGINE
# ============================================================
class QuartzKineticScroller:
    def __init__(self, get_view_metrics, set_view_fraction, after_fn, cancel_after_fn=None, smooth_time=0.08, **kwargs):
        self.get_view_metrics = get_view_metrics
        self.set_view_fraction = set_view_fraction
        self.after_fn = after_fn
        self.cancel_after_fn = cancel_after_fn
        self.smooth_time = smooth_time

        self.current_y = 0.0
        self.target_y = 0.0
        self.velocity = 0.0
        self.is_animating = False
        self.last_frame_time = 0.0
        self._anim_job = None

    def sync_position(self):
        if self.is_animating:
            return
        if self._anim_job and self.cancel_after_fn:
            try:
                self.cancel_after_fn(self._anim_job)
            except Exception:
                pass
            self._anim_job = None

        metrics = self.get_view_metrics()
        if metrics:
            view_h, total_h, frac = metrics
            max_scroll = max(0.0, total_h - view_h)
            self.current_y = max(0.0, min(max_scroll, frac * total_h))
            self.target_y = self.current_y
            self.velocity = 0.0
            if total_h > 0:
                clamped_frac = self.current_y / total_h
                if abs(frac - clamped_frac) > 0.001:
                    self.set_view_fraction(clamped_frac)

    def handle_wheel_input(self, delta_input):
        metrics = self.get_view_metrics()
        if not metrics:
            return
        view_h, total_h, frac = metrics
        if total_h <= view_h or total_h <= 0:
            return

        max_scroll_px = total_h - view_h

        if not self.is_animating:
            self.current_y = max(0.0, min(max_scroll_px, frac * total_h))
            self.target_y = self.current_y
            self.velocity = 0.0

        if abs(delta_input) >= 60:
            norm = delta_input / 120.0
        else:
            norm = delta_input

        magnitude = abs(norm)
        accel = min(4.2, 1.0 + (magnitude * 0.12))
        impulse = -math.copysign((magnitude ** 1.18) * 7.0 * accel, norm)

        self.target_y = max(0.0, min(max_scroll_px, self.target_y + impulse))

        if not self.is_animating:
            self.is_animating = True
            self.last_frame_time = time.perf_counter()
            self._physics_step()

    def _physics_step(self):
        self._anim_job = None
        try:
            metrics = self.get_view_metrics()
            if not metrics:
                self.is_animating = False
                return

            view_h, total_h, frac = metrics
            if total_h <= view_h or total_h <= 0:
                self.is_animating = False
                self.set_view_fraction(0.0)
                return

            max_scroll_px = max(0.0, total_h - view_h)
            self.target_y = max(0.0, min(max_scroll_px, self.target_y))

            now = time.perf_counter()
            dt = min(0.05, max(0.001, now - self.last_frame_time))
            self.last_frame_time = now

            omega = 2.0 / max(0.03, self.smooth_time)
            x = omega * dt
            exp = 1.0 / (1.0 + x + 0.48 * x * x + 0.235 * x * x * x)
            change = self.current_y - self.target_y
            temp = (self.velocity + omega * change) * dt
            self.velocity = (self.velocity - omega * temp) * exp
            next_y = self.target_y + (change + temp) * exp

            if abs(self.target_y - next_y) < 0.4 and abs(self.velocity) < 16.0:
                self.current_y = self.target_y
                self.velocity = 0.0
                if total_h > 0:
                    self.set_view_fraction(self.current_y / total_h)
                self.is_animating = False
            else:
                self.current_y = max(0.0, min(max_scroll_px, next_y))
                if total_h > 0:
                    self.set_view_fraction(self.current_y / total_h)
                self._anim_job = self.after_fn(8, self._physics_step)
        except Exception:
            self.is_animating = False

# ============================================================
# SPLIT VALUE LABEL (LARGE BOLD NUMBER + SUBTLE DESCRIPTOR)
# ============================================================
class SplitValueLabel(ctk.CTkFrame):
    def __init__(self, master, width=235, **kwargs):
        super().__init__(master, fg_color="transparent", width=width, height=24)
        self.pack_propagate(False)
        self.lbl_num = ctk.CTkLabel(
            self, text="", font=ctk.CTkFont(family="SF Pro Text", size=14, weight="bold"),
            text_color=TEXT_PRIMARY, cursor="hand2"
        )
        self.lbl_num.pack(side="left")
        self.lbl_desc = ctk.CTkLabel(
            self, text="", font=ctk.CTkFont(family="SF Pro Text", size=12, weight="normal"),
            text_color=TEXT_MUTED, cursor="hand2"
        )
        self.lbl_desc.pack(side="left", padx=(4, 0), pady=(2, 0))

    def configure(self, **kwargs):
        if "text" in kwargs:
            txt = str(kwargs.pop("text"))
            if " (" in txt:
                parts = txt.split(" (", 1)
                self.lbl_num.configure(text=parts[0])
                self.lbl_desc.configure(text="(" + parts[1])
            elif " " in txt:
                parts = txt.split(" ", 1)
                self.lbl_num.configure(text=parts[0])
                self.lbl_desc.configure(text=parts[1])
            else:
                self.lbl_num.configure(text=txt)
                self.lbl_desc.configure(text="")
        if kwargs:
            super().configure(**kwargs)

    def bind(self, sequence=None, func=None, add="+"):
        add_val = "+" if add is None else add
        super().bind(sequence, func, add_val)
        self.lbl_num.bind(sequence, func, add_val)
        self.lbl_desc.bind(sequence, func, add_val)

    def cget(self, key):
        if key == "text":
            return f"{self.lbl_num.cget('text')} {self.lbl_desc.cget('text')}".strip()
        return super().cget(key)

def blend_hex(fg_hex, bg_hex, alpha):
    try:
        alpha = max(0.0, min(1.0, float(alpha)))
        if alpha >= 0.999: return fg_hex
        if alpha <= 0.001: return bg_hex
        fg = str(fg_hex).lstrip("#")
        bg = str(bg_hex).lstrip("#")
        if len(fg) != 6 or len(bg) != 6: return fg_hex
        r1, g1, b1 = int(fg[0:2], 16), int(fg[2:4], 16), int(fg[4:6], 16)
        r2, g2, b2 = int(bg[0:2], 16), int(bg[2:4], 16), int(bg[4:6], 16)
        r = int(r1 * alpha + r2 * (1.0 - alpha))
        g = int(g1 * alpha + g2 * (1.0 - alpha))
        b = int(b1 * alpha + b2 * (1.0 - alpha))
        return f"#{min(255, max(0, r)):02x}{min(255, max(0, g)):02x}{min(255, max(0, b)):02x}"
    except Exception:
        return fg_hex

# ============================================================
# 120 FPS ULTRA-PERFORMANCE QUARTZ ACTIVE JOBS CANVAS
# ============================================================

class QuartzActiveJobsCanvas(tk.Canvas):
    CARD_H = 34
    CARD_GAP = 4
    ROW_STEP = 38

    def __init__(self, master, on_layout_needed=None, on_job_done_ui=None, **kwargs):
        super().__init__(master, bg=CARD_BG, bd=0, highlightthickness=0, relief="flat", **kwargs)
        self.jobs = {}
        self.job_order = []
        self.on_layout_needed = on_layout_needed
        self.on_job_done_ui = on_job_done_ui
        self._anim_job = None
        self._last_tween_time = 0.0
        self.is_paused = False
        self.scroller = QuartzKineticScroller(
            get_view_metrics=self._get_scroll_metrics,
            set_view_fraction=self.yview_moveto,
            after_fn=self.after,
            cancel_after_fn=self.after_cancel
        )
        self._font_title = tkfont.Font(family="SF Pro Text", size=10, weight="bold")
        self._font_metrics = tkfont.Font(family="SF Mono", size=9)
        self.bind("<Configure>", self._on_resize)

    def _get_scroll_metrics(self):
        sr = self.cget("scrollregion")
        if not sr: return None
        try:
            parts = [float(p) for p in str(sr).split()]
            total_h = parts[3] - parts[1]
        except Exception:
            return None
        view_h = float(self.winfo_height())
        if total_h <= 0 or view_h <= 0: return None
        return (view_h, total_h, self.yview()[0])

    def handle_wheel_input(self, delta_input):
        self.scroller.handle_wheel_input(delta_input)

    def set_paused(self, paused):
        paused = bool(paused)
        if self.is_paused != paused:
            self.is_paused = paused
            self.redraw_all()

    def _get_progress_color(self):
        """Generates a soft, faded accent tint (20% opacity blend over #161616) ensuring high text contrast."""
        try:
            h = ULTRA_TEXT.lstrip('#')
            r, g, b = int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)
            fr = int(22 + r * 0.20)
            fg = int(22 + g * 0.20)
            fb = int(22 + b * 0.20)
            return f"#{min(255, fr):02x}{min(255, fg):02x}{min(255, fb):02x}"
        except Exception:
            return "#1e2c33"

    def _get_progress_rect_params(self, x1, y1, x2, y2, fill_x, radius=8):
        """Constructs an ultra-smooth rounded progress rect matching the card's native corner curvature."""
        if fill_x <= x1 + 0.5:
            return None, 0.0
        r = max(1.0, min(float(radius), (x2 - x1) / 2.0, (y2 - y1) / 2.0))
        stroke_w = r * 2.0
        cx1 = x1 + r
        cy1 = y1 + r
        cy2 = y2 - r
        cx2 = max(cx1, min(float(x2 - r), fill_x - r))
        return [cx1, cy1, cx2, cy1, cx2, cy2, cx1, cy2], stroke_w

    def _start_tween(self):
        if self._anim_job is None:
            self._last_tween_time = time.perf_counter()
            self._tween_step()

    def _tween_step(self):
        """Critically damped spring tweening & smooth exit fade/collapse interpolation."""
        self._anim_job = None
        if not self.winfo_ismapped():
            removed_any = False
            for iid in list(self.job_order):
                job = self.jobs.get(iid)
                if not job:
                    continue
                if job.get("state") in ("holding", "fading", "dead"):
                    if job.get("is_complete") and not job.get("is_done_ui"):
                        job["is_done_ui"] = True
                        if getattr(self, "on_job_done_ui", None):
                            try: self.on_job_done_ui(iid)
                            except Exception: pass
                    self.jobs.pop(iid, None)
                    self.job_order.remove(iid)
                    removed_any = True
                else:
                    job["cur_pct"] = job.get("target_pct", 0.0)
                    job["velocity"] = 0.0
            if removed_any and self.on_layout_needed:
                try: self.on_layout_needed()
                except Exception: pass
            return

        now = time.perf_counter()
        dt = min(0.1, max(0.001, now - self._last_tween_time))
        self._last_tween_time = now

        still_animating = False
        needs_full_redraw = False
        dead_ids = []

        for iid in list(self.job_order):
            job = self.jobs.get(iid)
            if not job: continue

            state = job.get("state", "active")

            if state == "holding":
                still_animating = True
                if job.get("cur_pct", 0.0) < 99.95:
                    job["hold_start"] = now
                    if "metrics_fade_start" in job:
                        job["metrics_fade_start"] = now
                elif (now - job.get("hold_start", now)) >= job.get("hold_duration", 0.85):
                    job["state"] = "fading"
                    job["fade_start"] = now
                    needs_full_redraw = True
            elif state == "fading":
                still_animating = True
                needs_full_redraw = True
                elapsed = now - job.get("fade_start", now)
                dur = job.get("exit_duration", 0.38)
                p = min(1.0, elapsed / dur) if dur > 0 else 1.0

                ease_p = p * p * (3.0 - 2.0 * p)
                job["alpha"] = max(0.0, 1.0 - min(1.0, p * 1.25))
                job["height_factor"] = max(0.0, 1.0 - ease_p)

                if p >= 1.0:
                    job["state"] = "dead"
                    dead_ids.append(iid)

            if state in ("active", "holding"):
                target = job.get("target_pct", 0.0)
                cur = job.get("cur_pct", 0.0)
                vel = job.get("velocity", 0.0)

                if abs(target - cur) > 0.12 or abs(vel) > 0.5:
                    omega = 2.0 / 0.22
                    x = omega * dt
                    exp = 1.0 / (1.0 + x + 0.48 * x * x + 0.235 * x * x * x)
                    change = cur - target
                    temp = (vel + omega * change) * dt
                    new_vel = (vel - omega * temp) * exp
                    new_cur = target + (change + temp) * exp

                    if abs(target - new_cur) < 0.12 and abs(new_vel) < 0.5:
                        new_cur = target
                        new_vel = 0.0
                    else:
                        still_animating = True

                    job["cur_pct"] = new_cur
                    job["velocity"] = new_vel
                    if not needs_full_redraw:
                        self._update_job_pbar(iid, new_cur)
                elif cur != target:
                    job["cur_pct"] = target
                    job["velocity"] = 0.0
                    if not needs_full_redraw:
                        self._update_job_pbar(iid, target)

                if job.get("is_complete") and job.get("cur_pct", 0.0) >= 99.95 and not job.get("is_done_ui"):
                    job["is_done_ui"] = True
                    job["hold_start"] = now
                    job["metrics_fade_start"] = now
                    if not needs_full_redraw:
                        self._update_job_pbar(iid, 100.0)
                    if getattr(self, "on_job_done_ui", None):
                        try: self.on_job_done_ui(iid)
                        except Exception: pass

            if job.get("is_done_ui") and "metrics_fade_start" in job:
                try:
                    elapsed_mf = now - job["metrics_fade_start"]
                    mf_dur = 0.40
                    mf_p = min(1.0, max(0.0, elapsed_mf / mf_dur))
                    if mf_p < 1.0:
                        still_animating = True
                    card_alpha = job.get("alpha", 1.0)
                    if mf_p <= 0.40:
                        fade_alpha = max(0.0, 1.0 - (mf_p / 0.40))
                        cur_txt = job.get("old_metrics", "")
                    else:
                        fade_alpha = min(1.0, (mf_p - 0.40) / 0.60)
                        cur_txt = job.get("done_metrics", "Completed")
                    eff_alpha = fade_alpha * card_alpha
                    txt_col = blend_hex("#9ea8ad", DONE_BG, eff_alpha)
                    self.itemconfig(f"metrics_{iid}", text=cur_txt, fill=txt_col)
                    if not needs_full_redraw:
                        pct_col = blend_hex(DONE_GREEN, CARD_BG, card_alpha)
                        self.itemconfig(f"pct_{iid}", text="100%", fill=pct_col)
                except tk.TclError:
                    pass

        if dead_ids:
            for di in dead_ids:
                self.jobs.pop(di, None)
                if di in self.job_order:
                    self.job_order.remove(di)
            needs_full_redraw = True
            if self.on_layout_needed:
                try: self.on_layout_needed()
                except Exception: pass

        if needs_full_redraw:
            self.redraw_all()

        if still_animating:
            is_exit_anim = any(
                self.jobs.get(iid, {}).get("state") in ("holding", "fading")
                for iid in self.job_order
            )
            self._anim_job = self.after(16 if is_exit_anim else 66, self._tween_step)

    def _update_job_pbar(self, item_id, pct):
        if not self.winfo_ismapped():
            return
        job = self.jobs.get(item_id)
        if not job or "bounds" not in job: return
        x1, y1, x2, y2 = job["bounds"]
        w = x2 - x1
        fill_x = x1 + max(0.0, min(w, w * (pct / 100.0)))
        card_h = y2 - y1
        rad = max(1.0, min(8.0, card_h / 2.0))
        pts, stroke_w = self._get_progress_rect_params(x1, y1, x2, y2, fill_x, radius=rad)
        tag = f"pbar_fill_{item_id}"
        if not pts:
            if not job.get("_last_pbar_hidden", False):
                try:
                    self.itemconfigure(tag, state="hidden")
                    job["_last_pbar_hidden"] = True
                    job["_last_fill_x"] = -999.0
                except tk.TclError:
                    pass
            return
        try:
            is_done = (job.get("is_complete", False) or job.get("is_done_ui", False)) and (pct >= 99.95)
            alpha = job.get("alpha", 1.0)
            p_col = blend_hex(DONE_BG, CARD_BG, alpha) if is_done else blend_hex(HOLD_BG if self.is_paused else self._get_progress_color(), CARD_BG, alpha)
            exists = job.get("_pbar_exists")
            if exists is None:
                exists = bool(self.find_withtag(tag))
            bar_moved = False
            if not exists:
                self.create_polygon(
                    pts, fill=p_col, outline=p_col, width=stroke_w,
                    joinstyle=tk.ROUND, state="normal",
                    tags=("pbar_fill", tag)
                )
                if self.find_withtag(f"card_{item_id}"):
                    self.tag_raise(tag, f"card_{item_id}")
                for text_tag in (f"title_{item_id}", f"metrics_{item_id}", f"pct_{item_id}"):
                    if self.find_withtag(text_tag):
                        self.tag_raise(text_tag)
                job["_pbar_exists"] = True
                job["_last_fill_x"] = fill_x
                job["_last_pbar_col"] = p_col
                job["_last_pbar_hidden"] = False
                bar_moved = True
            else:
                last_fx = job.get("_last_fill_x", -999.0)
                was_hidden = job.get("_last_pbar_hidden", False)
                if abs(fill_x - last_fx) >= 1.5 or was_hidden or (is_done and last_fx < x2 - 0.5):
                    self.coords(tag, *pts)
                    job["_last_fill_x"] = fill_x
                    bar_moved = True
                if job.get("_last_pbar_col") != p_col or was_hidden:
                    self.itemconfigure(tag, fill=p_col, outline=p_col, width=stroke_w, joinstyle=tk.ROUND, state="normal")
                    job["_last_pbar_col"] = p_col
                    job["_last_pbar_hidden"] = False
                    bar_moved = True

            if bar_moved or is_done or pct == job.get("target_pct"):
                disp_pct_str = f"{min(99.9, pct):.1f}%" if not is_done else "100%"
                pct_col = blend_hex(DONE_GREEN if is_done else (HOLD_TEXT if self.is_paused else ULTRA_TEXT), CARD_BG, alpha)
                if job.get("_last_disp_pct") != disp_pct_str or job.get("_last_pct_col") != pct_col:
                    self.itemconfig(f"pct_{item_id}", text=disp_pct_str, fill=pct_col)
                    job["_last_disp_pct"] = disp_pct_str
                    job["_last_pct_col"] = pct_col
        except tk.TclError:
            pass

    def start_job(self, item_id, display_title, tag):
        if item_id not in self.jobs:
            self.job_order.append(item_id)
        self.jobs[item_id] = {
            "id": item_id, "title": display_title, "tag": tag,
            "target_pct": 0.0, "cur_pct": 0.0, "velocity": 0.0,
            "t_str": "00:00 / --:--", "s_str": "0.0x", "f_str": "0 fps", "eta_str": "ETA: --:--",
            "state": "active", "alpha": 1.0, "height_factor": 1.0, "is_complete": False
        }
        self.redraw_all()

    def update_progress(self, item_id, pct, t_str, s_str, f_str, eta_str):
        job = self.jobs.get(item_id)
        if not job or job.get("state") in ("holding", "fading", "dead"): return
        clean_t = t_str.replace("Time: ", "").strip()
        clean_s = s_str.replace("Speed: ", "").strip()
        clean_f = f_str.replace("FPS: ", "").strip() + (" fps" if not f_str.endswith("fps") else "")
        target_p = max(0.0, min(100.0, float(pct)))
        job.update({
            "target_pct": target_p,
            "t_str": clean_t, "s_str": clean_s, "f_str": clean_f, "eta_str": eta_str
        })
        if target_p < job.get("cur_pct", 0.0) - 4.0:
            job["cur_pct"] = target_p
            job["velocity"] = 0.0
            self._update_job_pbar(item_id, target_p)
        if not job.get("is_complete") and not job.get("is_done_ui"):
            job["old_metrics"] = f"{clean_t}  •  {clean_s}  •  {clean_f}  •  {eta_str}"
            job["done_metrics"] = f"{clean_t}  •  Completed" if clean_t else "Completed"
        is_mapped = self.winfo_ismapped()
        if is_mapped and not job.get("is_done_ui"):
            metrics_txt = f"{clean_t}  •  Paused" if self.is_paused else f"{clean_t}  •  {clean_s}  •  {clean_f}  •  {eta_str}"
            if job.get("_last_metrics_txt") != metrics_txt:
                try:
                    if self.find_withtag(f"metrics_{item_id}"):
                        self.itemconfig(f"metrics_{item_id}", text=metrics_txt)
                        job["_last_metrics_txt"] = metrics_txt
                except tk.TclError:
                    pass
        if not is_mapped:
            job["cur_pct"] = target_p
            job["velocity"] = 0.0
        elif abs(target_p - job.get("cur_pct", 0.0)) >= 0.25 or self._anim_job is not None:
            self._start_tween()
        else:
            job["cur_pct"] = target_p
            job["velocity"] = 0.0
            self._update_job_pbar(item_id, target_p)

    def end_job(self, item_id, completed=True):
        job = self.jobs.get(item_id)
        if not job:
            if item_id in self.job_order:
                self.job_order.remove(item_id)
            self.redraw_all()
            if completed and getattr(self, "on_job_done_ui", None):
                try: self.on_job_done_ui(item_id)
                except Exception: pass
            return

        if job.get("state") in ("holding", "fading", "dead"):
            return

        if not self.winfo_ismapped():
            self.jobs.pop(item_id, None)
            if item_id in self.job_order:
                self.job_order.remove(item_id)
            if completed and getattr(self, "on_job_done_ui", None):
                try: self.on_job_done_ui(item_id)
                except Exception: pass
            return

        now = time.perf_counter()
        if completed:
            job["is_complete"] = True
            job["target_pct"] = 100.0
            clean_t = job.get("t_str", "")
            clean_s = job.get("s_str", "")
            clean_f = job.get("f_str", "")
            clean_eta = job.get("eta_str", "")
            job["old_metrics"] = f"{clean_t}  •  {clean_s}  •  {clean_f}  •  {clean_eta}" if (clean_s or clean_f) else (f"{clean_t}  •  Completed" if clean_t else "Completed")
            job["done_metrics"] = f"{clean_t}  •  Completed" if clean_t else "Completed"
            job["state"] = "holding"
            job["hold_duration"] = 0.85
            job["exit_duration"] = 0.38
            if job.get("cur_pct", 0.0) >= 99.95:
                job["is_done_ui"] = True
                job["hold_start"] = now
                job["metrics_fade_start"] = now
                self.redraw_all()
                if getattr(self, "on_job_done_ui", None):
                    try: self.on_job_done_ui(item_id)
                    except Exception: pass
            else:
                job["hold_start"] = now
        else:
            job["state"] = "fading"
            job["fade_start"] = now
            job["exit_duration"] = 0.18
            self.redraw_all()
        self._start_tween()

    def job_count(self):
        return len([iid for iid in self.job_order if self.jobs.get(iid, {}).get("state") != "dead"])

    def _draw_rounded_rect(self, x1, y1, x2, y2, radius=8, **kwargs):
        r = max(1.0, min(float(radius), (x2 - x1) / 2.0, (y2 - y1) / 2.0))
        fill_col = kwargs.get("fill")
        border_col = kwargs.get("outline")
        border_w = max(1, int(round(float(kwargs.get("width", 1.0) or 1.0))))
        tags = kwargs.get("tags")

        has_border = bool(border_col and border_col != "" and border_col != fill_col and border_w > 0)

        if has_border:
            cx1, cy1 = x1 + r, y1 + r
            cx2, cy2 = x2 - r, y2 - r
            if cx2 < cx1:
                cx1 = cx2 = (x1 + x2) / 2.0
            if cy2 < cy1:
                cy1 = cy2 = (y1 + y2) / 2.0
            self.create_polygon(
                cx1, cy1, cx2, cy1, cx2, cy2, cx1, cy2,
                fill=border_col, outline=border_col, width=r * 2.0,
                joinstyle=tk.ROUND, tags=tags
            )

            inner_r = max(0.5, r - border_w)
            bw = r - inner_r
            ix1, iy1 = x1 + bw, y1 + bw
            ix2, iy2 = x2 - bw, y2 - bw
            icx1, icy1 = ix1 + inner_r, iy1 + inner_r
            icx2, icy2 = ix2 - inner_r, iy2 - inner_r
            if icx2 < icx1:
                icx1 = icx2 = (ix1 + ix2) / 2.0
            if icy2 < icy1:
                icy1 = icy2 = (iy1 + icy2) / 2.0
            return self.create_polygon(
                icx1, icy1, icx2, icy1, icx2, icy2, icx1, icy2,
                fill=fill_col, outline=fill_col, width=inner_r * 2.0,
                joinstyle=tk.ROUND, tags=tags
            )
        else:
            col = fill_col or border_col or "#000000"
            cx1, cy1 = x1 + r, y1 + r
            cx2, cy2 = x2 - r, y2 - r
            if cx2 < cx1:
                cx1 = cx2 = (x1 + x2) / 2.0
            if cy2 < cy1:
                cy1 = cy2 = (y1 + y2) / 2.0
            return self.create_polygon(
                cx1, cy1, cx2, cy1, cx2, cy2, cx1, cy2,
                fill=col, outline=col, width=r * 2.0,
                joinstyle=tk.ROUND, tags=tags
            )

    def redraw_all(self):
        self.delete("all")
        w = max(200, self.winfo_width())
        total_items = len(self.job_order)
        content_h = sum(self.ROW_STEP * self.jobs.get(iid, {}).get("height_factor", 1.0) for iid in self.job_order)
        total_h = max(1, int(round(content_h)) + 4)
        self.configure(scrollregion=(0, 0, w, total_h))
        if total_items == 0:
            try: ch = float(self.cget("height"))
            except Exception: ch = 40.0
            h = max(ch, float(self.winfo_height()))
            self.create_text(w / 2, h / 2, text="No active encodes", fill=TEXT_MUTED, font=("SF Pro Text", 11), tags="placeholder")
            if not self.scroller.is_animating:
                self.scroller.sync_position()
            return

        base_p_col = self._get_progress_color()
        cur_y = 3.0

        for iid in list(self.job_order):
            job = self.jobs.get(iid)
            if not job: continue

            h_factor = job.get("height_factor", 1.0)
            if h_factor <= 0.005:
                continue

            alpha = job.get("alpha", 1.0)
            card_h = self.CARD_H * h_factor
            y1 = cur_y
            y2 = y1 + card_h
            x1, x2 = 4, w - 4
            job["bounds"] = (x1, y1, x2, y2)
            cur_y += self.ROW_STEP * h_factor

            cur_pct = job.get("cur_pct", 0.0)
            target_pct = job.get("target_pct", 0.0)

            bg_target = CARD_BG
            sh1_col = blend_hex("#090a0d", bg_target, alpha)
            sh2_col = blend_hex("#07080a", bg_target, alpha)
            sh3_col = blend_hex("#050507", bg_target, alpha)
            card_bg = blend_hex("#161616", bg_target, alpha)

            is_comp = (job.get("is_complete", False) or job.get("is_done_ui", False)) and (cur_pct >= 99.95)
            if is_comp:
                p_col = blend_hex(DONE_BG, bg_target, alpha)
            elif self.is_paused:
                p_col = blend_hex(HOLD_BG, bg_target, alpha)
            else:
                p_col = blend_hex(base_p_col, bg_target, alpha)

            rad = max(1.0, min(8.0, card_h / 2.0))

            # 1. Drop shadow
            if alpha > 0.08 and card_h > 8:
                self._draw_rounded_rect(x1, y1 + 1, x2, y2 + 2, radius=rad, fill=sh2_col, outline="", tags=("shadow", f"shadow_{iid}"))

            # 2. Card base background
            self._draw_rounded_rect(x1, y1, x2, y2, radius=rad, fill=card_bg, outline="", width=0, tags=("card", f"card_{iid}"))

            # 3. Full-width faded progress fill BEHIND text
            fill_x = x1 + (x2 - x1) * (cur_pct / 100.0)
            pts, stroke_w = self._get_progress_rect_params(x1, y1, x2, y2, fill_x, radius=rad)
            dummy_pts = [x1, y1, x1, y1, x1, y1, x1, y1]
            self.create_polygon(
                pts if pts else dummy_pts,
                fill=p_col, outline=p_col,
                width=stroke_w if pts else 0,
                joinstyle=tk.ROUND,
                state="normal" if pts else "hidden",
                tags=("pbar_fill", f"pbar_fill_{iid}")
            )
            job["_pbar_exists"] = True
            job["_last_fill_x"] = fill_x if pts else -999.0
            job["_last_pbar_hidden"] = (not pts)
            job["_last_pbar_col"] = p_col
            job.pop("_last_disp_pct", None)
            job.pop("_last_pct_col", None)
            job.pop("_last_metrics_txt", None)

            # 4. Text & Metrics drawn on top, vertically centered
            if alpha > 0.12 and card_h > 12:
                tag_str = f"[{job['tag']}] " if job.get("tag") else ""
                raw_title = f"{tag_str}{job['title']}"
                disp_pct = cur_pct if not is_comp else 100.0
                cy = (y1 + y2) / 2

                pct_col_raw = DONE_GREEN if is_comp else (HOLD_TEXT if self.is_paused else ULTRA_TEXT)
                pct_col = blend_hex(pct_col_raw, bg_target, alpha)
                pct_x = x2 - 12
                metrics_x = pct_x - 52
                disp_pct_str = "100%" if is_comp else f"{disp_pct:.1f}%"
                self.create_text(pct_x, cy, text=disp_pct_str, fill=pct_col, anchor="e", font=("SF Pro Text", 10, "bold"), tags=("pct", f"pct_{iid}"))
                job["_last_disp_pct"] = disp_pct_str
                job["_last_pct_col"] = pct_col

                if is_comp:
                    if "metrics_fade_start" in job:
                        elapsed_mf = time.perf_counter() - job["metrics_fade_start"]
                        mf_p = min(1.0, max(0.0, elapsed_mf / 0.40))
                        if mf_p <= 0.40:
                            fade_alpha = max(0.0, 1.0 - (mf_p / 0.40))
                            metrics_txt = job.get("old_metrics", "")
                        else:
                            fade_alpha = min(1.0, (mf_p - 0.40) / 0.60)
                            metrics_txt = job.get("done_metrics", "Completed")
                        metrics_col = blend_hex(blend_hex("#9ea8ad", DONE_BG, fade_alpha), bg_target, alpha)
                    else:
                        clean_t = job.get("t_str", "")
                        metrics_txt = f"{clean_t}  •  Completed" if clean_t else "Completed"
                        metrics_col = blend_hex("#9ea8ad", bg_target, alpha)
                else:
                    if self.is_paused:
                        clean_t = job.get("t_str", "")
                        metrics_txt = f"{clean_t}  •  Paused" if clean_t else "Paused"
                        metrics_col = blend_hex(HOLD_TEXT, bg_target, alpha)
                    else:
                        metrics_txt = f"{job.get('t_str')}  •  {job.get('s_str')}  •  {job.get('f_str')}  •  {job.get('eta_str')}"
                        metrics_col = blend_hex("#9ea8ad", bg_target, alpha)
                self.create_text(metrics_x, cy, text=metrics_txt, fill=metrics_col, anchor="e", font=("SF Mono", 9), tags=("metrics", f"metrics_{iid}"))

                title_col = blend_hex(TEXT_PRIMARY, bg_target, alpha)
                metrics_w = max(self._font_metrics.measure(metrics_txt), 230)
                avail_w = max(40, (metrics_x - metrics_w - 14) - (x1 + 12))
                if self._font_title.measure(raw_title) <= avail_w:
                    disp_title = raw_title
                else:
                    ell = "..."
                    ell_w = self._font_title.measure(ell)
                    lo, hi = 0, len(raw_title)
                    while lo < hi:
                        mid = (lo + hi + 1) // 2
                        if self._font_title.measure(raw_title[:mid]) + ell_w <= avail_w:
                            lo = mid
                        else:
                            hi = mid - 1
                    disp_title = raw_title[:max(1, lo)] + ell
                self.create_text(x1 + 12, cy, text=disp_title, fill=title_col, anchor="w", font=("SF Pro Text", 10, "bold"), tags=("title", f"title_{iid}"))

        if not self.scroller.is_animating:
            self.scroller.sync_position()

    def _on_resize(self, event):
        self.redraw_all()


def make_vertical_gradient_image(width, height, rgb, fade_to_bottom=True):
    if not HAS_PIL:
        return None
    try:
        r, g, b = rgb
        w = max(1, int(width))
        h = max(1, int(height))
        row_bytes = bytearray()
        for y in range(h):
            t = y / max(1.0, float(h - 1))
            factor = (1.0 - t) if fade_to_bottom else t
            alpha = int(255 * (factor ** 1.6))
            alpha = max(0, min(255, alpha))
            row_bytes.extend(bytes([r, g, b, alpha]) * w)
        img = Image.frombytes("RGBA", (w, h), bytes(row_bytes))
        return ImageTk.PhotoImage(img)
    except Exception:
        return None


class QuartzQueueCanvas(tk.Canvas):
    ROW_H = 36
    ROW_GAP = 4
    ROW_STEP = 40
    GRAD_H = 36

    def __init__(self, master, on_remove_item=None, on_inspect_item=None, on_select_item=None, on_reveal_item=None, **kwargs):
        super().__init__(master, bg=CARD_BG, bd=0, highlightthickness=0, relief="flat", **kwargs)
        self.on_remove_item = on_remove_item
        self.on_inspect_item = on_inspect_item
        self.on_select_item = on_select_item
        self.on_reveal_item = on_reveal_item
        self.selected_ids = set()
        self.items = []
        self.item_map = {}
        self.rendered_rows = {}  # maps idx -> item_id
        self.rendered_status = {}  # maps item_id -> last rendered status
        self._external_yscrollcommand = None
        self._updating_viewport = False
        self._grad_top_photo = None
        self._grad_bot_photo = None
        self._last_grad_w = None
        self._last_grad_bg = None

        self.scroller = QuartzKineticScroller(
            get_view_metrics=self._get_scroll_metrics,
            set_view_fraction=self.yview_moveto,
            after_fn=self.after,
            cancel_after_fn=self.after_cancel
        )
        self._font_title = tkfont.Font(family="SF Pro Text", size=11)
        self._font_sub = tkfont.Font(family="SF Pro Text", size=10)
        self.hovered_del_id = None
        self.hovered_info_id = None
        self.hovered_reveal_id = None
        self.bind("<Configure>", self._on_resize)
        self.bind("<Motion>", self._on_mouse_move)
        self.bind("<Leave>", self._on_mouse_leave)
        self.bind("<Button-1>", self._on_click)
        self.bind("<Double-Button-1>", self._on_double_click)

    def _get_bg_rgb(self):
        try:
            col = self.cget("bg") or CARD_BG
            col = str(col).lstrip("#")
            if len(col) == 6:
                return (int(col[0:2], 16), int(col[2:4], 16), int(col[4:6], 16))
        except Exception:
            pass
        return (18, 18, 18)

    def _clear_gradients(self):
        self.delete("gradient_top")
        self.delete("gradient_bottom")

    def _ensure_gradient_photos(self, w):
        bg_rgb = self._get_bg_rgb()
        if (getattr(self, "_last_grad_w", None) != w or
            getattr(self, "_last_grad_bg", None) != bg_rgb or
            self._grad_top_photo is None or
            self._grad_bot_photo is None):
            self._last_grad_w = w
            self._last_grad_bg = bg_rgb
            self._grad_top_photo = make_vertical_gradient_image(w, self.GRAD_H, bg_rgb, fade_to_bottom=True)
            self._grad_bot_photo = make_vertical_gradient_image(w, self.GRAD_H, bg_rgb, fade_to_bottom=False)

    def _update_gradients(self, w, total_h):
        view_h = float(self.winfo_height())
        if view_h <= 1:
            try:
                view_h = float(self.cget("height"))
            except Exception:
                view_h = 400.0

        if not self.items or total_h <= view_h:
            self._clear_gradients()
            return

        y_top = self.canvasy(0)
        y_bot = self.canvasy(view_h)

        self._ensure_gradient_photos(w)

        need_top = (y_top > 1.0)
        if need_top and getattr(self, "_grad_top_photo", None):
            if not self.find_withtag("gradient_top"):
                self.create_image(0, y_top, anchor="nw", image=self._grad_top_photo, tags="gradient_top")
            else:
                self.coords("gradient_top", 0, y_top)
                self.itemconfigure("gradient_top", image=self._grad_top_photo, state="normal")
            self.tag_raise("gradient_top")
        else:
            self.delete("gradient_top")

        need_bot = (total_h > y_bot + 1.0)
        if need_bot and getattr(self, "_grad_bot_photo", None):
            bot_y = y_bot - self.GRAD_H
            if not self.find_withtag("gradient_bottom"):
                self.create_image(0, bot_y, anchor="nw", image=self._grad_bot_photo, tags="gradient_bottom")
            else:
                self.coords("gradient_bottom", 0, bot_y)
                self.itemconfigure("gradient_bottom", image=self._grad_bot_photo, state="normal")
            self.tag_raise("gradient_bottom")
        else:
            self.delete("gradient_bottom")

    def configure(self, cnf=None, **kwargs):
        if "yscrollcommand" in kwargs:
            self._external_yscrollcommand = kwargs.pop("yscrollcommand")
            kwargs["yscrollcommand"] = self._on_scroll_notify
        return super().configure(cnf, **kwargs)

    config = configure

    def _on_scroll_notify(self, first, last):
        if self._external_yscrollcommand:
            try:
                self._external_yscrollcommand(first, last)
            except Exception:
                pass
        if getattr(self, "_last_scroll_notify_bounds", None) == (first, last):
            return
        self._last_scroll_notify_bounds = (first, last)
        if not self._updating_viewport:
            self._update_visible_rows()

    def yview(self, *args):
        res = super().yview(*args)
        if args and not self._updating_viewport:
            self._update_visible_rows()
        return res

    def yview_moveto(self, fraction):
        res = super().yview_moveto(fraction)
        if not self._updating_viewport:
            self._update_visible_rows()
        return res

    def _get_scroll_metrics(self):
        sr = self.cget("scrollregion")
        if not sr: return None
        try:
            parts = [float(p) for p in str(sr).split()]
            total_h = parts[3] - parts[1]
        except Exception:
            return None
        view_h = float(self.winfo_height())
        if total_h <= 0 or view_h <= 0: return None
        return (view_h, total_h, self.yview()[0])

    def handle_wheel_input(self, delta_input):
        self.scroller.handle_wheel_input(delta_input)

    def set_items(self, items):
        self.items = list(items)
        self.item_map = {x["id"]: x for x in self.items}
        self.redraw_all()

    def set_selected_ids(self, ids):
        new_sel = set(ids) if ids else set()
        old_sel = getattr(self, "selected_ids", set())
        self.selected_ids = new_sel
        changed_ids = old_sel ^ new_sel
        if not changed_ids:
            return
        rendered_id_set = set(self.rendered_rows.values())
        for iid in changed_ids:
            if iid in rendered_id_set:
                self._redraw_row(iid)

    def _redraw_row(self, item_id):
        idx = next((i for i, it in enumerate(self.items) if it["id"] == item_id), None)
        if idx is not None and idx in self.rendered_rows:
            self.delete(f"row_item_{item_id}")
            w = max(200, self.winfo_width())
            self._draw_row(idx, self.items[idx], w)
            self.rendered_rows[idx] = item_id
            if self.find_withtag("gradient_top"):
                self.tag_raise("gradient_top")
            if self.find_withtag("gradient_bottom"):
                self.tag_raise("gradient_bottom")

    def update_item_status(self, item_id, status, ptext=None, done_stats=None):
        item = self.item_map.get(item_id)
        if not item: return
        old_status = self.rendered_status.get(item_id)
        item["status"] = status
        if ptext is not None: item["progress_text"] = ptext
        if done_stats is not None: item["done_stats"] = done_stats
        if old_status == status and status in ("encoding", "suspended") and self.find_withtag(f"badge_txt_{item_id}"):
            txt = f"ENCODING {ptext}" if (status == "encoding" and ptext) else (f"ON HOLD {ptext}" if ptext else "ON HOLD")
            if self.itemcget(f"badge_txt_{item_id}", "text") != txt:
                self.itemconfig(f"badge_txt_{item_id}", text=txt)
            return
        self._redraw_row(item_id)

    def _get_visible_range(self):
        total_items = len(self.items)
        if total_items == 0:
            return -1, -1
        view_h = float(self.winfo_height())
        if view_h <= 1:
            try:
                view_h = float(self.cget("height"))
            except Exception:
                view_h = 400.0
        y_top = self.canvasy(0)
        y_bot = self.canvasy(view_h)
        start_idx = max(0, int((y_top - 4) // self.ROW_STEP) - 3)
        end_idx = min(total_items - 1, int((y_bot - 4) // self.ROW_STEP) + 3)
        return start_idx, end_idx

    def _update_visible_rows(self, force=False):
        if self._updating_viewport:
            return
        self._updating_viewport = True
        try:
            total_items = len(self.items)
            w = max(200, self.winfo_width())
            total_h = max(1, total_items * self.ROW_STEP + 8)

            sr = (0, 0, w, total_h)
            cur_sr = self.cget("scrollregion")
            if not cur_sr or str(cur_sr) != f"0 0 {w} {total_h}":
                self.configure(scrollregion=sr)

            if total_items == 0:
                self.delete("all")
                self.rendered_rows.clear()
                self.rendered_status.clear()
                self._clear_gradients()
                h = max(100, self.winfo_height())
                self.create_text(w / 2, h / 2, text="Drop files or folders anywhere to start encode", fill=TEXT_MUTED, font=("SF Pro Text", 11), tags="placeholder")
                if not self.scroller.is_animating:
                    self.scroller.sync_position()
                return

            self.delete("placeholder")

            start_idx, end_idx = self._get_visible_range()
            if start_idx < 0:
                self._clear_gradients()
                return

            needed_indices = set(range(start_idx, end_idx + 1))

            if force:
                for iid in list(self.rendered_rows.values()):
                    self.delete(f"row_item_{iid}")
                self.rendered_rows.clear()
                self.rendered_status.clear()

            for idx in list(self.rendered_rows.keys()):
                if idx not in needed_indices:
                    iid = self.rendered_rows.pop(idx)
                    self.delete(f"row_item_{iid}")
                    self.rendered_status.pop(iid, None)
                elif not force and idx < len(self.items):
                    item = self.items[idx]
                    if self.rendered_rows[idx] != item["id"]:
                        old_iid = self.rendered_rows.pop(idx)
                        self.delete(f"row_item_{old_iid}")
                        self.rendered_status.pop(old_iid, None)

            for idx in range(start_idx, end_idx + 1):
                if idx not in self.rendered_rows and idx < len(self.items):
                    item = self.items[idx]
                    self._draw_row(idx, item, w)
                    self.rendered_rows[idx] = item["id"]

            self._update_gradients(w, total_h)
        finally:
            self._updating_viewport = False

    def redraw_all(self):
        self._update_visible_rows(force=True)

    def _draw_row(self, idx, item, w):
        iid = item["id"]
        y1 = idx * self.ROW_STEP + 4
        y2 = y1 + self.ROW_H
        x1, x2 = 6, w - 6

        is_sel = (iid in getattr(self, "selected_ids", set()))
        row_fill = ULTRA_BG if is_sel else "#161616"
        row_outline = ULTRA_TEXT if is_sel else ""
        row_width = 1.5 if is_sel else 0

        self._draw_rounded_rect(x1 - 1, y1 + 1, x2 + 1, y2 + 3, radius=9, fill="#090a0d", outline="", tags=("shadow", f"shadow_{iid}", f"row_item_{iid}"))
        self._draw_rounded_rect(x1, y1 + 1, x2, y2 + 2, radius=8, fill="#07080a", outline="", tags=("shadow", f"shadow_{iid}", f"row_item_{iid}"))
        self._draw_rounded_rect(x1, y1 + 1, x2, y2 + 1, radius=8, fill="#050507", outline="", tags=("shadow", f"shadow_{iid}", f"row_item_{iid}"))
        self._draw_rounded_rect(x1, y1, x2, y2, radius=8, fill=row_fill, outline=row_outline, width=row_width, tags=("row", f"row_{iid}", f"row_item_{iid}"))

        status = item.get("status", "queued")
        self.rendered_status[iid] = status
        btn_cy = (y1 + y2) / 2
        b_w, b_h = 95, 22
        b_x2 = x2 - 10
        b_x1 = b_x2 - b_w
        b_y1, b_y2 = btn_cy - (b_h / 2), btn_cy + (b_h / 2)

        pt = item.get("progress_text")
        if status == "encoding": bg_col, out_col, txt_col, txt = ULTRA_BG, ULTRA_BORDER, ULTRA_TEXT, (f"ENCODING {pt}" if pt else "ENCODING")
        elif status == "suspended": bg_col, out_col, txt_col, txt = HOLD_BG, HOLD_BORDER, HOLD_TEXT, (f"ON HOLD {pt}" if pt else "ON HOLD")
        elif status == "completed":
            is_rev_h = (iid == getattr(self, "hovered_reveal_id", None)) and bool(item.get("output_path"))
            bg_col, out_col, txt_col, txt = ("#103824", DONE_GREEN, DONE_GREEN, "REVEAL") if is_rev_h else (DONE_BG, DONE_BORDER, DONE_GREEN, "DONE")
        elif status == "failed": bg_col, out_col, txt_col, txt = "#450a0a", "#7f1d1d", "#f87171", "FAILED"
        elif status == "cancelled": bg_col, out_col, txt_col, txt = HOLD_BG, HOLD_BORDER, HOLD_TEXT, "SKIPPED"
        elif is_sel: bg_col, out_col, txt_col, txt = ULTRA_BG, ULTRA_BORDER, ULTRA_TEXT, "SELECTED"
        else: bg_col, out_col, txt_col, txt = "#1c1c1c", "#2a2a2a", "#858585", "QUEUED"

        self._draw_rounded_rect(b_x1, b_y1, b_x2, b_y2, radius=6, fill=bg_col, outline=out_col, width=1, tags=("badge_bg", f"badge_bg_{iid}", f"row_item_{iid}"))
        self.create_text((b_x1 + b_x2) / 2, (b_y1 + b_y2) / 2, text=txt, fill=txt_col, font=("SF Pro Text", 9, "bold"), tags=("badge_txt", f"badge_txt_{iid}", f"row_item_{iid}"))

        info_cx = b_x1 - 18
        left_cx = info_cx
        if status not in ("completed", "failed", "cancelled"):
            btn_cx = info_cx - 28
            left_cx = btn_cx
            is_del_h = (iid == self.hovered_del_id)
            del_bg = "#450a0a" if is_del_h else "#1c1c1c"
            del_out = "#7f1d1d" if is_del_h else ""
            del_fg = "#f87171" if is_del_h else "#707070"
            self.create_oval(btn_cx - 11, btn_cy - 11, btn_cx + 11, btn_cy + 11, fill=del_bg, outline=del_out, width=1, tags=("del_btn", f"del_btn_{iid}", f"row_item_{iid}"))
            self.create_text(btn_cx + 1, btn_cy, text="✕", fill=del_fg, font=("SF Pro Text", 10, "bold"), tags=("del_txt", f"del_txt_{iid}", f"row_item_{iid}"))

        is_info_h = (iid == self.hovered_info_id)
        info_bg = ULTRA_BG if is_info_h else "#1c1c1c"
        info_out = ULTRA_BORDER if is_info_h else ""
        info_fg = ULTRA_TEXT if is_info_h else "#707070"
        self.create_oval(info_cx - 11, btn_cy - 11, info_cx + 11, btn_cy + 11, fill=info_bg, outline=info_out, width=1, tags=("info_btn", f"info_btn_{iid}", f"row_item_{iid}"))
        self.create_text(info_cx + 1, btn_cy + 1, text="i", fill=info_fg, font=("SF Pro Text", 11, "bold"), tags=("info_txt", f"info_txt_{iid}", f"row_item_{iid}"))

        st = item.get("settings", {})
        s_parts = []
        if st:
            c_raw = st.get("codec", "HEVC")
            c_name = "HEVC" if "HEVC" in c_raw else ("H.264" if "H.264" in c_raw else c_raw)
            enc = st.get("encoder", "")
            s_parts.append(f"{c_name} (CPU)" if enc == "CPU" else c_name)
            if st.get("chroma"):
                s_parts.append(st["chroma"])
            r_tag = st.get("resolution", "")
            if "4K DCI" in r_tag or "4096" in r_tag:
                s_parts.append("4K DCI")
            elif "4K" in r_tag or "2160" in r_tag:
                s_parts.append("4K")
            elif "1080" in r_tag:
                s_parts.append("1080p")
            elif "720" in r_tag:
                s_parts.append("720p")
            fps_tag = st.get("framerate", "")
            if fps_tag and fps_tag != "Original":
                s_parts.append(fps_tag)
            cnt_tag = st.get("container", "")
            if cnt_tag and cnt_tag.upper() in ("MP4", "MOV"):
                s_parts.append(cnt_tag.upper())
            aud_tag = normalize_audio_choice(st.get("audio", "Auto"))
            if aud_tag == "Remove Audio":
                s_parts.append("No Audio")
            elif aud_tag == "LPCM (24-bit)":
                s_parts.append("LPCM")
            elif aud_tag == "Copy (Original)":
                s_parts.append("Copy Audio")
            elif aud_tag == "AAC":
                s_parts.append("AAC")
            q = st.get("quality")
            if q is not None:
                try:
                    q_int = int(q)
                    q_enc = st.get("quality_encoder", enc)
                    if enc == "AppleMediaEngine":
                        vt_q = crf_to_vt(q_int) if q_enc == "CPU" else q_int
                        s_parts.append(f"Q{vt_q}")
                    else:
                        crf_disp = vt_to_crf(q_int) if q_enc == "AppleMediaEngine" else q_int
                        s_parts.append(f"CRF {crf_disp}")
                except Exception:
                    pass
            dn = st.get("denoise")
            if dn in ("light", "Denoise: Light"):
                s_parts.append("NR-L")
            elif dn:
                s_parts.append("NR")
            if st.get("alpha_split") or st.get("preset") == "Alpha Split (Fill + Matte)":
                s_parts.append("Fill+Matte")
        settings_str = " • ".join(s_parts)

        done_str = item.get("done_stats", "") if status == "completed" else ""
        raw_name = item.get("display_name", item.get("filename", ""))
        avail_w = max(40, (left_cx - 16) - (x1 + 12))
        settings_w = self._font_sub.measure(settings_str) if settings_str else 0
        done_w = self._font_sub.measure(done_str) if done_str else 0
        gap = 10
        gap_total = gap * ((1 if settings_str else 0) + (1 if done_str else 0))
        min_name_w = min(avail_w, max(80, int(avail_w * 0.35)))
        max_name_w = max(min_name_w, avail_w - settings_w - done_w - gap_total)
        disp_name = self._truncate_to_width(raw_name, self._font_title, max_name_w)

        t_name = self.create_text(x1 + 12, (y1 + y2) / 2, text=disp_name, fill=TEXT_PRIMARY, anchor="w", font=("SF Pro Text", 11), tags=("title", f"title_{iid}", f"row_item_{iid}"))

        cur_x = (self.bbox(t_name)[2] + gap) if self.bbox(t_name) else (x1 + 12 + self._font_title.measure(disp_name) + gap)

        if settings_str:
            rem_w = max(10, (left_cx - 12 - done_w - (gap if done_str else 0)) - cur_x)
            if rem_w >= 20:
                disp_settings = self._truncate_to_width(settings_str, self._font_sub, rem_w)
                t_set = self.create_text(cur_x, (y1 + y2) / 2, text=disp_settings, fill=TEXT_MUTED, anchor="w", font=("SF Pro Text", 10), tags=("settings", f"settings_{iid}", f"row_item_{iid}"))
                cur_x = (self.bbox(t_set)[2] + gap) if self.bbox(t_set) else (cur_x + self._font_sub.measure(disp_settings) + gap)

        if done_str:
            rem_w = max(10, (left_cx - 12) - cur_x)
            if rem_w >= 20:
                disp_done = self._truncate_to_width(done_str, self._font_sub, rem_w)
                self.create_text(cur_x, (y1 + y2) / 2, text=disp_done, fill=DONE_GREEN, anchor="w", font=("SF Pro Text", 10), tags=("done_stats", f"done_stats_{iid}", f"row_item_{iid}"))

    def _draw_rounded_rect(self, x1, y1, x2, y2, radius=8, **kwargs):
        r = max(1.0, min(float(radius), (x2 - x1) / 2.0, (y2 - y1) / 2.0))
        fill_col = kwargs.get("fill")
        border_col = kwargs.get("outline")
        border_w = max(1, int(round(float(kwargs.get("width", 1.0) or 1.0))))
        tags = kwargs.get("tags")

        has_border = bool(border_col and border_col != "" and border_col != fill_col and border_w > 0)

        if has_border:
            cx1, cy1 = x1 + r, y1 + r
            cx2, cy2 = x2 - r, y2 - r
            if cx2 < cx1:
                cx1 = cx2 = (x1 + x2) / 2.0
            if cy2 < cy1:
                cy1 = cy2 = (y1 + y2) / 2.0
            self.create_polygon(
                cx1, cy1, cx2, cy1, cx2, cy2, cx1, cy2,
                fill=border_col, outline=border_col, width=r * 2.0,
                joinstyle=tk.ROUND, tags=tags
            )

            inner_r = max(0.5, r - border_w)
            bw = r - inner_r
            ix1, iy1 = x1 + bw, y1 + bw
            ix2, iy2 = x2 - bw, y2 - bw
            icx1, icy1 = ix1 + inner_r, iy1 + inner_r
            icx2, icy2 = ix2 - inner_r, iy2 - inner_r
            if icx2 < icx1:
                icx1 = icx2 = (ix1 + ix2) / 2.0
            if icy2 < icy1:
                icy1 = icy2 = (iy1 + icy2) / 2.0
            return self.create_polygon(
                icx1, icy1, icx2, icy1, icx2, icy2, icx1, icy2,
                fill=fill_col, outline=fill_col, width=inner_r * 2.0,
                joinstyle=tk.ROUND, tags=tags
            )
        else:
            col = fill_col or border_col or "#000000"
            cx1, cy1 = x1 + r, y1 + r
            cx2, cy2 = x2 - r, y2 - r
            if cx2 < cx1:
                cx1 = cx2 = (x1 + x2) / 2.0
            if cy2 < cy1:
                cy1 = cy2 = (y1 + y2) / 2.0
            return self.create_polygon(
                cx1, cy1, cx2, cy1, cx2, cy2, cx1, cy2,
                fill=col, outline=col, width=r * 2.0,
                joinstyle=tk.ROUND, tags=tags
            )

    def _on_resize(self, event):
        self.redraw_all()

    def _get_target_action(self, canvas_x, canvas_y):
        idx = int((canvas_y - 4) // self.ROW_STEP)
        if 0 <= idx < len(self.items):
            item = self.items[idx]
            status = item.get("status", "queued")
            is_finished = status in ("completed", "failed", "cancelled")
            w = max(200, self.winfo_width())
            x2 = w - 6
            b_x2 = x2 - 10
            b_x1 = b_x2 - 95
            y1 = idx * self.ROW_STEP + 4
            btn_cy = (y1 + y1 + self.ROW_H) / 2
            if status == "completed" and item.get("output_path") and (b_x1 <= canvas_x <= b_x2) and (btn_cy - 11 <= canvas_y <= btn_cy + 11):
                return "reveal", item["id"]
            info_cx = b_x1 - 18
            if not is_finished:
                btn_cx = info_cx - 28
                if (canvas_x - btn_cx) ** 2 + (canvas_y - btn_cy) ** 2 <= 14 * 14:
                    return "delete", item["id"]
            if (canvas_x - info_cx) ** 2 + (canvas_y - btn_cy) ** 2 <= 14 * 14:
                return "info", item["id"]
            return "select", item["id"]
        return None, None

    def _truncate_to_width(self, text, font_obj, max_w):
        if not text or font_obj.measure(text) <= max_w:
            return text
        ell = "..."
        ell_w = font_obj.measure(ell)
        if max_w <= ell_w:
            return text[:1] + ell if len(text) > 1 else text
        lo, hi = 0, len(text)
        while lo < hi:
            mid = (lo + hi + 1) // 2
            if font_obj.measure(text[:mid]) + ell_w <= max_w:
                lo = mid
            else:
                hi = mid - 1
        return text[:max(1, lo)] + ell

    def _on_mouse_move(self, event):
        cx, cy = self.canvasx(event.x), self.canvasy(event.y)
        action, target_id = self._get_target_action(cx, cy)
        self.configure(cursor="hand2" if action in ("delete", "info", "reveal") else "")

        rev_target = target_id if action == "reveal" else None
        if rev_target != self.hovered_reveal_id:
            old_rev = self.hovered_reveal_id
            self.hovered_reveal_id = rev_target
            if old_rev:
                self._redraw_row(old_rev)
            if rev_target:
                self._redraw_row(rev_target)

        if action == "delete" and target_id != self.hovered_del_id:
            if self.hovered_del_id:
                self.itemconfig(f"del_btn_{self.hovered_del_id}", fill="#1c1c1c", outline="")
                self.itemconfig(f"del_txt_{self.hovered_del_id}", fill="#707070")
            self.hovered_del_id = target_id
            self.itemconfig(f"del_btn_{target_id}", fill="#450a0a", outline="#7f1d1d")
            self.itemconfig(f"del_txt_{target_id}", fill="#f87171")
        elif action != "delete" and self.hovered_del_id:
            self.itemconfig(f"del_btn_{self.hovered_del_id}", fill="#1c1c1c", outline="")
            self.itemconfig(f"del_txt_{self.hovered_del_id}", fill="#707070")
            self.hovered_del_id = None

        if action == "info" and target_id != self.hovered_info_id:
            if self.hovered_info_id:
                self.itemconfig(f"info_btn_{self.hovered_info_id}", fill="#1c1c1c", outline="")
                self.itemconfig(f"info_txt_{self.hovered_info_id}", fill="#707070")
            self.hovered_info_id = target_id
            self.itemconfig(f"info_btn_{target_id}", fill=ULTRA_BG, outline=ULTRA_BORDER)
            self.itemconfig(f"info_txt_{target_id}", fill=ULTRA_TEXT)
        elif action != "info" and self.hovered_info_id:
            self.itemconfig(f"info_btn_{self.hovered_info_id}", fill="#1c1c1c", outline="")
            self.itemconfig(f"info_txt_{self.hovered_info_id}", fill="#707070")
            self.hovered_info_id = None

    def _on_mouse_leave(self, event):
        self.configure(cursor="")
        if self.hovered_del_id:
            self.itemconfig(f"del_btn_{self.hovered_del_id}", fill="#1c1c1c", outline="")
            self.itemconfig(f"del_txt_{self.hovered_del_id}", fill="#707070")
            self.hovered_del_id = None
        if self.hovered_info_id:
            self.itemconfig(f"info_btn_{self.hovered_info_id}", fill="#1c1c1c", outline="")
            self.itemconfig(f"info_txt_{self.hovered_info_id}", fill="#707070")
            self.hovered_info_id = None
        if self.hovered_reveal_id:
            old_rev = self.hovered_reveal_id
            self.hovered_reveal_id = None
            self._redraw_row(old_rev)

    def _on_click(self, event):
        self.focus_set()
        cx, cy = self.canvasx(event.x), self.canvasy(event.y)
        action, target_id = self._get_target_action(cx, cy)
        if action == "delete" and self.on_remove_item:
            self.on_remove_item(target_id)
        elif action == "info" and self.on_inspect_item:
            self.on_inspect_item(target_id)
        elif action == "reveal" and self.on_reveal_item:
            self.on_reveal_item(target_id)
        elif action == "select" and self.on_select_item:
            self.on_select_item(target_id, event)
        elif action is None and self.on_select_item:
            self.on_select_item(None, event)

    def _on_double_click(self, event):
        cx, cy = self.canvasx(event.x), self.canvasy(event.y)
        action, target_id = self._get_target_action(cx, cy)
        if target_id and action in ("select", "reveal"):
            item = self.item_map.get(target_id)
            if item and item.get("status") == "completed" and item.get("output_path") and self.on_reveal_item:
                self.on_reveal_item(target_id)

# ============================================================
class UniversalScrollHandler:
    def __init__(self, root, queue_scroller=None, active_jobs_scroller=None, log_scroller=None, inspector_scroller=None,
                 queue_canvas=None, active_jobs_canvas=None, log_textbox=None, inspector_view=None):
        self.root = root
        self.queue_scroller = queue_scroller
        self.active_jobs_scroller = active_jobs_scroller
        self.log_scroller = log_scroller
        self.inspector_scroller = inspector_scroller
        self.queue_canvas = queue_canvas
        self.active_jobs_canvas = active_jobs_canvas
        self.log_textbox = log_textbox
        self.inspector_view = inspector_view
        self.manual_scroller = None
        self.manual_view = None

        for seq in ("<MouseWheel>", "<TouchpadScroll>", "<Button-4>", "<Button-5>"):
            try: self.root.unbind_class("Text", seq)
            except Exception: pass
            try: self.root.bind_all(seq, self._handle_scroll, add="+")
            except Exception: pass

    def _handle_scroll(self, event):
        try:
            raw_delta = getattr(event, "delta", 0)
            if getattr(event, "num", None) == 4: raw_delta = 1
            elif getattr(event, "num", None) == 5: raw_delta = -1
            if raw_delta == 0: return

            delta = float(raw_delta)
            x, y = getattr(event, "x_root", None), getattr(event, "y_root", None)
            if x is None or y is None:
                x, y = self.root.winfo_pointerxy()

            def is_inside(w):
                if not w or not w.winfo_ismapped(): return False
                try:
                    return (w.winfo_rootx() <= x <= w.winfo_rootx() + w.winfo_width()) and \
                           (w.winfo_rooty() <= y <= w.winfo_rooty() + w.winfo_height())
                except Exception: return False

            if is_inside(self.active_jobs_canvas):
                if self.active_jobs_scroller: self.active_jobs_scroller.handle_wheel_input(delta)
                return "break"
            if is_inside(self.queue_canvas):
                if self.queue_scroller: self.queue_scroller.handle_wheel_input(delta)
                return "break"
            if is_inside(self.log_textbox) or (hasattr(self.log_textbox, "_textbox") and is_inside(self.log_textbox._textbox)):
                if self.log_scroller: self.log_scroller.handle_wheel_input(delta)
                return "break"
            if is_inside(self.inspector_view) or (hasattr(self.inspector_view, "_textbox") and is_inside(self.inspector_view._textbox)):
                if self.inspector_scroller: self.inspector_scroller.handle_wheel_input(delta)
                return "break"
            if getattr(self, "manual_view", None) and (is_inside(self.manual_view) or (hasattr(self.manual_view, "_textbox") and is_inside(self.manual_view._textbox))):
                if getattr(self, "manual_scroller", None): self.manual_scroller.handle_wheel_input(delta)
                return "break"
        except Exception:
            pass

if HAS_TKDND:
    class CTkWithDnD(ctk.CTk, TkinterDnD.DnDWrapper):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, **kwargs)
            try: self.TkdndVersion = TkinterDnD._require(self)
            except Exception as e: print(f"[WARNING] TkinterDnD init: {e}")
else:
    class CTkWithDnD(ctk.CTk):
        pass

class EncoderApp:
    def __init__(self, root, initial_files=None):
        global _GLOBAL_APP_INSTANCE
        _GLOBAL_APP_INSTANCE = self
        self.root = root
        self.root.title("MediaEngine")
        screen_w = self.root.winfo_screenwidth()
        screen_h = self.root.winfo_screenheight()
        win_w = 760
        win_h = min(960, max(680, screen_h - 100))
        pos_x = max(0, (screen_w - win_w) // 2)
        self.root.geometry(f"{win_w}x{win_h}+{pos_x}+0")
        self.root.minsize(680, 640)
        self.root.configure(fg_color=BG_MAIN)
        self.root.protocol("WM_DELETE_WINDOW", self.on_close)

        global HARDWARE_MEDIA_ENGINES, HARDWARE_CHIP_NAME
        HARDWARE_MEDIA_ENGINES, HARDWARE_CHIP_NAME = get_hardware_media_profile()
        self.engine_multiplier = HARDWARE_MEDIA_ENGINES
        self.chip_name = HARDWARE_CHIP_NAME
        self.current_encoder = "AppleMediaEngine"
        self.concurrency_mode = self.load_saved_concurrency()
        self.auto_start = self.load_saved_auto_start()
        self.idle_only = self.load_saved_idle_only()
        self.idle_delay = self.load_saved_idle_delay()
        self.tag_settings = self.load_saved_tag_settings()
        self.selected_queue_ids = set()
        self._selection_pivot_id = None
        self._loading_selection_settings = False
        self.settings_expanded = self.load_settings_expanded_state()
        self.batch_expanded = self.load_batch_expanded_state()
        self.active_jobs_height = self.load_saved_batch_height()
        self.presets = {}
        self.load_presets()

        self._preset_loading = False
        self._updating_settings = False
        self.queue_lock = threading.RLock()
        self.process_lock = threading.RLock()
        self.ui_queue = queue.Queue()

        self.queue_items = []
        self.items_by_id = {}

        self.active_processes = {}
        self.running_ids = set()
        self.suspended_ids = set()
        self.item_hold_state = {}
        self.cancelled_ids = set()
        self.retrying_ids = set()
        self.active_output_files = {}
        self.worker_threads = []
        self.hw_launch_lock = threading.Lock()
        self._last_hw_launch_time = 0.0
        self._last_hw_release_time = 0.0
        self._last_launch_time = 0.0
        self.last_pct_map = {}
        self.last_progress_map = {}
        self.item_live_metrics = {}
        self._batch_speed_ema = None
        self._last_batch_eta_t = 0.0
        self._bg_probe_running = False
        self.item_counter = 0

        self.is_paused = False
        self.is_idle_paused = False
        self._idle_busy_app = None
        self._idle_wait_rem = 0
        self._last_nle_check = 0.0
        self._cached_nle_busy = None
        self.is_running = False
        self.dispatcher_alive = False
        self.cancel_requested = False
        self.active_scans = 0
        self.last_vt_quality = 69
        self.last_cpu_crf = 18
        self._dispatcher_crash_count = 0
        self.batch_cur_pct = 0.0
        self.batch_target_pct = 0.0
        self.batch_velocity = 0.0
        self.batch_anim_job = None
        self._last_batch_tween_time = 0.0
        self._batch_start_time = None
        self._batch_orig_bytes = 0
        self._batch_new_bytes = 0
        self._batch_completed_count = 0
        self._last_batch_summary = None

        # Media Inspector Cache
        self.inspected_data = None
        self.inspected_path = None
        self._startup_time = time.time()

        self.setup_ui()
        saved_preset = self.get_saved_preset_choice()
        self.preset_var.set(saved_preset)
        self.on_preset_change(saved_preset)
        self.setup_drag_and_drop()

        self.root.bind_all("<BackSpace>", self._on_delete_key, add="+")
        self.root.bind_all("<Delete>", self._on_delete_key, add="+")
        self.root.bind_all("<KP_Delete>", self._on_delete_key, add="+")
        self.root.bind_all("<Command-a>", self._on_select_all_key, add="+")
        self.root.bind_all("<Control-a>", self._on_select_all_key, add="+")

        self._closing_app = False
        threading.Thread(target=self._idle_monitor_loop, daemon=True).start()
        self.root.after(100, self.preflight_check)
        self.root.after(30, self._process_ui_queue)

        if initial_files:
            self.handle_incoming_files(initial_files)

    def load_saved_concurrency(self):
        try:
            if os.path.exists(CONCURRENCY_FILE):
                with open(CONCURRENCY_FILE, "r", encoding="utf-8") as f:
                    v = f.read().strip()
                    if v in ("Sequential", "Balanced", "Turbo"):
                        return v
                    elif v == "1":
                        return "Sequential"
                    elif v == "2":
                        return "Balanced"
                    elif v in ("3", "4"):
                        return "Turbo"
        except Exception: pass
        return "Balanced"

    def save_concurrency(self, val):
        try:
            os.makedirs(USER_PRESETS_DIR, exist_ok=True)
            with open(CONCURRENCY_FILE, "w", encoding="utf-8") as f:
                f.write(str(val))
        except Exception: pass

    def set_concurrency_mode(self, mode):
        if mode not in ("Sequential", "Balanced", "Turbo"):
            mode = "Balanced"
        self.concurrency_mode = mode
        self.save_concurrency(mode)
        self.update_concurrency_buttons_ui()
        self.rebalance_concurrency()
        self.update_active_jobs_layout()

    def update_concurrency_buttons_ui(self):
        cur = getattr(self, "concurrency_mode", "Balanced")
        buttons = [
            ("Sequential", getattr(self, "btn_parallel_seq", None)),
            ("Balanced", getattr(self, "btn_parallel_bal", None)),
            ("Turbo", getattr(self, "btn_parallel_turbo", None)),
        ]
        for name, btn in buttons:
            if not btn:
                continue
            if name == cur:
                btn.configure(
                    fg_color=ULTRA_BG,
                    hover_color=ULTRA_BG_HOVER,
                    text_color=ULTRA_TEXT,
                    border_width=1,
                    border_color=ULTRA_BORDER
                )
            else:
                btn.configure(
                    fg_color="#1a1a1a",
                    hover_color="#262626",
                    text_color=TEXT_MUTED,
                    border_width=0
                )

    def get_concurrency_budget(self, encoder=None):
        mode = getattr(self, "concurrency_mode", "Balanced")
        if encoder is None:
            encoder = getattr(self, "current_encoder", "AppleMediaEngine")
        if encoder == "CPU":
            return {"max_units": 2, "max_8k": 1, "max_jobs": 1 if mode == "Sequential" else 2}
        mult = getattr(self, "engine_multiplier", HARDWARE_MEDIA_ENGINES)
        if mode == "Sequential":
            return {"max_units": 4, "max_8k": 1, "max_jobs": 1}
        elif mode == "Balanced":
            jobs = max(2, mult * 2)
            return {"max_units": jobs * 2, "max_8k": mult, "max_jobs": jobs}
        else:  # Turbo
            ram_gb = getattr(self, "_total_ram_gb", None)
            if ram_gb is None:
                try:
                    ram_gb = (os.sysconf('SC_PAGE_SIZE') * os.sysconf('SC_PHYS_PAGES')) / (1024 ** 3)
                except Exception:
                    try:
                        res = subprocess.run(["sysctl", "-n", "hw.memsize"], capture_output=True, text=True, timeout=2)
                        ram_gb = int(res.stdout.strip()) / (1024 ** 3) if res.returncode == 0 else 16.0
                    except Exception:
                        ram_gb = 16.0
                self._total_ram_gb = ram_gb

            if mult <= 1 and ram_gb <= 8.5:
                return {"max_units": 4, "max_8k": 1, "max_jobs": 2}
            elif mult <= 1:
                return {"max_units": 4, "max_8k": 1, "max_jobs": 3}
            else:
                jobs = max(3, mult * 3)
                return {"max_units": jobs * 2, "max_8k": mult, "max_jobs": jobs}

    def _get_running_pool_stats(self):
        vt_units, vt_8k, vt_jobs = 0, 0, 0
        cpu_units, cpu_jobs = 0, 0
        for rid in self.running_ids:
            it = self.items_by_id.get(rid)
            if not it:
                continue
            w = it.get("res_weight", 1)
            is8 = it.get("is_8k", False)
            enc = it.get("settings", {}).get("encoder", "AppleMediaEngine")
            if enc == "CPU":
                cpu_units += w
                cpu_jobs += 1
            else:
                vt_units += w
                vt_jobs += 1
                if is8:
                    vt_8k += 1
        return {
            "vt_units": vt_units, "vt_8k": vt_8k, "vt_jobs": vt_jobs,
            "cpu_units": cpu_units, "cpu_jobs": cpu_jobs,
        }

    def _pool_fits(self, stats, w=0, is8=False, enc=None):
        mode = getattr(self, "concurrency_mode", "Balanced")
        vt_b = self.get_concurrency_budget(encoder="AppleMediaEngine")
        cpu_b = self.get_concurrency_budget(encoder="CPU")

        vt_u, vt_8, vt_j = stats["vt_units"], stats["vt_8k"], stats["vt_jobs"]
        cpu_u, cpu_j = stats["cpu_units"], stats["cpu_jobs"]

        if enc is not None:
            if enc == "CPU":
                cpu_u += w
                cpu_j += 1
            else:
                vt_u += w
                vt_j += 1
                if is8:
                    vt_8 += 1

        total_j = vt_j + cpu_j
        if total_j <= 1:
            return True
        if mode == "Sequential":
            return False

        vt_ok = (vt_j <= 1) or (vt_j <= vt_b["max_jobs"] and vt_u <= vt_b["max_units"] and vt_8 <= vt_b["max_8k"])
        cpu_ok = (cpu_j <= 1) or (cpu_j <= cpu_b["max_jobs"] and cpu_u <= cpu_b["max_units"])
        total_ok = (total_j <= vt_b["max_jobs"])
        return vt_ok and cpu_ok and total_ok

    def rebalance_concurrency(self):
        with self.process_lock:
            dead_ids = [iid for iid, p in list(self.active_processes.items()) if p.poll() is not None and iid not in self.retrying_ids]
            for di in dead_ids:
                if di not in self.running_ids:
                    self.active_processes.pop(di, None)
                    self.suspended_ids.discard(di)

            with self.queue_lock:
                stats = self._get_running_pool_stats()

            # 1. Suspend excess running jobs if budget is exceeded
            if len(self.running_ids) > 1 and not self._pool_fits(stats):
                for rid in sorted(list(self.running_ids), reverse=True):
                    if len(self.running_ids) <= 1 or self._pool_fits(stats):
                        break
                    with self.queue_lock:
                        it = self.items_by_id.get(rid)
                        w, is8, enc = (it.get("res_weight", 1), it.get("is_8k", False), it.get("settings", {}).get("encoder", "AppleMediaEngine")) if it else (1, False, "AppleMediaEngine")
                    proc = self.active_processes.get(rid)
                    if proc and proc.poll() is None:
                        safe_killpg(proc, signal.SIGSTOP)
                    self.running_ids.discard(rid)
                    self.suspended_ids.add(rid)
                    self._update_item_hold_clock(rid)
                    if enc == "CPU":
                        stats["cpu_units"] = max(0, stats["cpu_units"] - w)
                        stats["cpu_jobs"] = max(0, stats["cpu_jobs"] - 1)
                    else:
                        stats["vt_units"] = max(0, stats["vt_units"] - w)
                        stats["vt_jobs"] = max(0, stats["vt_jobs"] - 1)
                        if is8:
                            stats["vt_8k"] = max(0, stats["vt_8k"] - 1)
                    self.ui_queue.put(("job_end", rid))
                    pct_val = int(self.last_pct_map.get(rid, 0))
                    self.update_item_status_ui(rid, "suspended", f"{pct_val}%", refresh_stats=True)

            # 2. Seamlessly resume suspended jobs if budget allows
            if self.suspended_ids and not self.is_paused and not self.is_idle_paused:
                for wid in sorted(list(self.suspended_ids)):
                    with self.queue_lock:
                        it = self.items_by_id.get(wid)
                        if not it:
                            continue
                        w = it.get("res_weight", 1)
                        is8 = it.get("is_8k", False)
                        enc = it.get("settings", {}).get("encoder", "AppleMediaEngine")
                    if self._pool_fits(stats, w=w, is8=is8, enc=enc):
                        proc = self.active_processes.get(wid)
                        if proc and proc.poll() is None:
                            safe_killpg(proc, signal.SIGCONT)
                        self.suspended_ids.discard(wid)
                        self._update_item_hold_clock(wid)
                        self.running_ids.add(wid)
                        if enc == "CPU":
                            stats["cpu_units"] += w
                            stats["cpu_jobs"] += 1
                        else:
                            stats["vt_units"] += w
                            stats["vt_jobs"] += 1
                            if is8:
                                stats["vt_8k"] += 1
                        disp_name = it.get("display_name", it.get("filename", f"Item #{wid}"))
                        c_tag = it.get("codec_tag", "HEVC")
                        self.ui_queue.put(("job_start", (wid, disp_name, c_tag)))
                        if wid in self.last_progress_map:
                            self.ui_queue.put(("progress", (wid, self.last_progress_map[wid])))
                        pct_val = int(self.last_pct_map.get(wid, 0))
                        self.update_item_status_ui(wid, "encoding", f"{pct_val}%", refresh_stats=True)
            return stats["vt_units"] + stats["cpu_units"], stats["vt_8k"]

    def load_saved_output_dir(self):
        default_dir = os.path.expanduser("~/Desktop")
        try:
            if os.path.exists(LAST_OUTPUT_DIR_FILE):
                with open(LAST_OUTPUT_DIR_FILE, "r", encoding="utf-8") as f:
                    saved = f.read().strip()
                    if saved and os.path.isdir(saved):
                        return saved
        except Exception: pass
        return default_dir

    def save_output_dir(self, path):
        try:
            clean_p = os.path.expanduser(str(path).strip())
            if os.path.isdir(clean_p):
                os.makedirs(USER_PRESETS_DIR, exist_ok=True)
                with open(LAST_OUTPUT_DIR_FILE, "w", encoding="utf-8") as f:
                    f.write(clean_p)
        except Exception: pass

    def load_settings_expanded_state(self):
        try:
            if os.path.exists(SETTINGS_STATE_FILE):
                with open(SETTINGS_STATE_FILE, "r", encoding="utf-8") as f:
                    return f.read().strip() != "0"
        except Exception: pass
        return True

    def draw_theme_dot(self):
        if not hasattr(self, "theme_dot"): return
        self.theme_dot.delete("all")
        self.theme_dot.create_arc(1, 1, 17, 17, start=90, extent=180, fill=ULTRA_BG, outline=ULTRA_BORDER, width=1)
        self.theme_dot.create_arc(1, 1, 17, 17, start=270, extent=180, fill=ULTRA_TEXT, outline=ULTRA_BORDER, width=1)

    def apply_theme_and_update(self, hex_code, save=True):
        apply_theme_colors(hex_code)
        if save:
            try:
                os.makedirs(USER_PRESETS_DIR, exist_ok=True)
                with open(THEME_FILE, "w", encoding="utf-8") as f:
                    f.write(hex_code)
            except Exception: pass
        else:
            try:
                if os.path.exists(THEME_FILE):
                    os.remove(THEME_FILE)
            except Exception: pass
        self.draw_theme_dot()
        self._last_batch_colors = None
        if hasattr(self, "lbl_batch_status"):
            self._update_queue_stats()
        if hasattr(self, "quality_slider"):
            self.quality_slider.configure(progress_color=ULTRA_BG, button_color=ULTRA_TEXT, button_hover_color=ULTRA_TEXT_HOVER)
        self.update_concurrency_buttons_ui()
        if hasattr(self, "status_badge") and "ENCODING" in self.status_badge.cget("text"):
            self.status_badge.configure(text_color=ULTRA_TEXT, fg_color=ULTRA_BG)
        elif hasattr(self, "status_badge") and any(k in self.status_badge.cget("text") for k in ("PAUSED", "WAIT IDLE", "BUSY")):
            self.status_badge.configure(text_color=HOLD_TEXT, fg_color=HOLD_BG)
        if hasattr(self, "switch_auto_start"):
            self.switch_auto_start.configure(progress_color=ULTRA_BG, button_color=ULTRA_TEXT, button_hover_color=ULTRA_TEXT_HOVER)
        if hasattr(self, "switch_idle_only"):
            self.switch_idle_only.configure(progress_color=ULTRA_BG, button_color=ULTRA_TEXT, button_hover_color=ULTRA_TEXT_HOVER)
        if hasattr(self, "cb_tag_settings"):
            self.cb_tag_settings.configure(fg_color=ULTRA_BG, hover_color=ULTRA_BG_HOVER, border_color=ULTRA_BORDER, checkmark_color=ULTRA_TEXT)
        if hasattr(self, "denoise_cb"):
            self._style_denoise_menu()
        self.update_action_button_ui()
        self.update_settings_header_label()
        if hasattr(self, "active_jobs_canvas"):
            self.active_jobs_canvas.redraw_all()
        if hasattr(self, "canvas_queue"):
            self.canvas_queue.redraw_all()
        if hasattr(self, "inspector_text"):
            tb = getattr(self.inspector_text, "_textbox", self.inspector_text)
            try:
                tb.tag_configure("sec_h", foreground=TEXT_PRIMARY)
            except Exception:
                pass
        if hasattr(self, "_manual_window") and self._manual_window and self._manual_window.winfo_exists():
            for child in self._manual_window.winfo_children():
                if isinstance(child, ctk.CTkTextbox):
                    mtb = getattr(child, "_textbox", child)
                    try:
                        mtb.tag_configure("sec_h", foreground=ULTRA_TEXT)
                        mtb.tag_configure("bullet", foreground=ULTRA_TEXT)
                    except Exception:
                        pass
        if getattr(self, "inspected_data", None) and getattr(self, "inspected_path", None):
            self._render_inspection(self.inspected_data, self.inspected_path)

    def pick_custom_theme_color(self):
        chosen = colorchooser.askcolor(color=ULTRA_TEXT, title="Choose MediaEngine Accent Color")[1]
        if chosen and chosen.startswith("#"):
            self.apply_theme_and_update(chosen, save=True)

    def reset_default_theme_color(self):
        self.apply_theme_and_update(DEFAULT_THEME_COLOR, save=False)
        self.append_log(f"[INFO] Highlight color reset to default ({DEFAULT_THEME_COLOR}).\n")

    def _on_theme_dot_click(self, event=None):
        if event and isinstance(getattr(event, "state", 0), int) and (event.state & 0x18):
            self.reset_default_theme_color()
        else:
            self.pick_custom_theme_color()

    def _show_theme_dot_menu(self, event):
        try:
            menu = tk.Menu(self.root, tearoff=0)
            menu.add_command(label="Choose Highlight Color...", command=self.pick_custom_theme_color)
            menu.add_command(label=f"Reset to Default ({DEFAULT_THEME_COLOR})", command=self.reset_default_theme_color)
            menu.tk_popup(event.x_root, event.y_root)
        except Exception:
            pass

    def get_settings_summary_str(self):
        try:
            c_raw = self.codec_var.get() if hasattr(self, "codec_var") else "HEVC"
            c_name = "HEVC" if "HEVC" in c_raw else ("H.264" if "H.264" in c_raw else c_raw)
            enc = self.encoder_var.get() if hasattr(self, "encoder_var") else "AppleMediaEngine"
            s_parts = [f"{c_name} (CPU)" if enc == "CPU" else c_name]
            if hasattr(self, "chroma_var") and self.chroma_var.get():
                s_parts.append(self.chroma_var.get())
            if hasattr(self, "resolution_var"):
                r_v = self.resolution_var.get()
                if "4K DCI" in r_v or "4096" in r_v: s_parts.append("4K DCI")
                elif "4K" in r_v or "2160" in r_v: s_parts.append("4K")
                elif "1080" in r_v: s_parts.append("1080p")
                elif "720" in r_v: s_parts.append("720p")
            if hasattr(self, "framerate_var"):
                fps_v = self.framerate_var.get()
                if fps_v and fps_v != "Original":
                    s_parts.append(fps_v)
            if hasattr(self, "container_var"):
                cnt_v = self.container_var.get()
                if cnt_v and cnt_v != "Auto":
                    s_parts.append(cnt_v)
            if hasattr(self, "audio_var"):
                aud_v = normalize_audio_choice(self.audio_var.get())
                if aud_v == "Remove Audio":
                    s_parts.append("No Audio")
                elif aud_v == "LPCM (24-bit)":
                    s_parts.append("LPCM")
                elif aud_v == "Copy (Original)":
                    s_parts.append("Copy Audio")
                elif aud_v == "AAC":
                    s_parts.append("AAC")
            if hasattr(self, "quality_slider"):
                q = int(round(float(self.quality_slider.get())))
                s_parts.append(f"Q{q}" if enc == "AppleMediaEngine" else f"CRF {q}")
            if hasattr(self, "denoise_var"):
                dv = self.denoise_var.get()
                if dv in ("Light", "Denoise: Light"): s_parts.append("NR-L")
                elif dv in ("Full", "Denoise: Full"): s_parts.append("NR")
            if hasattr(self, "preset_var") and (self.preset_var.get() == "Alpha Split (Fill + Matte)" or self.presets.get(self.preset_var.get(), {}).get("alpha_split", False)):
                s_parts.append("Fill+Matte")
            return " • ".join(s_parts)
        except Exception:
            return ""

    def load_saved_auto_start(self):
        try:
            if os.path.exists(AUTO_START_FILE):
                with open(AUTO_START_FILE, "r", encoding="utf-8") as f:
                    return f.read().strip() == "1"
        except Exception: pass
        return False

    def save_auto_start(self, val):
        try:
            os.makedirs(USER_PRESETS_DIR, exist_ok=True)
            with open(AUTO_START_FILE, "w", encoding="utf-8") as f:
                f.write("1" if val else "0")
        except Exception: pass

    def launch_new_instance(self):
        try:
            if getattr(sys, "frozen", False):
                app_bundle = os.path.abspath(os.path.join(os.path.dirname(sys.executable), "..", ".."))
                if app_bundle.endswith(".app") and os.path.isdir(app_bundle):
                    subprocess.Popen(["open", "-n", app_bundle])
                else:
                    subprocess.Popen([sys.executable])
            else:
                subprocess.Popen([sys.executable, os.path.abspath(__file__)])
        except Exception as e:
            self.append_log(f"[ERROR] Could not open new instance: {e}\n")

    def toggle_auto_start(self):
        val = bool(self.switch_auto_start.get())
        self.auto_start = val
        self.save_auto_start(val)

    def load_saved_idle_only(self):
        try:
            if os.path.exists(IDLE_ONLY_FILE):
                with open(IDLE_ONLY_FILE, "r", encoding="utf-8") as f:
                    return f.read().strip() == "1"
        except Exception: pass
        return False

    def save_idle_only(self, val):
        try:
            os.makedirs(USER_PRESETS_DIR, exist_ok=True)
            with open(IDLE_ONLY_FILE, "w", encoding="utf-8") as f:
                f.write("1" if val else "0")
        except Exception: pass

    def load_saved_idle_delay(self):
        try:
            if os.path.exists(IDLE_DELAY_FILE):
                with open(IDLE_DELAY_FILE, "r", encoding="utf-8") as f:
                    v = int(f.read().strip())
                    if v in (3, 5, 10, 15, 30, 60):
                        return v
        except Exception: pass
        return 5

    def save_idle_delay(self, val):
        try:
            os.makedirs(USER_PRESETS_DIR, exist_ok=True)
            with open(IDLE_DELAY_FILE, "w", encoding="utf-8") as f:
                f.write(str(int(val)))
        except Exception: pass

    def _set_idle_delay(self, sec):
        self.idle_delay = int(sec)
        self.save_idle_delay(self.idle_delay)
        self.append_log(f"[INFO] Idle threshold set to {self.idle_delay}s.\n")

    def _show_idle_delay_menu(self, event):
        try:
            menu = tk.Menu(self.root, tearoff=0)
            for s in (3, 5, 10, 15, 30, 60):
                prefix = "✔ " if getattr(self, "idle_delay", 5) == s else "   "
                menu.add_command(label=f"{prefix}Wait {s}s before resuming", command=lambda val=s: self._set_idle_delay(val))
            menu.tk_popup(event.x_root, event.y_root)
        except Exception:
            pass

    def toggle_idle_only(self):
        val = bool(self.switch_idle_only.get())
        self.idle_only = val
        self.save_idle_only(val)
        if not val:
            if self.is_running and not self.is_paused and self.is_idle_paused:
                self._exit_idle_pause(reason_log="▶ [IDLE-END] Idle Only disabled — resuming encoding.\n")
        else:
            if self.is_running and not self.is_paused and not self.is_idle_paused:
                idle_sec = get_system_idle_seconds()
                if idle_sec < float(getattr(self, "idle_delay", 5)):
                    rem = max(1, int(math.ceil(float(self.idle_delay) - idle_sec)))
                    self._enter_idle_pause(wait_rem=rem, busy_app=None, reason_log="❚❚ [IDLE-WAIT] Idle Only enabled — yielding until inactive.\n")

    def _enter_idle_pause(self, wait_rem=0, busy_app=None, reason_log=None):
        with self.process_lock:
            was_idle_paused = self.is_idle_paused
            self.is_idle_paused = True
            self._idle_wait_rem = max(0, int(wait_rem))
            self._idle_busy_app = busy_app
            if not self.is_running or self.is_paused:
                return
            if not was_idle_paused:
                for iid in list(self.running_ids | self.suspended_ids):
                    self._update_item_hold_clock(iid)
                for proc in list(self.active_processes.values()):
                    if proc and proc.poll() is None:
                        safe_killpg(proc, signal.SIGSTOP)
        if not was_idle_paused:
            self.set_app_state("idle_wait")
        if reason_log and not was_idle_paused:
            self.append_log(reason_log)

    def _exit_idle_pause(self, reason_log=None):
        with self.process_lock:
            if not self.is_idle_paused:
                return
            self.is_idle_paused = False
            self._idle_busy_app = None
            self._idle_wait_rem = 0
            if not self.is_running or self.is_paused:
                return
            for iid in list(self.running_ids | self.suspended_ids):
                self._update_item_hold_clock(iid)
            self.set_app_state("encoding")
            for item_id in list(self.running_ids):
                proc = self.active_processes.get(item_id)
                if proc and proc.poll() is None:
                    safe_killpg(proc, signal.SIGCONT)
        if reason_log:
            self.append_log(reason_log)
        self.rebalance_concurrency()

    def _idle_monitor_loop(self):
        last_badge_state = None
        while not getattr(self, "_closing_app", False):
            try:
                if self.is_running and self.idle_only and not self.is_paused:
                    idle_sec = get_system_idle_seconds()
                    delay = float(getattr(self, "idle_delay", 5))
                    if idle_sec < delay:
                        rem = max(1, int(math.ceil(delay - idle_sec)))
                        was_paused = self.is_idle_paused
                        self._cached_nle_busy = None
                        self._enter_idle_pause(
                            wait_rem=rem,
                            busy_app=None,
                            reason_log="❚❚ [IDLE-WAIT] User activity detected — yielding CPU & GPU.\n" if not was_paused else None
                        )
                        cur_badge = ("wait", rem)
                        if last_badge_state != cur_badge:
                            last_badge_state = cur_badge
                            self.set_app_state("idle_wait")
                    else:
                        now_m = time.monotonic()
                        if self.is_idle_paused and (now_m - getattr(self, "_last_nle_check", 0.0)) >= 2.0:
                            self._last_nle_check = now_m
                            self._cached_nle_busy = get_active_pro_app_busy()
                        elif not self.is_idle_paused:
                            self._cached_nle_busy = None
                        busy_app = self._cached_nle_busy
                        if busy_app:
                            was_paused = self.is_idle_paused
                            self._enter_idle_pause(
                                wait_rem=0,
                                busy_app=busy_app,
                                reason_log=f"❚❚ [IDLE-WAIT] {busy_app} active — yielding CPU & GPU.\n" if not was_paused else None
                            )
                            cur_badge = ("busy", busy_app)
                            if last_badge_state != cur_badge:
                                last_badge_state = cur_badge
                                self.set_app_state("idle_wait")
                        else:
                            last_badge_state = None
                            if self.is_idle_paused:
                                self._exit_idle_pause(reason_log="▶ [IDLE-RESUME] System idle — resuming encode at full capacity.\n")
                    time.sleep(0.25)
                else:
                    last_badge_state = None
                    if self.is_idle_paused and (not self.idle_only or not self.is_running):
                        if self.is_running and not self.is_paused:
                            self._exit_idle_pause()
                        else:
                            self.is_idle_paused = False
                            self._idle_busy_app = None
                            self._idle_wait_rem = 0
                    time.sleep(0.5)
            except Exception:
                time.sleep(0.5)

    def load_saved_tag_settings(self):
        try:
            if os.path.exists(TAG_SETTINGS_FILE):
                with open(TAG_SETTINGS_FILE, "r", encoding="utf-8") as f:
                    return f.read().strip() == "1"
        except Exception: pass
        return False

    def save_tag_settings(self, val):
        try:
            os.makedirs(USER_PRESETS_DIR, exist_ok=True)
            with open(TAG_SETTINGS_FILE, "w", encoding="utf-8") as f:
                f.write("1" if val else "0")
        except Exception: pass

    def toggle_tag_settings(self):
        val = bool(self.cb_tag_settings.get())
        self.tag_settings = val
        self.save_tag_settings(val)
        self.apply_settings_to_selected()

    def _denoise_val_to_label(self, val):
        if val in ("light", "Light", "Denoise: Light"):
            return "Light"
        elif val in (True, "full", "Full", "Denoise: Full", "standard"):
            return "Full"
        return "Off"

    def _denoise_label_to_val(self, lbl):
        if lbl in ("Light", "Denoise: Light"):
            return "light"
        elif lbl in ("Full", "Denoise: Full"):
            return True
        return False

    def _style_denoise_menu(self):
        if not hasattr(self, "denoise_cb") or not hasattr(self, "denoise_var"):
            return
        is_on = (self.denoise_var.get() not in ("Off", "Denoise: Off"))
        self.denoise_cb.configure(
            fg_color=ULTRA_BG if is_on else "#1a1a1a",
            button_color=ULTRA_BORDER if is_on else "#242424",
            button_hover_color=ULTRA_BG_HOVER if is_on else "#2e2e2e",
            text_color=ULTRA_TEXT if is_on else TEXT_MUTED
        )

    def on_denoise_change(self, choice=None):
        self._style_denoise_menu()
        self.mark_custom_settings()

    def update_settings_header_label(self):
        if not hasattr(self, "lbl_settings_toggle"):
            return
        arrow = "▼" if getattr(self, "settings_expanded", True) else "▶"
        sel = getattr(self, "selected_queue_ids", set())
        if not sel:
            self.lbl_settings_toggle.configure(text=f"{arrow}  ENCODING SETTINGS", text_color=TEXT_MUTED)
        elif len(sel) == 1:
            item_id = next(iter(sel))
            with self.queue_lock:
                item = self.items_by_id.get(item_id)
                name = item.get("filename", f"Item #{item_id}") if item else f"Item #{item_id}"
            disp_n = (name[:25] + "...") if len(name) > 28 else name
            self.lbl_settings_toggle.configure(text=f"{arrow}  SETTINGS (Editing: {disp_n})", text_color=ULTRA_TEXT)
        else:
            self.lbl_settings_toggle.configure(text=f"{arrow}  SETTINGS (Editing {len(sel)} Selected)", text_color=ULTRA_TEXT)

    def update_settings_summary(self):
        if hasattr(self, "lbl_settings_summary"):
            sel = getattr(self, "selected_queue_ids", set())
            if sel:
                self.lbl_settings_summary.configure(text="✕ Deselect", text_color=ULTRA_TEXT)
            elif not getattr(self, "settings_expanded", True):
                self.lbl_settings_summary.configure(text=self.get_settings_summary_str(), text_color=TEXT_MUTED)
            else:
                self.lbl_settings_summary.configure(text="", text_color=TEXT_MUTED)

    def _on_settings_summary_click(self):
        if getattr(self, "selected_queue_ids", set()):
            self.clear_selection()
        else:
            self.toggle_settings_panel()

    def toggle_settings_panel(self):
        self.settings_expanded = not self.settings_expanded
        try:
            os.makedirs(USER_PRESETS_DIR, exist_ok=True)
            with open(SETTINGS_STATE_FILE, "w", encoding="utf-8") as f:
                f.write("1" if self.settings_expanded else "0")
        except Exception: pass
        self.update_settings_header_label()
        if self.settings_expanded:
            self.settings_body.pack(fill="x", padx=0, pady=(0, 4))
        else:
            self.settings_body.pack_forget()
        self.update_settings_summary()

    def load_batch_expanded_state(self):
        try:
            if os.path.exists(BATCH_STATE_FILE):
                with open(BATCH_STATE_FILE, "r", encoding="utf-8") as f:
                    return f.read().strip() != "0"
        except Exception: pass
        return True

    def load_saved_batch_height(self):
        default_h = int(3.5 * QuartzActiveJobsCanvas.ROW_STEP) + 4
        try:
            if os.path.exists(BATCH_HEIGHT_FILE):
                with open(BATCH_HEIGHT_FILE, "r", encoding="utf-8") as f:
                    val = int(f.read().strip())
                    if 42 <= val <= 800:
                        return val
        except Exception: pass
        return default_h

    def save_batch_height(self, h):
        try:
            os.makedirs(USER_PRESETS_DIR, exist_ok=True)
            with open(BATCH_HEIGHT_FILE, "w", encoding="utf-8") as f:
                f.write(str(int(h)))
        except Exception: pass

    def toggle_batch_panel(self):
        self.batch_expanded = not self.batch_expanded
        try:
            os.makedirs(USER_PRESETS_DIR, exist_ok=True)
            with open(BATCH_STATE_FILE, "w", encoding="utf-8") as f:
                f.write("1" if self.batch_expanded else "0")
        except Exception: pass
        if self.batch_expanded:
            self.lbl_batch_toggle.configure(text="▼")
            self.batch_progress_bar.pack_configure(pady=(0, 6))
            self.batch_body.pack(fill="x", padx=0, pady=(0, 4))
            self.update_active_jobs_layout()
        else:
            self.lbl_batch_toggle.configure(text="▶")
            self.batch_progress_bar.pack_configure(pady=(0, 10))
            self.batch_body.pack_forget()

    def _on_active_resizer_press(self, event):
        self._resizer_start_y = event.y_root
        self._resizer_start_h = getattr(self, "active_jobs_height", int(3.5 * QuartzActiveJobsCanvas.ROW_STEP) + 4)

    def _on_active_resizer_motion(self, event):
        if not hasattr(self, "_resizer_start_y"):
            return
        delta = event.y_root - self._resizer_start_y
        new_h = max(42, min(600, int(self._resizer_start_h + delta)))
        self.active_jobs_height = new_h
        self.update_active_jobs_layout()

    def _on_active_resizer_release(self, event):
        self.save_batch_height(self.active_jobs_height)

    def get_saved_preset_choice(self):
        try:
            if os.path.exists(LAST_PRESET_FILE):
                with open(LAST_PRESET_FILE, "r", encoding="utf-8") as f:
                    saved = f.read().strip()
                    if saved in self.presets: return saved
        except Exception: pass
        return "Log Footage"

    def save_last_preset_choice(self, preset_name):
        try:
            os.makedirs(USER_PRESETS_DIR, exist_ok=True)
            with open(LAST_PRESET_FILE, "w", encoding="utf-8") as f: f.write(preset_name.strip())
        except Exception: pass

    def load_presets(self):
        self.presets = get_default_presets()
        try:
            if os.path.exists(USER_PRESETS_FILE):
                with open(USER_PRESETS_FILE, "r") as f:
                    user_data = json.load(f)
                    if isinstance(user_data, dict):
                        for k, v in user_data.items():
                            if k not in DEFAULT_PRESETS or k == "Custom": self.presets[k] = v
        except Exception as e: print(f"[WARNING] Could not load presets: {e}")

    def save_presets_to_disk(self):
        try:
            os.makedirs(USER_PRESETS_DIR, exist_ok=True)
            custom_only = {k: v for k, v in self.presets.items() if k not in DEFAULT_PRESETS or k == "Custom"}
            with open(USER_PRESETS_FILE, "w", encoding="utf-8") as f: json.dump(custom_only, f, indent=2)
        except Exception as e: self.append_log(f"[ERROR] Presets write error: {e}\n")

    def kill_own_processes(self):
        threads_to_join = []
        with self.process_lock:
            self.cancel_requested = True
            procs = list(self.active_processes.values())
            for proc in procs:
                try:
                    if proc and proc.poll() is None:
                        safe_killpg(proc, signal.SIGCONT, signal.SIGKILL)
                except Exception: pass
            for proc in procs:
                try:
                    if proc:
                        proc.wait(timeout=0.3)
                except Exception: pass
            self.active_processes.clear()
            self.running_ids.clear()
            self.suspended_ids.clear()
            threads_to_join = [t for t in getattr(self, "worker_threads", []) if t.is_alive()]
            self.worker_threads = []
            out_items = list(getattr(self, "active_output_files", {}).values())
            if hasattr(self, "active_output_files"):
                self.active_output_files.clear()
        for t in threads_to_join:
            try:
                t.join(timeout=0.5)
            except Exception: pass
        for out_f, lk_f in out_items:
            if out_f and os.path.exists(out_f):
                try:
                    os.remove(out_f)
                except OSError: pass
            release_output_path(lk_f)
        cleanup_system_ffmpeg(force_all=False)

    def on_close(self):
        if hasattr(self, "preset_var") and self.preset_var.get() == "Custom" and not getattr(self, "selected_queue_ids", None):
            self.mark_custom_settings()
        with self.process_lock: has_running = bool(self.active_processes or self.retrying_ids or self.suspended_ids)
        if self.is_running and has_running:
            if messagebox.askyesno("Quit MediaEngine", "Encodes are in progress. Stop them and quit?"):
                self._closing_app = True
                self.cancel_requested = True
                self.save_queue_state()
                self.kill_own_processes()
                cleanup_system_ffmpeg()
                self.root.destroy()
        else:
            self._closing_app = True
            self.save_queue_state()
            self.kill_own_processes()
            cleanup_system_ffmpeg()
            self.root.destroy()

    def preflight_check(self):
        missing = []
        if not os.path.exists(FFMPEG_BIN) and not shutil.which("ffmpeg"): missing.append("ffmpeg")
        if not os.path.exists(FFPROBE_BIN) and not shutil.which("ffprobe"): missing.append("ffprobe")
        if missing:
            msg = f"Missing static components: {', '.join(missing)}."
            messagebox.showwarning("Encoder Notice", msg)
            self.append_log(f"[WARNING] {msg}\n")
        self.append_log(f"[INFO] Hardware detected: {self.chip_name} ({self.engine_multiplier} video encode engine{'s' if self.engine_multiplier > 1 else ''}).\n")

        def _bg_probe():
            global HAS_VT_422, HAS_VT_SPATIAL_AQ, DEFAULT_CHROMA
            cleanup_system_ffmpeg(force_all=False)
            vt_422 = check_vt_422_support()
            vt_aq = check_vt_spatial_aq_support()
            HAS_VT_422 = vt_422
            DEFAULT_CHROMA = "10-Bit 4:2:2" if vt_422 else "10-Bit 4:2:0"
            HAS_VT_SPATIAL_AQ = vt_aq

            def _apply_probe_results():
                if not vt_422:
                    for p in self.presets.values():
                        if isinstance(p, dict) and p.get("chroma") == "10-Bit 4:2:2":
                            p["chroma"] = "10-Bit 4:2:0"
                    self.sync_encoder_ui()
                    self.update_settings_summary()
                    self.append_log("[INFO] Hardware 10-Bit 4:2:2 is unavailable in VideoToolbox on this system. Defaulted to 10-Bit 4:2:0.\n")
                if not vt_aq:
                    self.append_log("[INFO] FFmpeg build does not support -spatial_aq. Spatial AQ disabled.\n")

            try:
                self.root.after(0, _apply_probe_results)
            except Exception:
                pass

        threading.Thread(target=_bg_probe, daemon=True).start()


    def setup_ui(self):
        self.main_container = ctk.CTkFrame(self.root, fg_color="transparent")
        self.main_container.pack(fill="both", expand=True, padx=16, pady=16)

        header_frame = ctk.CTkFrame(self.main_container, fg_color="transparent")
        header_frame.pack(fill="x", pady=(0, 10))

        self.title_lbl = ctk.CTkLabel(
            header_frame, text="MediaEngine",
            font=ctk.CTkFont(family="SF Pro Display", size=18, weight="bold"),
            text_color=TEXT_PRIMARY,
            cursor="hand2"
        )
        self.title_lbl.pack(side="left")
        self.title_lbl.bind("<Button-1>", lambda e: self.open_user_manual())
        self.title_lbl.bind("<Enter>", lambda e: self.title_lbl.configure(text_color=ULTRA_TEXT))
        self.title_lbl.bind("<Leave>", lambda e: self.title_lbl.configure(text_color=TEXT_PRIMARY))


        self.theme_dot = tk.Canvas(header_frame, width=18, height=18, bg=BG_MAIN, bd=0, highlightthickness=0, cursor="hand2")
        self.theme_dot.pack(side="left", padx=(8, 0), pady=(1, 0))
        self.draw_theme_dot()
        self.theme_dot.bind("<Button-1>", self._on_theme_dot_click)
        self.theme_dot.bind("<Button-2>", self._show_theme_dot_menu)
        self.theme_dot.bind("<Button-3>", self._show_theme_dot_menu)
        self.theme_dot.bind("<Control-Button-1>", self._show_theme_dot_menu)
        self.theme_dot.bind("<Double-Button-1>", lambda e: self.reset_default_theme_color())

        self.status_badge = ctk.CTkLabel(
            header_frame, text="● IDLE", width=142, anchor="center",
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"),
            text_color=DONE_GREEN, fg_color=DONE_BG, corner_radius=6, padx=10, pady=3
        )
        self.status_badge.pack(side="right")


        self.switch_auto_start = ctk.CTkSwitch(
            header_frame, text="Auto Start",
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"),
            text_color=TEXT_PRIMARY,
            fg_color="#222222",
            progress_color=ULTRA_BG,
            button_color=ULTRA_TEXT,
            button_hover_color=ULTRA_TEXT_HOVER,
            command=self.toggle_auto_start,
            width=42, height=20, switch_width=36, switch_height=18
        )
        if getattr(self, "auto_start", False):
            self.switch_auto_start.select()
        else:
            self.switch_auto_start.deselect()
        self.switch_auto_start.pack(side="right", padx=(0, 12))

        self.switch_idle_only = ctk.CTkSwitch(
            header_frame, text="Idle Only",
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"),
            text_color=TEXT_PRIMARY,
            fg_color="#222222",
            progress_color=ULTRA_BG,
            button_color=ULTRA_TEXT,
            button_hover_color=ULTRA_TEXT_HOVER,
            command=self.toggle_idle_only,
            width=42, height=20, switch_width=36, switch_height=18
        )
        if getattr(self, "idle_only", False):
            self.switch_idle_only.select()
        else:
            self.switch_idle_only.deselect()
        self.switch_idle_only.pack(side="right", padx=(0, 12))
        self.switch_idle_only.bind("<Button-2>", self._show_idle_delay_menu, add="+")
        self.switch_idle_only.bind("<Button-3>", self._show_idle_delay_menu, add="+")
        self.switch_idle_only.bind("<Control-Button-1>", self._show_idle_delay_menu, add="+")

        self.btn_new_instance = ctk.CTkButton(
            header_frame, text="＋ New Window", width=112, height=26, corner_radius=6,
            fg_color=NEUTRAL_BTN, hover_color=NEUTRAL_BTN_HOVER, text_color=TEXT_PRIMARY,
            font=ctk.CTkFont(family="SF Pro Text", size=12, weight="bold"),
            command=self.launch_new_instance
        )
        self.btn_new_instance.pack(side="right", padx=(0, 12))

        # Settings Card (Collapsible Accordion)
        self.settings_card = ctk.CTkFrame(self.main_container, fg_color=CARD_BG, border_width=0, corner_radius=12)
        self.settings_card.pack(fill="x", pady=(0, 8))

        self.settings_header = ctk.CTkFrame(self.settings_card, fg_color="transparent", cursor="hand2")
        self.settings_header.pack(fill="x", padx=14, pady=(8, 8))
        self.settings_header.bind("<Button-1>", lambda e: self.toggle_settings_panel())

        arrow_init = "▼  ENCODING SETTINGS" if self.settings_expanded else "▶  ENCODING SETTINGS"
        self.lbl_settings_toggle = ctk.CTkLabel(
            self.settings_header, text=arrow_init,
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), text_color=TEXT_MUTED, cursor="hand2",
            pady=4
        )
        self.lbl_settings_toggle.pack(side="left")
        self.lbl_settings_toggle.bind("<Button-1>", lambda e: self.toggle_settings_panel())

        self.lbl_settings_summary = ctk.CTkLabel(
            self.settings_header, text="",
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), text_color=TEXT_MUTED, cursor="hand2",
            pady=4
        )
        self.lbl_settings_summary.pack(side="right")
        self.lbl_settings_summary.bind("<Button-1>", lambda e: self._on_settings_summary_click())

        self.settings_body = ctk.CTkFrame(self.settings_card, fg_color="transparent")
        if self.settings_expanded:
            self.settings_body.pack(fill="x", padx=0, pady=(0, 4))

        # Row 1: Presets
        r1 = ctk.CTkFrame(self.settings_body, fg_color="transparent")
        r1.pack(fill="x", padx=14, pady=3)
        ctk.CTkLabel(r1, text="Preset", width=65, anchor="w", font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")).pack(side="left")

        self.preset_var = ctk.StringVar(value="Log Footage")
        self.preset_cb = ctk.CTkOptionMenu(
            r1, values=list(self.presets.keys()), variable=self.preset_var, command=self.on_preset_change,
            fg_color="#1a1a1a", button_color="#242424", button_hover_color="#2e2e2e", corner_radius=8, height=30,
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), dropdown_font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")
        )
        self.preset_cb.pack(side="left", fill="x", expand=True, padx=(0, 6))

        self.btn_save_preset = ctk.CTkButton(
            r1, text="Save", width=60, height=30, corner_radius=8, fg_color=NEUTRAL_BTN, hover_color=NEUTRAL_BTN_HOVER,
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), command=self.save_current_as_preset
        )
        self.btn_save_preset.pack(side="left", padx=(0, 4))

        self.btn_del_preset = ctk.CTkButton(
            r1, text="Delete", width=65, height=30, corner_radius=8, fg_color=NEUTRAL_BTN, hover_color=NEUTRAL_BTN_HOVER,
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), command=self.delete_selected_preset
        )
        self.btn_del_preset.pack(side="left")

        # Row 2: Codec, Encoder, Format
        r2 = ctk.CTkFrame(self.settings_body, fg_color="transparent")
        r2.pack(fill="x", padx=14, pady=3)

        ctk.CTkLabel(r2, text="Codec", width=65, anchor="w", font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")).pack(side="left")
        self.codec_var = ctk.StringVar(value="HEVC (H.265)")
        self.codec_cb = ctk.CTkOptionMenu(r2, values=["HEVC (H.265)", "H.264"], variable=self.codec_var, command=self.on_codec_menu_change, width=135, height=30, corner_radius=8, fg_color="#1a1a1a", button_color="#242424", button_hover_color="#2e2e2e", font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), dropdown_font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"))
        self.codec_cb.pack(side="left", padx=(0, 10))

        ctk.CTkLabel(r2, text="Engine", width=46, anchor="w", font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")).pack(side="left")
        self.encoder_var = ctk.StringVar(value="AppleMediaEngine")
        self.encoder_cb = ctk.CTkOptionMenu(r2, values=["AppleMediaEngine", "CPU"], variable=self.encoder_var, command=self.on_encoder_menu_change, width=155, height=30, corner_radius=8, fg_color="#1a1a1a", button_color="#242424", button_hover_color="#2e2e2e", font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), dropdown_font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"))
        self.encoder_cb.pack(side="left", padx=(0, 10))

        ctk.CTkLabel(r2, text="Format", width=46, anchor="w", font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")).pack(side="left")
        self.chroma_var = ctk.StringVar(value=DEFAULT_CHROMA)
        chroma_opts = ["10-Bit 4:2:2", "10-Bit 4:2:0", "8-Bit 4:2:0"] if HAS_VT_422 else ["10-Bit 4:2:0", "8-Bit 4:2:0"]
        self.chroma_cb = ctk.CTkOptionMenu(r2, values=chroma_opts, variable=self.chroma_var, command=lambda v: self.mark_custom_settings(), height=30, corner_radius=8, fg_color="#1a1a1a", button_color="#242424", button_hover_color="#2e2e2e", font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), dropdown_font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"))
        self.chroma_cb.pack(side="left", fill="x", expand=True)

        # Row 2.5: Resolution, Framerate & Container Dropdowns
        r_res = ctk.CTkFrame(self.settings_body, fg_color="transparent")
        r_res.pack(fill="x", padx=14, pady=3)
        ctk.CTkLabel(r_res, text="Resolution", width=65, anchor="w", font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")).pack(side="left")
        self.resolution_var = ctk.StringVar(value="Original")
        self.resolution_cb = ctk.CTkOptionMenu(
            r_res, values=["Original", "4K DCI (4096x2160)", "4K UHD (2160p)", "1080p (Full HD)", "720p (HD)"],
            variable=self.resolution_var, command=lambda v: self.mark_custom_settings(),
            width=155, height=30, corner_radius=8, fg_color="#1a1a1a", button_color="#242424", button_hover_color="#2e2e2e",
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), dropdown_font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")
        )
        self.resolution_cb.pack(side="left", padx=(0, 10))

        ctk.CTkLabel(r_res, text="Framerate", width=60, anchor="w", font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")).pack(side="left")
        self.framerate_var = ctk.StringVar(value="Original")
        self.framerate_cb = ctk.CTkOptionMenu(
            r_res, values=["Original", "60 fps", "59.94 fps", "50 fps", "30 fps", "29.97 fps", "25 fps", "24 fps", "23.976 fps"],
            variable=self.framerate_var, command=lambda v: self.mark_custom_settings(),
            width=105, height=30, corner_radius=8, fg_color="#1a1a1a", button_color="#242424", button_hover_color="#2e2e2e",
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), dropdown_font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")
        )
        self.framerate_cb.pack(side="left", padx=(0, 10))

        ctk.CTkLabel(r_res, text="Container", width=60, anchor="w", font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")).pack(side="left")
        self.container_var = ctk.StringVar(value="Auto")
        self.container_cb = ctk.CTkOptionMenu(
            r_res, values=["Auto", "MP4", "MOV"],
            variable=self.container_var, command=lambda v: self.mark_custom_settings(),
            height=30, corner_radius=8, fg_color="#1a1a1a", button_color="#242424", button_hover_color="#2e2e2e",
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), dropdown_font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")
        )
        self.container_cb.pack(side="left", fill="x", expand=True)

        # Row 2.6: Audio & Denoise
        r_audio = ctk.CTkFrame(self.settings_body, fg_color="transparent")
        r_audio.pack(fill="x", padx=14, pady=3)
        ctk.CTkLabel(r_audio, text="Audio", width=65, anchor="w", font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")).pack(side="left")
        self.audio_var = ctk.StringVar(value="Auto")
        self.audio_cb = ctk.CTkOptionMenu(
            r_audio, values=["Auto", "AAC", "LPCM (24-bit)", "Copy (Original)", "Remove Audio"],
            variable=self.audio_var, command=lambda v: self.mark_custom_settings(),
            width=155, height=30, corner_radius=8, fg_color="#1a1a1a", button_color="#242424", button_hover_color="#2e2e2e",
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), dropdown_font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")
        )
        self.audio_cb.pack(side="left", padx=(0, 10))

        ctk.CTkLabel(r_audio, text="Denoise", width=60, anchor="w", font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")).pack(side="left")
        self.denoise_var = ctk.StringVar(value="Full")
        self.denoise_cb = ctk.CTkOptionMenu(
            r_audio, values=["Off", "Light", "Full"],
            variable=self.denoise_var, command=self.on_denoise_change,
            width=105, height=30, corner_radius=8,
            fg_color=ULTRA_BG, button_color=ULTRA_BORDER, button_hover_color=ULTRA_BG_HOVER,
            text_color=ULTRA_TEXT,
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"),
            dropdown_font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")
        )
        self.denoise_cb.pack(side="left", padx=(0, 10))

        self.cb_tag_settings = ctk.CTkCheckBox(
            r_audio, text="Append Settings",
            font=ctk.CTkFont(family="SF Pro Text", size=12, weight="bold"),
            text_color=TEXT_PRIMARY,
            fg_color=ULTRA_BG,
            hover_color=ULTRA_BG_HOVER,
            border_color=ULTRA_BORDER,
            checkmark_color=ULTRA_TEXT,
            corner_radius=4,
            width=18, height=18, checkbox_width=18, checkbox_height=18,
            command=self.toggle_tag_settings
        )
        if getattr(self, "tag_settings", False):
            self.cb_tag_settings.select()
        else:
            self.cb_tag_settings.deselect()
        self.cb_tag_settings.pack(side="right")

        # Row 3: Quality
        r_quality = ctk.CTkFrame(self.settings_body, fg_color="transparent")
        r_quality.pack(fill="x", padx=14, pady=3)
        self.lbl_quality_title = ctk.CTkLabel(r_quality, text="Quality", width=65, anchor="w", font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"))
        self.lbl_quality_title.pack(side="left")
        self.lbl_quality_val = SplitValueLabel(r_quality, width=255)
        self.lbl_quality_val.configure(text="69 (High)")
        self.lbl_quality_val.pack(side="right")
        self.lbl_quality_val.bind("<Button-1>", lambda e: self.edit_quality_dialog())
        btn_q_minus = ctk.CTkButton(r_quality, text="−", width=22, height=22, corner_radius=6, fg_color="transparent", hover_color=ULTRA_BG, text_color=TEXT_PRIMARY, font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), command=lambda: self.step_quality(-1))
        btn_q_minus.pack(side="left", padx=(0, 4))
        btn_q_plus = ctk.CTkButton(r_quality, text="+", width=22, height=22, corner_radius=6, fg_color="transparent", hover_color=ULTRA_BG, text_color=TEXT_PRIMARY, font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), command=lambda: self.step_quality(1))
        btn_q_plus.pack(side="right", padx=(4, 10))
        self.quality_slider = ctk.CTkSlider(r_quality, from_=1, to=100, number_of_steps=99, command=self.on_quality_slider_change, height=18, fg_color="#222222", progress_color=ULTRA_BG, button_color=ULTRA_TEXT, button_hover_color=ULTRA_TEXT_HOVER)
        self.quality_slider.set(69)
        self.quality_slider.pack(side="left", fill="x", expand=True)
        self.quality_slider.bind("<ButtonRelease-1>", lambda e: self.mark_custom_settings())

        for _sl in (self.quality_slider,):
            for _w in (_sl, getattr(_sl, "_canvas", None)):
                if _w:
                    for _seq in ("<MouseWheel>", "<TouchpadScroll>", "<Button-4>", "<Button-5>"):
                        try: _w.unbind(_seq)
                        except Exception: pass
                        try: _w.bind(_seq, lambda e: "break")
                        except Exception: pass

        # Row 5: Parallel Buttons (Sequential, Balanced, Turbo)
        r_parallel = ctk.CTkFrame(self.settings_body, fg_color="transparent")
        r_parallel.pack(fill="x", padx=14, pady=3)
        ctk.CTkLabel(r_parallel, text="Parallel", width=65, anchor="w", font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")).pack(side="left")

        btn_p_wrap = ctk.CTkFrame(r_parallel, fg_color="transparent")
        btn_p_wrap.pack(side="left", fill="x", expand=True)
        btn_p_wrap.grid_columnconfigure((0, 1, 2), weight=1, uniform="parallel_btn")

        self.btn_parallel_seq = ctk.CTkButton(
            btn_p_wrap, text="Sequential", height=30, corner_radius=8,
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"),
            command=lambda: self.set_concurrency_mode("Sequential")
        )
        self.btn_parallel_seq.grid(row=0, column=0, sticky="ew", padx=(0, 4))

        self.btn_parallel_bal = ctk.CTkButton(
            btn_p_wrap, text="Balanced", height=30, corner_radius=8,
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"),
            command=lambda: self.set_concurrency_mode("Balanced")
        )
        self.btn_parallel_bal.grid(row=0, column=1, sticky="ew", padx=(0, 4))

        self.btn_parallel_turbo = ctk.CTkButton(
            btn_p_wrap, text="Turbo", height=30, corner_radius=8,
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"),
            command=lambda: self.set_concurrency_mode("Turbo")
        )
        self.btn_parallel_turbo.grid(row=0, column=2, sticky="ew", padx=0)
        self.update_concurrency_buttons_ui()

        # Row 6: Output
        r4 = ctk.CTkFrame(self.settings_body, fg_color="transparent")
        r4.pack(fill="x", padx=14, pady=(3, 10))
        ctk.CTkLabel(r4, text="Output", width=65, anchor="w", font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold")).pack(side="left")
        self.dest_var = ctk.StringVar(value=self.load_saved_output_dir())
        self.dest_var.trace_add("write", self._debounce_dest_change)
        browse_btn = ctk.CTkButton(r4, text="Browse", width=66, height=30, corner_radius=8, fg_color=NEUTRAL_BTN, hover_color=NEUTRAL_BTN_HOVER, font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), command=self.browse_dest)
        browse_btn.pack(side="right")
        self.dest_entry = ctk.CTkEntry(r4, textvariable=self.dest_var, height=30, corner_radius=8, fg_color="#1a1a1a", border_width=0, font=ctk.CTkFont(family="SF Pro Text", size=13))
        self.dest_entry.pack(side="left", fill="x", expand=True, padx=(0, 10))
        self.dest_entry.bind("<FocusOut>", self._on_dest_changed, add="+")
        self.dest_entry.bind("<Return>", self._on_dest_changed, add="+")
        self.dest_entry.bind("<KP_Enter>", self._on_dest_changed, add="+")

        # Status Card (Collapsible Batch Accordion)
        self.status_card = ctk.CTkFrame(self.main_container, fg_color=CARD_BG, border_width=0, corner_radius=12)
        self.status_card.pack(fill="x", pady=(0, 10))

        self.batch_header = ctk.CTkFrame(self.status_card, fg_color="transparent", cursor="hand2")
        self.batch_header.pack(fill="x", padx=14, pady=(8, 6))
        self.batch_header.bind("<Button-1>", lambda e: self.toggle_batch_panel())

        batch_arrow_init = "▼" if self.batch_expanded else "▶"
        self.lbl_batch_toggle = ctk.CTkLabel(
            self.batch_header, text=batch_arrow_init,
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), text_color=TEXT_MUTED, cursor="hand2"
        )
        self.lbl_batch_toggle.pack(side="left", padx=(0, 6))
        self.lbl_batch_toggle.bind("<Button-1>", lambda e: self.toggle_batch_panel())

        self.lbl_batch_status = ctk.CTkLabel(
            self.batch_header, text="Queue is empty",
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), text_color=TEXT_MUTED, cursor="hand2"
        )
        self.lbl_batch_status.pack(side="left")
        self.lbl_batch_status.bind("<Button-1>", lambda e: self.toggle_batch_panel())

        self.lbl_batch_pct = ctk.CTkLabel(
            self.batch_header, text="0%",
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), text_color=TEXT_MUTED, cursor="hand2"
        )
        self.lbl_batch_pct.pack(side="right")
        self.lbl_batch_pct.bind("<Button-1>", lambda e: self.toggle_batch_panel())

        self.batch_progress_bar = ctk.CTkProgressBar(self.status_card, height=6, corner_radius=3, fg_color="#222222", progress_color=ULTRA_TEXT)
        self.batch_progress_bar.set(0)
        self.batch_progress_bar.pack(fill="x", padx=14, pady=(0, 6 if self.batch_expanded else 10))

        self.batch_body = ctk.CTkFrame(self.status_card, fg_color="transparent")
        if self.batch_expanded:
            self.batch_body.pack(fill="x", padx=0, pady=(0, 4))

        self.active_jobs_wrap = ctk.CTkFrame(self.batch_body, fg_color="transparent")
        self.active_jobs_wrap.pack(fill="x", padx=10, pady=(0, 10))

        self.active_jobs_inner = ctk.CTkFrame(self.active_jobs_wrap, fg_color="transparent")
        self.active_jobs_inner.pack(fill="x", expand=True)

        self.active_jobs_scrollbar = ctk.CTkScrollbar(self.active_jobs_inner, command=self._on_active_scrollbar_drag, fg_color="transparent", button_color="#262626", button_hover_color="#333333", width=10, height=self.active_jobs_height)
        self.active_jobs_canvas = QuartzActiveJobsCanvas(self.active_jobs_inner, height=self.active_jobs_height, on_layout_needed=self.update_active_jobs_layout, on_job_done_ui=self.on_active_job_done)
        self.active_jobs_canvas.pack(side="left", fill="both", expand=True, padx=(0, 2), pady=0)
        self.active_jobs_canvas.configure(yscrollcommand=self._on_active_jobs_scroll_update)

        self.active_jobs_resizer = ctk.CTkFrame(self.active_jobs_wrap, height=10, fg_color="transparent", cursor="sb_v_double_arrow")
        self.active_jobs_resizer.pack(fill="x", pady=(3, 0))

        self.active_jobs_resizer_grip = ctk.CTkFrame(self.active_jobs_resizer, width=38, height=3, corner_radius=2, fg_color="#262626", cursor="sb_v_double_arrow")
        self.active_jobs_resizer_grip.place(relx=0.5, rely=0.5, anchor="center")

        for w in (self.active_jobs_resizer, self.active_jobs_resizer_grip):
            w.bind("<ButtonPress-1>", self._on_active_resizer_press)
            w.bind("<B1-Motion>", self._on_active_resizer_motion)
            w.bind("<ButtonRelease-1>", self._on_active_resizer_release)
            w.bind("<Enter>", lambda e: self.active_jobs_resizer_grip.configure(fg_color="#383838"))
            w.bind("<Leave>", lambda e: self.active_jobs_resizer_grip.configure(fg_color="#262626"))

        self.update_active_jobs_layout()

        # Action Buttons
        btn_frame = ctk.CTkFrame(self.main_container, fg_color="transparent")
        btn_frame.pack(fill="x", pady=(0, 10))

        self.btn_pause = ctk.CTkButton(btn_frame, text="▶  Start", width=96, height=30, corner_radius=8, font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), command=self.handle_action_button)
        self.btn_pause.pack(side="left", padx=(0, 6))

        self.btn_cancel = ctk.CTkButton(btn_frame, text="⏹  Kill & Skip", width=108, height=30, corner_radius=8, fg_color=NEUTRAL_BTN, hover_color=NEUTRAL_BTN_HOVER, font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), command=self.cancel_current, state="disabled")
        self.btn_cancel.pack(side="left", padx=(0, 6))

        self.btn_clear_done = ctk.CTkButton(btn_frame, text="Clear Finished", width=115, height=30, corner_radius=8, fg_color=NEUTRAL_BTN, hover_color=NEUTRAL_BTN_HOVER, font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), command=self.clear_completed_items)
        self.btn_clear_done.pack(side="left", padx=(0, 6))

        self.btn_clear_queue = ctk.CTkButton(btn_frame, text="Clear Queued", width=110, height=30, corner_radius=8, fg_color=NEUTRAL_BTN, hover_color=NEUTRAL_BTN_HOVER, font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), command=self.clear_queued_items)
        self.btn_clear_queue.pack(side="left")

        self.btn_add_files = ctk.CTkButton(
            btn_frame, text="＋  Files", width=86, height=30, corner_radius=8,
            fg_color=NEUTRAL_BTN, hover_color=NEUTRAL_BTN_HOVER,
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"),
            command=self.add_files_dialog
        )
        self.btn_add_files.pack(side="right")

        self.btn_add_folder = ctk.CTkButton(
            btn_frame, text="＋  Folder", width=92, height=30, corner_radius=8,
            fg_color=NEUTRAL_BTN, hover_color=NEUTRAL_BTN_HOVER,
            font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"),
            command=self.add_folder_dialog
        )
        self.btn_add_folder.pack(side="right", padx=(0, 6))

        # Main Segmented Tab View
        self.tabview = ctk.CTkTabview(
            self.main_container,
            anchor="nw",
            command=self._on_tab_changed,
            fg_color=CARD_BG,
            border_width=0,
            segmented_button_fg_color="#0e0e0e",
            segmented_button_selected_color="#222222",
            segmented_button_selected_hover_color="#2c2c2c",
            segmented_button_unselected_color="#141414",
            segmented_button_unselected_hover_color="#1a1a1a"
        )
        seg_btn = getattr(self.tabview, "_segmented_button", None)
        if seg_btn:
            seg_btn.configure(font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), height=30, corner_radius=8)
        self.tabview.pack(fill="both", expand=True)

        self.tab_queue = self.tabview.add("Batch Queue")
        self.tab_inspector = self.tabview.add("Media Inspector")
        self.tab_logs = self.tabview.add("Live Console")
        _orig_tab_set = self.tabview.set
        def _tab_set_wrapper(name):
            _orig_tab_set(name)
            self._on_tab_changed()
        self.tabview.set = _tab_set_wrapper
        self.tabview.set("Batch Queue")
        if seg_btn:
            seg_btn.configure(font=ctk.CTkFont(family="SF Pro Text", size=13, weight="bold"), height=30, corner_radius=8)

        # Tab 1: Queue
        self.queue_top_bar = ctk.CTkFrame(self.tabview, fg_color="transparent")
        self.btn_select_all = ctk.CTkButton(
            self.queue_top_bar, text="Select All", width=86, height=26, corner_radius=6,
            fg_color=NEUTRAL_BTN, hover_color=NEUTRAL_BTN_HOVER,
            font=ctk.CTkFont(family="SF Pro Text", size=11, weight="bold"),
            command=self.select_all_queue_items
        )
        self.btn_select_all.pack(side="right")

        queue_wrap = ctk.CTkFrame(self.tab_queue, fg_color="transparent")
        queue_wrap.pack(fill="both", expand=True, padx=4, pady=4)

        self.canvas_queue = QuartzQueueCanvas(
            queue_wrap,
            on_remove_item=self.remove_or_cancel_item,
            on_inspect_item=self.inspect_queued_item,
            on_select_item=self.on_queue_item_selected,
            on_reveal_item=self.reveal_completed_item
        )
        self.canvas_queue.pack(side="left", fill="both", expand=True, padx=(0, 4), pady=2)
        self.queue_scrollbar = ctk.CTkScrollbar(queue_wrap, command=self._on_queue_scrollbar_drag, fg_color="transparent", button_color="#262626", button_hover_color="#333333")
        self.queue_scrollbar.pack(side="right", fill="y", pady=2)
        self.canvas_queue.configure(yscrollcommand=self.queue_scrollbar.set)

        # Tab 2: Media Inspector UI
        self.setup_inspector_tab()

        # Tab 3: Console
        self.logs_top_bar = ctk.CTkFrame(self.tabview, fg_color="transparent")
        self.btn_open_log = ctk.CTkButton(
            self.logs_top_bar, text="Open Log", width=80, height=26, corner_radius=6,
            fg_color=NEUTRAL_BTN, hover_color=NEUTRAL_BTN_HOVER,
            font=ctk.CTkFont(family="SF Pro Text", size=11, weight="bold"),
            command=self.open_log_file
        )
        self.btn_open_log.pack(side="right")
        self.btn_open_output_dir = ctk.CTkButton(
            self.logs_top_bar, text="Open Output", width=92, height=26, corner_radius=6,
            fg_color=NEUTRAL_BTN, hover_color=NEUTRAL_BTN_HOVER,
            font=ctk.CTkFont(family="SF Pro Text", size=11, weight="bold"),
            command=self.open_output_folder
        )
        self.btn_open_output_dir.pack(side="right", padx=(0, 6))

        self.log_text = ctk.CTkTextbox(self.tab_logs, font=ctk.CTkFont(family="SF Mono", size=10), fg_color="#0e0e0e", text_color="#d8d8d8", corner_radius=8, border_width=1, border_color="#1e1e1e")
        self.log_text.pack(fill="both", expand=True, padx=4, pady=4)

        def get_log_metrics():
            tb = getattr(self.log_text, "_textbox", None)
            if not tb or not tb.winfo_ismapped(): return None
            view_h = float(tb.winfo_height())
            if view_h <= 0: return None
            top_frac, bot_frac = tb.yview()
            vis_frac = max(0.0001, bot_frac - top_frac)
            return (view_h, view_h, 0.0) if vis_frac >= 0.9999 else (view_h, view_h / vis_frac, top_frac)

        self.log_scroller = QuartzKineticScroller(
            get_view_metrics=get_log_metrics,
            set_view_fraction=lambda f: getattr(self.log_text, "_textbox").yview_moveto(f) if getattr(self.log_text, "_textbox", None) else None,
            after_fn=self.log_text.after,
            cancel_after_fn=self.log_text.after_cancel
        )

        self.scroll_handler = UniversalScrollHandler(
            self.root,
            queue_scroller=self.canvas_queue.scroller,
            active_jobs_scroller=self.active_jobs_canvas.scroller,
            log_scroller=self.log_scroller,
            inspector_scroller=self.inspector_scroller,
            queue_canvas=self.canvas_queue,
            active_jobs_canvas=self.active_jobs_canvas,
            log_textbox=self.log_text,
            inspector_view=self.inspector_text
        )
        self.update_action_button_ui()
        self._on_tab_changed()

    def open_user_manual(self):
        if hasattr(self, "_manual_window") and self._manual_window and self._manual_window.winfo_exists():
            self._manual_window.lift()
            self._manual_window.focus_force()
            return

        # Center the manual directly over the main window
        self.root.update_idletasks()
        rx, ry = self.root.winfo_rootx(), self.root.winfo_rooty()
        rw, rh = self.root.winfo_width(), self.root.winfo_height()
        w_manual = min(740, max(640, rw))
        h_manual = min(860, max(600, rh))
        pos_x = max(0, rx + (rw - w_manual) // 2)
        pos_y = max(0, ry + (rh - h_manual) // 2)

        win = ctk.CTkToplevel(self.root)
        win.withdraw()
        self._manual_window = win
        win.title("MediaEngine - User Manual & Guide")
        win.geometry(f"{w_manual}x{h_manual}+{pos_x}+{pos_y}")
        win.minsize(640, 560)
        win.configure(fg_color=BG_MAIN)

        top_bar = ctk.CTkFrame(win, fg_color="transparent")
        top_bar.pack(fill="x", padx=16, pady=(12, 8))

        lbl_top = ctk.CTkLabel(
            top_bar, text="MediaEngine User Manual",
            font=ctk.CTkFont(family="SF Pro Display", size=17, weight="bold"),
            text_color=TEXT_PRIMARY
        )
        lbl_top.pack(side="left")

        btn_kofi = ctk.CTkButton(
            top_bar, text="☕ Support on Ko-fi", width=145, height=30, corner_radius=8,
            fg_color=NEUTRAL_BTN, hover_color=NEUTRAL_BTN_HOVER, text_color=TEXT_PRIMARY,
            font=ctk.CTkFont(family="SF Pro Text", size=12, weight="bold"),
            command=lambda: webbrowser.open("https://ko-fi.com/jondana")
        )
        btn_kofi.pack(side="right")

        manual_text = ctk.CTkTextbox(
            win,
            font=ctk.CTkFont(family="SF Pro Text", size=13),
            fg_color="#0e0e0e",
            text_color="#e0e0e0",
            corner_radius=8,
            border_width=1,
            border_color="#1e1e1e",
            wrap="word"
        )
        manual_text.pack(fill="both", expand=True, padx=16, pady=(0, 10))

        def get_manual_metrics():
            tb_inner = getattr(manual_text, "_textbox", None)
            if not tb_inner or not tb_inner.winfo_ismapped(): return None
            view_h = float(tb_inner.winfo_height())
            if view_h <= 0: return None
            top_frac, bot_frac = tb_inner.yview()
            vis_frac = max(0.0001, bot_frac - top_frac)
            return (view_h, view_h, 0.0) if vis_frac >= 0.9999 else (view_h, view_h / vis_frac, top_frac)

        manual_scroller = QuartzKineticScroller(
            get_view_metrics=get_manual_metrics,
            set_view_fraction=lambda f: getattr(manual_text, "_textbox").yview_moveto(f) if getattr(manual_text, "_textbox", None) else None,
            after_fn=manual_text.after,
            cancel_after_fn=manual_text.after_cancel
        )

        if hasattr(self, "scroll_handler"):
            self.scroll_handler.manual_scroller = manual_scroller
            self.scroll_handler.manual_view = manual_text

        def _cleanup_manual_scroll(event=None):
            if event is None or event.widget is win:
                if hasattr(self, "scroll_handler"):
                    self.scroll_handler.manual_scroller = None
                    self.scroll_handler.manual_view = None

        win.bind("<Destroy>", _cleanup_manual_scroll, add="+")

        tb = getattr(manual_text, "_textbox", manual_text)
        tb.configure(state="normal", padx=20, pady=16)
        tb.delete("1.0", "end")

        tb.tag_configure("sec_h", font=("SF Pro Display", 14, "bold"), foreground=ULTRA_TEXT, spacing1=22, spacing3=6)
        tb.tag_configure("sec_h_top", font=("SF Pro Display", 14, "bold"), foreground=ULTRA_TEXT, spacing1=2, spacing3=6)
        tb.tag_configure("intro", font=("SF Pro Text", 12), foreground="#9aa4a9", spacing1=2, spacing2=4, spacing3=10, lmargin1=4, lmargin2=4)
        tb.tag_configure("item", lmargin1=10, lmargin2=30, tabs=(30,), spacing1=3, spacing2=3, spacing3=5)
        tb.tag_configure("bullet", font=("SF Pro Text", 12, "bold"), foreground=ULTRA_TEXT)
        tb.tag_configure("val", font=("SF Pro Text", 12, "bold"), foreground=TEXT_PRIMARY)
        tb.tag_configure("body", font=("SF Pro Text", 12), foreground="#c4cbcf")

        sections = [
            ("1. OVERVIEW & ARCHITECTURE",
             "MediaEngine is engineered specifically for demanding production and cinema workflows (such as 8K ProRes & C-Log3), compressing massive takes down to 30–40 Mbps while preserving full 10-bit color accuracy and grading headroom.",
             [
                 ("Native Apple Silicon", "Optimized directly for macOS hardware media encode and decode engines."),
                 ("Zero Ingest Stalls", "Drag in hundreds of clips instantly without preliminary preview stalls or caching delays."),
                 ("Hardware Constant Quality", "Operates via VideoToolbox -q:v for visual fidelity without arbitrary bitrate limits."),
                 ("Edit-Ready Masters", "Produces compliant hvc1/avc1 bitstreams with instant playback in DaVinci Resolve and FCP."),
                 ("Color Science Integrity", "Strictly preserves NCLX color atoms, HDR mastering display (ST 2086), and light levels.")
             ]),

            ("2. SILICON HARDWARE TIERS & CONCURRENCY",
             "Encode streams are dynamically budgeted: 8K streams consume 4 resource units (strictly 1 per engine), 4K streams take 2 units, and HD/1440p take 1 unit to prevent GPU lock contention.",
             [
                 ("Base / Pro (M1–M4)", "1 Dedicated Hardware Video Encode Engine."),
                 ("Max Chips", "2 Dedicated Hardware Video Encode Engines."),
                 ("Ultra Chips", "4 Dedicated Hardware Video Encode Engines."),
                 ("Sequential Mode", "Strictly 1 job at a time. Ideal for massive 8K masters or heavy background multitasking."),
                 ("Balanced Mode", "Recommended daily driver. Saturates silicon (2 jobs per engine) via weighted budgeting."),
                 ("Turbo Mode", "Maximum throughput saturation protected by active RAM and memory pressure guardrails.")
             ]),

            ("3. RECOMMENDED PRESETS & BEST SETTINGS",
             "All Apple Silicon Macs (M1, M2, M3, M4+ across Base, Pro, Max, and Ultra) support hardware 10-Bit 4:2:2 HEVC encode & decode. On systems without hardware 4:2:2 support (such as older Intel Macs), MediaEngine safely falls back to 10-Bit 4:2:0.",
             [
                 ("Log Footage Preset", "HEVC • 10-Bit 4:2:2 • Quality: 69 (High)"),
                 ("Why Q69 for Log?", "Preserves shadow latitude, fine grain structure, and subtle gradations without banding."),
                 ("Non-Log Preset", "HEVC • 10-Bit 4:2:0 • Quality: 58 (Balanced)"),
                 ("Why Q58 for Rec.709?", "Optimal sweet spot for delivery, web, and archives with high compression and zero visible loss."),
                 ("Software (CPU) Mode", "Direct CRF slider with tuned psycho-visual RD, SAO disabled, and AQ mode 3 for deep control.")
             ]),

            ("4. MOTION-SAFE ADAPTIVE DENOISE",
             "Canon C-Log 2 / C-Log 3 footage contains CMOS shadow grain that wastes video bitrate if left untreated.",
             [
                 ("Hybrid Architecture", "Luminance-Gated Shadow Chroma Denoising + Temporal Luma Grain Stabilization."),
                 ("Zero Motion Color Smearing", "Because Chroma is filtered strictly intra-frame, fast hands can NEVER leave pink trails."),
                 ("100% Iris & Skin Protection", "Luma gating leaves midtones/highlights (>25 IRE) completely untouched for pristine eye color and skin vitality."),
                 ("Deep Shadow Noise Cleanup", "Multi-pass Gaussian chroma diffusion (planes 1 & 2) eliminates color blotches in dark areas.")
             ]),

            ("5. TRANSPARENCY & ALPHA PRESERVATION",
             "Hardware-accelerated ProRes 4444 and animation alpha channel transcoding with zero quality degradation.",
             [
                 ("Automatic Alpha Routing", "Detects ProRes 4444, Animation, and PNG sequences with embedded alpha channels."),
                 ("Hardware Alpha Pipeline", "Premultiplies alpha and routes through 32-bit BGRA VideoToolbox to generate .mov masters."),
                 ("Ultra-Compact Masters", "Generates transparent HEVC files up to 90% smaller than ProRes 4444.")
             ]),

            ("6. MEDIA INSPECTOR & SHORTCUTS",
             "Deep stream inspection, NCLX color atom verification, and production productivity shortcuts.",
             [
                 ("Deep Media Inspector", "Inspects video/audio streams, NCLX atoms, HDR side data, channel layouts, or raw JSON."),
                 ("Add to Queue", "One-click button in the Inspector to immediately queue an inspected video."),
                 ("Per-Item Settings", "Click any queued item to customize its preset, codec, or quality independently."),
                 ("Multi-Select", "Shift-click to select a range; Cmd-click to toggle multiple queued clips."),
                 ("Delete / Backspace", "Removes selected queued items from the batch list."),
                 ("Accent Color Dot", "Click the split-color dot in the header to change theme. Double-click or Option-click to reset.")
             ]),

            ("7. SUPPORT & CONTRIBUTIONS",
             "MediaEngine is free and open source under the GNU General Public License v3.0 (GPL-3.0).",
             [
                 ("Ko-fi Page", "https://ko-fi.com/jondana"),
                 ("Author", "Jon Dana (https://github.com/jondana/MediaEngine)"),
                 ("Contributions", "If this tool saves you time, cuts render hours, or frees up disk space, support on Ko-fi is warmly appreciated!")
             ])
        ]

        for sec_idx, (sec_title, intro, items) in enumerate(sections):
            h_tags = ("sec_h", "sec_h_top") if sec_idx == 0 else "sec_h"
            tb.insert("end", f"{sec_title}\n", h_tags)
            if intro:
                tb.insert("end", f"{intro}\n", "intro")
            for lbl, val in items:
                sep = "" if lbl.endswith("?") else ":"
                tb.insert("end", "•\t", ("bullet", "item"))
                tb.insert("end", f"{lbl}{sep} ", ("val", "item"))
                tb.insert("end", f"{val}\n", ("body", "item"))

        tb.configure(state="disabled")
        win.after(60, manual_scroller.sync_position)

        bottom_bar = ctk.CTkFrame(win, fg_color="transparent")
        bottom_bar.pack(fill="x", padx=16, pady=(6, 12))

        btn_close = ctk.CTkButton(
            bottom_bar, text="Close", width=90, height=32, corner_radius=8,
            fg_color=NEUTRAL_BTN, hover_color=NEUTRAL_BTN_HOVER, text_color=TEXT_PRIMARY,
            font=ctk.CTkFont(family="SF Pro Text", size=12, weight="bold"),
            command=win.destroy
        )
        btn_close.pack(side="right")

        win.deiconify()
        win.lift()
        win.focus_force()
    # ----------------------------------------------------
    # MEDIA INSPECTOR UI & PARSER
    # ----------------------------------------------------
    def setup_inspector_tab(self):
        self.inspector_top_bar = ctk.CTkFrame(self.tabview, fg_color="transparent")

        self.btn_inspect_to_queue = ctk.CTkButton(
            self.inspector_top_bar, text="➕ Add to Queue", width=110, height=26, corner_radius=6,
            fg_color=NEUTRAL_BTN, hover_color=NEUTRAL_BTN_HOVER,
            font=ctk.CTkFont(family="SF Pro Text", size=11, weight="bold"),
            command=self.send_inspected_to_queue,
            state="disabled"
        )
        self.btn_inspect_to_queue.pack(side="right")

        self.btn_inspect_browse = ctk.CTkButton(
            self.inspector_top_bar, text="Choose File...", width=96, height=26, corner_radius=6,
            fg_color=NEUTRAL_BTN, hover_color=NEUTRAL_BTN_HOVER,
            font=ctk.CTkFont(family="SF Pro Text", size=11, weight="bold"),
            command=self.browse_inspect_file
        )
        self.btn_inspect_browse.pack(side="right", padx=(0, 6))
        # Quick Specs Badges Bar
        self.badges_bar = ctk.CTkFrame(self.tab_inspector, fg_color="transparent")
        self.badges_bar.pack(fill="x", padx=6, pady=(4, 6))
        self.badges_bar.pack_propagate(False)
        self.badges_bar.bind("<Configure>", lambda e: self._reflow_badges())
        self._badge_widgets = []

        # Main Scrollable Display for Inspector with SF Mono typography
        self.inspector_text = ctk.CTkTextbox(
            self.tab_inspector,
            font=ctk.CTkFont(family="SF Pro Text", size=12),
            fg_color="#0e0e0e",
            text_color="#e0e0e0",
            corner_radius=8,
            border_width=1,
            border_color="#1e1e1e",
            wrap="none"
        )
        self.inspector_text.pack(fill="both", expand=True, padx=6, pady=(0, 6))

        # Kinetic scroller for inspector view
        def get_inspector_metrics():
            tb = getattr(self.inspector_text, "_textbox", None)
            if not tb or not tb.winfo_ismapped(): return None
            view_h = float(tb.winfo_height())
            if view_h <= 0: return None
            top_frac, bot_frac = tb.yview()
            vis_frac = max(0.0001, bot_frac - top_frac)
            return (view_h, view_h, 0.0) if vis_frac >= 0.9999 else (view_h, view_h / vis_frac, top_frac)

        self.inspector_scroller = QuartzKineticScroller(
            get_view_metrics=get_inspector_metrics,
            set_view_fraction=lambda f: getattr(self.inspector_text, "_textbox").yview_moveto(f) if getattr(self.inspector_text, "_textbox", None) else None,
            after_fn=self.inspector_text.after,
            cancel_after_fn=self.inspector_text.after_cancel
        )

        tb = getattr(self.inspector_text, "_textbox", self.inspector_text)
        tb.bind("<Configure>", lambda e: self._on_inspector_resize(e), add="+")
        self.show_inspector_placeholder()

    def clear_badges(self):
        if hasattr(self, "badges_bar"):
            for w in self.badges_bar.winfo_children():
                w.destroy()
            self._badge_widgets = []
            self._last_badges_w = None
            self.badges_bar.configure(height=0)

    def _reflow_badges(self, event=None, force=False):
        if not getattr(self, "_badge_widgets", None):
            return

        avail_w = 0
        if event and getattr(event, "width", 0) > 50:
            avail_w = event.width
        if avail_w <= 50 and hasattr(self, "badges_bar"):
            avail_w = self.badges_bar.winfo_width()
        if avail_w <= 50 and hasattr(self, "tab_inspector"):
            df_w = self.tab_inspector.winfo_width()
            if df_w > 50:
                avail_w = df_w - 24
        if avail_w <= 50:
            rw = self.root.winfo_width()
            avail_w = (rw - 50) if rw > 50 else 700

        if not force and getattr(self, "_last_badges_w", None) == avail_w:
            return
        self._last_badges_w = avail_w

        badges = self._badge_widgets
        n = len(badges)
        if n == 0:
            return

        gap_x = 6
        gap_y = 6
        row_h = 30

        def get_min_w(b):
            if hasattr(b, "_min_w"):
                return b._min_w
            txt = getattr(b, "_text", "")
            return max(85, len(str(txt)) * 8 + 20)

        min_w_map = {b: get_min_w(b) for b in badges}

        best_rows = None
        for r in range(1, n + 1):
            base_cnt = n // r
            rem = n % r
            cand_rows = []
            cur_idx = 0
            for i in range(r):
                c = base_cnt + (1 if i < rem else 0)
                cand_rows.append(badges[cur_idx:cur_idx + c])
                cur_idx += c

            fits = True
            for row in cand_rows:
                k = len(row)
                if k == 0:
                    continue
                row_min = sum(min_w_map[x] for x in row) + (k - 1) * gap_x
                if row_min > avail_w:
                    fits = False
                    break

            if fits:
                best_rows = cand_rows
                break

        if not best_rows:
            best_rows = []
            cur_row = []
            cur_row_w = 0
            for b in badges:
                bw = min_w_map[b]
                needed = bw if not cur_row else bw + gap_x
                if cur_row and (cur_row_w + needed > avail_w):
                    best_rows.append(cur_row)
                    cur_row = [b]
                    cur_row_w = bw
                else:
                    cur_row.append(b)
                    cur_row_w += needed
            if cur_row:
                best_rows.append(cur_row)

        cur_y = 0
        for row in best_rows:
            k = len(row)
            if k == 0:
                continue

            row_min_sum = sum(min_w_map[b] for b in row)
            total_gaps = (k - 1) * gap_x
            avail_cards_w = max(0, avail_w - total_gaps)
            extra_w = max(0, avail_cards_w - row_min_sum)

            cur_x = 0
            for j, b in enumerate(row):
                min_w = min_w_map[b]
                if k == 1:
                    w_px = min(max(min_w, 180), avail_w)
                else:
                    add_w = (extra_w * (min_w / row_min_sum)) if row_min_sum > 0 else (extra_w / k)
                    w_px = max(min_w, round(min_w + add_w))

                if j == k - 1 and k > 1 and extra_w > 0:
                    w_px = max(min_w, avail_w - cur_x)

                b.configure(width=int(w_px), height=int(row_h))
                b.place(x=int(cur_x), y=int(cur_y))
                cur_x += int(w_px) + gap_x

            cur_y += row_h + gap_y

        total_h = max(row_h, cur_y - gap_y)
        self.badges_bar.configure(height=total_h)

    def add_stat_card(self, title, value, bg_col, text_col, border_col="#242424", reflow=True):
        card = ctk.CTkFrame(
            self.badges_bar,
            fg_color=bg_col,
            corner_radius=7,
            border_width=1,
            border_color=border_col
        )
        card.pack_propagate(False)

        # Data value placed to the LEFT of the title word
        lbl_v = ctk.CTkLabel(
            card,
            text=str(value),
            font=ctk.CTkFont(family="SF Pro Text", size=12, weight="bold"),
            text_color="#f5f5f7",
            anchor="w"
        )
        lbl_v.pack(side="left", padx=(10, 6))

        lbl_t = ctk.CTkLabel(
            card,
            text=str(title).upper(),
            font=ctk.CTkFont(family="SF Pro Text", size=9, weight="bold"),
            text_color=text_col,
            anchor="w"
        )
        lbl_t.pack(side="left", padx=(0, 10))

        card._min_w = max(100, (len(str(value)) + len(str(title))) * 7 + 28)
        if not hasattr(self, "_badge_widgets"):
            self._badge_widgets = []
        self._badge_widgets.append(card)

        if reflow:
            self._reflow_badges(force=True)

    def add_badge(self, text, bg_col="#1e1e1e", text_col="#dedede", reflow=True):
        self.add_stat_card("INFO", text, bg_col, text_col, reflow=reflow)

    def _on_inspector_resize(self, event=None):
        if not getattr(self, "inspected_data", None):
            self.show_inspector_placeholder()
        else:
            tb = getattr(self.inspector_text, "_textbox", self.inspector_text)
            cur_w = tb.winfo_width()
            self._reflow_badges()
            self._update_inspector_tabs()
            want_two_col = (cur_w > 560)
            if getattr(self, "_inspector_two_col", None) != want_two_col:
                if getattr(self, "inspected_path", None):
                    self._render_inspection(self.inspected_data, self.inspected_path)

    def show_inspector_placeholder(self):
        self.clear_badges()
        tb = getattr(self.inspector_text, "_textbox", self.inspector_text)
        tb.configure(state="normal")
        tb.delete("1.0", "end")
        h = tb.winfo_height()
        top_pad = max(20, (h - 26) // 2) if h > 50 else 100
        tb.tag_configure("ph_text", font=("SF Pro Text", 12), foreground="#8e8e9a", justify="center", spacing1=top_pad)
        tb.insert("end", "Drop a file to inspect metadata\n\nor click 'Choose File...' above", "ph_text")
        tb.configure(state="disabled")

    def inspect_file(self, filepath):
        filepath = clean_file_path(filepath)
        if not os.path.exists(filepath): return
        self.inspected_path = filepath
        self.tabview.set("Media Inspector")

        self._inspect_id = getattr(self, "_inspect_id", 0) + 1
        current_id = self._inspect_id

        if hasattr(self, "_inspect_load_job") and self._inspect_load_job:
            try: self.root.after_cancel(self._inspect_load_job)
            except Exception: pass
            self._inspect_load_job = None

        def show_loading():
            if getattr(self, "_inspect_id", 0) == current_id:
                self.clear_badges()
                self.inspector_text.configure(state="normal")
                self.inspector_text.delete("1.0", "end")
                self.inspector_text.insert("1.0", f"\n  Analyzing media structure for: {os.path.basename(filepath)}...\n")
                self.inspector_text.configure(state="disabled")

        self._inspect_load_job = self.root.after(500, show_loading)

        def worker():
            cmd = [
                FFPROBE_BIN, "-v", "error",
                "-show_format", "-show_streams", "-show_chapters",
                "-of", "json",
                filepath
            ]
            try:
                res = subprocess.run(cmd, capture_output=True, text=True, errors="replace", timeout=12)
                if res.returncode == 0 and res.stdout.strip():
                    data = json.loads(res.stdout)
                    def on_done():
                        if getattr(self, "_inspect_id", 0) == current_id:
                            if hasattr(self, "_inspect_load_job") and self._inspect_load_job:
                                try: self.root.after_cancel(self._inspect_load_job)
                                except Exception: pass
                                self._inspect_load_job = None
                            self._render_inspection(data, filepath)
                    self.root.after(0, on_done)
                else:
                    err = res.stderr.strip() or "Unknown ffprobe analysis error"
                    def on_fail():
                        if getattr(self, "_inspect_id", 0) == current_id:
                            if hasattr(self, "_inspect_load_job") and self._inspect_load_job:
                                try: self.root.after_cancel(self._inspect_load_job)
                                except Exception: pass
                                self._inspect_load_job = None
                            self._render_inspection_error(err)
                    self.root.after(0, on_fail)
            except Exception as e:
                def on_err():
                    if getattr(self, "_inspect_id", 0) == current_id:
                        if hasattr(self, "_inspect_load_job") and self._inspect_load_job:
                            try: self.root.after_cancel(self._inspect_load_job)
                            except Exception: pass
                            self._inspect_load_job = None
                        self._render_inspection_error(str(e))
                self.root.after(0, on_err)

        threading.Thread(target=worker, daemon=True).start()

    def _update_inspector_tabs(self, event=None):
        try:
            tb = getattr(self.inspector_text, "_textbox", self.inspector_text)
            w = tb.winfo_width()
            col_gap = 100
            c1_val = 145
            if w > 560:
                half = max(c1_val + 175, w // 2)
                c2_lbl = half - 15
                c2_val = c2_lbl + col_gap
                tb.configure(tabs=(c1_val, c2_lbl, c2_val))
                return (c1_val, c2_lbl, c2_val)
            else:
                tb.configure(tabs=(c1_val,))
                return (c1_val,)
        except Exception:
            return (145, 345, 445)

    def _render_inspection(self, data, filepath):
        self.inspected_data = data

        def _to_num(val, default=0):
            try: return float(val) if (val and str(val).strip() != "N/A") else default
            except (ValueError, TypeError): return default

        fmt = data.get("format", {})
        streams = data.get("streams", [])
        raw_dur = _to_num(fmt.get("duration", 0))

        v_streams, img_streams = [], []
        for s in streams:
            if s.get("codec_type") == "video":
                disp = s.get("disposition", {}) or {}
                is_pic = disp.get("attached_pic") == 1
                if is_pic or (s.get("codec_name") in ("mjpeg", "png", "jpeg") and raw_dur <= 0.05):
                    img_streams.append(s)
                else:
                    v_streams.append(s)
            elif s.get("codec_type") == "attachment":
                img_streams.append(s)

        a_streams = [s for s in streams if s.get("codec_type") == "audio"]
        s_streams = [s for s in streams if s.get("codec_type") == "subtitle"]

        if raw_dur <= 0 and v_streams:
            raw_dur = _to_num(v_streams[0].get("duration", 0))

        duration = raw_dur
        dur_str = format_time_duration(duration, force_hours=(duration >= 3600))
        size_bytes = int(_to_num(fmt.get("size", 0)) or (os.path.getsize(filepath) if os.path.exists(filepath) else 0))
        bitrate_overall = int(_to_num(fmt.get("bit_rate", 0)))

        _, ext = os.path.splitext(filepath.lower())
        is_image = (
            ext in (".jpg", ".jpeg", ".png", ".tiff", ".tif", ".webp", ".heic", ".bmp", ".gif", ".dng", ".cr2", ".nef", ".arw")
            or "image2" in fmt.get("format_name", "")
            or (len(v_streams) == 0 and len(img_streams) > 0 and len(a_streams) == 0)
        )
        is_audio = (
            ext in (".mp3", ".wav", ".aac", ".m4a", ".flac", ".aiff", ".aif", ".ogg", ".wma", ".opus", ".m4r")
            or (len(v_streams) == 0 and len(a_streams) > 0)
        )
        can_queue = (ext in SUPPORTED_EXTENSIONS) and (len(v_streams) > 0) and not is_image and not is_audio
        self.btn_inspect_to_queue.configure(state="normal" if can_queue else "disabled")

        # Generate Punchy HUD Quick Stat Cards (Data on the Left of Title)
        self.clear_badges()
        cards = []

        if v_streams:
            v0 = v_streams[0]
            # 1. Resolution - Accent Highlight
            w0 = v0.get("width", 0)
            h0 = v0.get("height", 0)
            lbl0 = get_common_resolution_label(w0, h0).strip(" ()")
            res_val = f"{lbl0} ({w0}x{h0})" if (lbl0 and w0 and h0) else (f"{w0}x{h0}" if (w0 and h0) else "N/A")
            cards.append(("Resolution", res_val, ULTRA_BG, ULTRA_TEXT, ULTRA_BORDER))

            # 2. Bitrate - Sky Blue
            v_br = fmt.get("bit_rate") or v0.get("bit_rate") or v0.get("tags", {}).get("bps") or v0.get("tags", {}).get("BPS")
            br_val = format_bitrate_str(v_br) if v_br else "N/A"
            cards.append(("Bitrate", br_val, "#0c2229", "#38bdf8", "#154352"))

            # 3. Frame Rate - Emerald Green
            fps0 = parse_stream_fps_val(v0)
            fr_mode = get_frame_rate_mode(v0)
            mode_short = "CFR" if "CFR" in fr_mode else ("VFR" if "VFR" in fr_mode else "")
            fps_val = (f"{fps0:.2f} FPS" + (f" ({mode_short})" if mode_short else "")) if fps0 else "N/A"
            cards.append(("Frame Rate", fps_val, "#0b2418", "#34d399", "#144d32"))

            # 4. Color & Depth - Gold for HDR, Purple for SDR
            pix_fmt = v0.get("pix_fmt", "")
            chroma0, bit_depth0 = analyze_pix_fmt(pix_fmt, v0.get("bits_per_raw_sample"))
            cprim = v0.get("color_primaries")
            cp_disp = "BT.709" if (cprim and "709" in cprim) else ("BT.2020" if (cprim and "2020" in cprim) else (cprim.upper() if cprim and cprim not in ("N/A", "unknown") else "SDR"))
            c_trc = str(v0.get("color_transfer", "")).lower()
            is_hdr = any(k in c_trc for k in ("smpte2084", "pq", "arib-std-b67", "hlg"))
            if is_hdr:
                color_val = f"{cp_disp} HDR • {bit_depth0}"
                cards.append(("Color / HDR", color_val, "#291a07", "#fbbf24", "#57380f"))
            else:
                cd_parts = [cp_disp]
                if bit_depth0 and bit_depth0 != "N/A": cd_parts.append(bit_depth0)
                if chroma0 and chroma0 != "N/A": cd_parts.append(chroma0)
                color_val = " • ".join(cd_parts)
                cards.append(("Color Space", color_val, "#1c162b", "#c084fc", "#3b2b5c"))

            # 5. Audio - Indigo
            if a_streams:
                a0 = a_streams[0]
                ac0 = a0.get("codec_name", "").upper()
                sr0 = a0.get("sample_rate")
                sr_k = f"{float(sr0)/1000.0:.0f}k" if sr0 else ""
                try: ch0 = int(a0.get("channels", 2) or 2)
                except Exception: ch0 = 2
                ch_str = "Mono" if ch0 == 1 else ("Stereo" if ch0 == 2 else f"{ch0}Ch")
                a_parts = [ac0] if ac0 else []
                if ch_str: a_parts.append(ch_str)
                if sr_k: a_parts.append(sr_k)
                audio_val = " • ".join(a_parts) or "Audio Stream"
                cards.append(("Audio", audio_val, "#141a29", "#818cf8", "#233252"))
            else:
                cards.append(("Audio", "No Audio Track", "#18191c", "#9ca3af", "#2e3036"))

            # 6. File Size - Neutral Graphite
            dur_short = format_time_duration(duration) if duration > 0 else ""
            sz_str = format_bytes_size_str(size_bytes).split(" (")[0] if size_bytes else "N/A"
            size_val = f"{sz_str} ({dur_short})" if dur_short else sz_str
            cards.append(("File Size", size_val, "#18191c", "#e2e8f0", "#2e3036"))

        elif is_image and (img_streams or v_streams):
            im0 = (img_streams or v_streams)[0]
            w0 = im0.get("width", 0)
            h0 = im0.get("height", 0)
            mp = round((w0 * h0) / 1_000_000.0, 1) if (w0 and h0) else 0
            c_name = im0.get("codec_name", "IMAGE").upper()
            pix_fmt = im0.get("pix_fmt", "")
            chroma0, bit_depth0 = analyze_pix_fmt(pix_fmt, im0.get("bits_per_raw_sample"))
            dar = im0.get("display_aspect_ratio") or (f"{round(w0/h0, 2)}:1" if (w0 and h0) else "")
            sz_str = format_bytes_size_str(size_bytes).split(" (")[0] if size_bytes else "N/A"

            cards.append(("Resolution", f"{mp} MP ({w0}x{h0})" if mp > 0 else (f"{w0}x{h0}" if (w0 and h0) else "N/A"), ULTRA_BG, ULTRA_TEXT, ULTRA_BORDER))
            cards.append(("Format", c_name, "#0c2229", "#38bdf8", "#154352"))
            cards.append(("Color Depth", f"{bit_depth0} ({pix_fmt})" if bit_depth0 != "N/A" else pix_fmt, "#1c162b", "#c084fc", "#3b2b5c"))
            cards.append(("Chroma", chroma0 if chroma0 != "N/A" else "Standard", "#0b2418", "#34d399", "#144d32"))
            cards.append(("Aspect Ratio", dar or "N/A", "#141a29", "#818cf8", "#233252"))
            cards.append(("File Size", sz_str, "#18191c", "#e2e8f0", "#2e3036"))

        elif a_streams:
            a0 = a_streams[0]
            ac0 = a0.get("codec_name", "").upper()
            lossless = any(c in ac0.lower() for c in ("pcm", "flac", "alac", "truehd", "wavpack", "ape"))
            a_br = a0.get("bit_rate") or a0.get("tags", {}).get("bps") or fmt.get("bit_rate")
            sr0 = a0.get("sample_rate")
            sr_k = f"{float(sr0)/1000.0:.1f} kHz" if sr0 else ""
            try: ch0 = int(a0.get("channels", 2) or 2)
            except Exception: ch0 = 2
            layout = a0.get("channel_layout") or ("Mono" if ch0 == 1 else ("Stereo" if ch0 == 2 else f"{ch0} Ch"))
            dur_short = format_time_duration(duration) if duration > 0 else ""
            sz_str = format_bytes_size_str(size_bytes).split(" (")[0] if size_bytes else "N/A"

            cards.append(("Audio Format", f"{ac0} {'(Lossless)' if lossless else ''}".strip(), ULTRA_BG, ULTRA_TEXT, ULTRA_BORDER))
            cards.append(("Bitrate", "Lossless" if lossless else (format_bitrate_str(a_br) if a_br else "N/A"), "#0c2229", "#38bdf8", "#154352"))
            cards.append(("Sample Rate", sr_k or "N/A", "#0b2418", "#34d399", "#144d32"))
            cards.append(("Channels", str(layout), "#1c162b", "#c084fc", "#3b2b5c"))
            cards.append(("Duration", dur_short or "N/A", "#141a29", "#818cf8", "#233252"))
            cards.append(("File Size", sz_str, "#18191c", "#e2e8f0", "#2e3036"))

        tags = {str(k).lower(): v for k, v in fmt.get("tags", {}).items()}
        cam_meta = _extract_camera_and_extra_meta(filepath, fmt, tags, streams)
        if cam_meta.get("badge_name"):
            cards.append(("Camera", cam_meta["badge_name"], "#0f2027", "#22d3ee", "#164e63"))

        for c_title, c_val, c_bg, c_fg, c_border in cards:
            self.add_stat_card(c_title, c_val, c_bg, c_fg, c_border, reflow=False)
        self._reflow_badges(force=True)

        if hasattr(self, "_reflow_job") and self._reflow_job:
            try:
                self.root.after_cancel(self._reflow_job)
            except Exception:
                pass
        self._reflow_job = self.root.after(50, lambda: self._reflow_badges(force=True))

        sections = []

        # 1. GENERAL
        tags = {str(k).lower(): v for k, v in fmt.get("tags", {}).items()}
        c_date = format_date_str(tags.get("creation_time") or tags.get("encoded_date") or tags.get("date"))
        w_app = tags.get("encoder") or tags.get("writing_application")
        gen_items = []
        if bitrate_overall > 0:
            gen_items.append(("Bitrate", format_bitrate(bitrate_overall)))
        if size_bytes > 0:
            gen_items.append(("File Size", f"{format_bytes(size_bytes)} ({size_bytes:,} bytes)"))
        if duration > 0:
            gen_items.append(("Duration", f"{dur_str} ({duration:.2f} s)"))
        c_name = fmt.get('format_long_name', fmt.get('format_name', 'Unknown'))
        if 'QuickTime' in c_name or 'mov' in str(fmt.get('format_name', '')).lower():
            _, f_ext = os.path.splitext(filepath.lower())
            m_brand = str(tags.get('major_brand', '')).strip().lower()
            c_brands = str(tags.get('compatible_brands', '')).strip().lower()
            if f_ext == '.mp4' or any(b in m_brand or b in c_brands for b in ('isom', 'mp4', 'iso2', 'avc1')):
                c_name = 'MPEG-4 / MP4'
            elif f_ext == '.m4v' or 'm4v' in m_brand:
                c_name = 'Apple M4V'
            elif f_ext == '.mov' or m_brand == 'qt  ':
                c_name = 'QuickTime / MOV'
        gen_items.append(("Container", c_name))
        if c_date:
            gen_items.append(("Creation Date", str(c_date)))
        if w_app:
            gen_items.append(("Writing App", str(w_app)))
        sections.append(("GENERAL", [x for x in gen_items if x[1]]))

        if cam_meta.get("has_details"):
            cam_items = [
                ("Camera Make", cam_meta.get("make")),
                ("Camera Model", cam_meta.get("model")),
                ("Firmware / OS", cam_meta.get("firmware")),
                ("Serial Number", cam_meta.get("serial")),
                ("Lens / FOV", cam_meta.get("lens")),
                ("Focal Length", cam_meta.get("focal_length")),
                ("Aperture", cam_meta.get("aperture")),
                ("Shutter Speed", cam_meta.get("shutter")),
                ("ISO", cam_meta.get("iso_range")),
                ("Stabilization", cam_meta.get("stab")),
                ("Color Profile", cam_meta.get("color_prof")),
                ("Protune", cam_meta.get("protune")),
                ("White Balance", cam_meta.get("wb")),
                ("Sharpness", cam_meta.get("sharp")),
                ("EV Comp", cam_meta.get("ev_comp")),
                ("Digital Zoom", cam_meta.get("zoom")),
                ("Orientation", cam_meta.get("orient")),
                ("GPS Location", cam_meta.get("gps")),
                ("Writing App", cam_meta.get("software")),
                ("Title", cam_meta.get("title")),
                ("Artist", cam_meta.get("artist")),
            ]
            cam_items = [x for x in cam_items if x[1]]
            if cam_items:
                sections.append(("CAMERA & CAPTURE", cam_items))

        # 2. IMAGE OR VIDEO
        if is_image:
            all_img = img_streams if img_streams else v_streams
            if all_img:
                s0 = all_img[0]
                c_name = s0.get("codec_name", "IMAGE").upper()
                w, h = s0.get("width", 0), s0.get("height", 0)
                dar = s0.get("display_aspect_ratio") or (f"{round(w/h, 3)}:1" if h > 0 else "")
                pix_fmt = s0.get("pix_fmt", "unknown")
                chroma, bit_depth = analyze_pix_fmt(pix_fmt, s0.get("bits_per_raw_sample"))
                img_items = [
                    ("Dimensions", f"{w} x {h}"),
                    ("Format", c_name),
                    ("Bit Depth", f"{bit_depth} ({pix_fmt})"),
                    ("Color Space", s0.get("color_space")),
                    ("Aspect Ratio", dar if dar else None),
                    ("Chroma Sampling", chroma),
                ]
                sections.append(("IMAGE PROPERTIES", [x for x in img_items if x[1]]))
        else:
            for idx, s in enumerate(v_streams):
                codec = s.get("codec_name", "unknown").upper()
                profile = s.get("profile", "")
                level = s.get("level", "")
                full_codec = f"{codec} ({profile}{f'@L{level}' if level and level != -99 else ''})" if profile else codec

                w, h = s.get("width", 0), s.get("height", 0)
                dar = s.get("display_aspect_ratio", "")
                if not dar and w > 0 and h > 0:
                    dar = f"{round(w / h, 2)}:1"
                res_label = get_common_resolution_label(w, h)

                fps_str = s.get("r_frame_rate", "0/0")
                if "/" in fps_str:
                    n, d = fps_str.split("/", 1)
                    try: fps_val = float(n) / float(d) if float(d) > 0 else 0
                    except: fps_val = 0
                else: fps_val = float(fps_str or 0)
                fr_mode = get_frame_rate_mode(s)

                pix_fmt = s.get("pix_fmt", "unknown")
                chroma, bit_depth = analyze_pix_fmt(pix_fmt, s.get("bits_per_raw_sample"))
                v_tags = {str(k).lower(): v for k, v in s.get("tags", {}).items()}
                v_bitrate = int(_to_num(s.get("bit_rate") or v_tags.get("bps") or v_tags.get("bps-eng", 0)))

                c_range = s.get("color_range", "unspecified")
                c_prim = s.get("color_primaries", "unspecified")
                c_trc = s.get("color_transfer", "unspecified")
                c_space = s.get("color_space", "unspecified")

                v_items = [
                    ("Codec / Profile", full_codec),
                    ("Resolution", f"{w} x {h}{res_label}"),
                    ("Bitrate", format_bitrate(v_bitrate) if v_bitrate > 0 else None),
                    ("Frame Rate", f"{fps_val:.3f} fps ({fr_mode})"),
                    ("Aspect Ratio", dar if dar else None),
                    ("Bit Depth", f"{bit_depth} ({pix_fmt})"),
                    ("Chroma Sampling", chroma),
                    ("Color Range", "Full (PC)" if c_range in ("pc", "full", "jpeg") else ("Limited (TV)" if c_range in ("tv", "limited") else None)),
                    ("Color Primaries", c_prim if c_prim != "unspecified" else None),
                    ("Color Transfer", c_trc if c_trc != "unspecified" else None),
                    ("Matrix / Space", c_space if c_space != "unspecified" else None),
                ]
                eff_v_br = v_bitrate if v_bitrate > 0 else (bitrate_overall if len(v_streams) == 1 and not a_streams else 0)
                bpp_val = calculate_bpp(eff_v_br, w, h, fps_val)
                if bpp_val:
                    v_items.append(("Pixel Efficiency", f"{bpp_val} bpp"))
                tc_val = v_tags.get("timecode") or tags.get("timecode")
                if tc_val:
                    v_items.append(("Timecode", str(tc_val)))
                rot_val = v_tags.get("rotate")
                if not rot_val:
                    for sd in s.get("side_data_list", []):
                        if "rotation" in sd:
                            rot_val = f"{sd['rotation']}°"
                            break
                elif str(rot_val).lstrip("-").isdigit():
                    rot_val = f"{rot_val}°"
                if rot_val:
                    v_items.append(("Rotation", str(rot_val)))

                for sd in s.get("side_data_list", []):
                    sd_type = sd.get("side_data_type", "")
                    if "Mastering display" in sd_type:
                        v_items.append(("HDR Mastering", f"SMPTE 2086 (L:{sd.get('min_luminance')}-{sd.get('max_luminance')})"))
                    elif "Content light level" in sd_type:
                        v_items.append(("HDR Light Level", f"MaxCLL={sd.get('max_content', 0)} cd/m², MaxFALL={sd.get('max_average', 0)} cd/m²"))

                sections.append((f"VIDEO STREAM #{idx + 1}", [x for x in v_items if x[1]]))

            for idx, s in enumerate(a_streams):
                acodec = s.get("codec_name", "unknown").upper()
                profile = s.get("profile", "")
                try: ch = int(s.get("channels", 2) or 2)
                except (ValueError, TypeError): ch = 2
                raw_layout = s.get("channel_layout")
                if not raw_layout or str(raw_layout).strip().lower() in ("unknown", "unspecified"):
                    l_map = {1: "mono", 2: "stereo", 3: "2.1", 4: "4.0", 5: "5.0", 6: "5.1", 8: "7.1"}
                    layout = l_map.get(ch, f"{ch} ch")
                else:
                    layout = raw_layout
                sr = s.get("sample_rate", "48000")
                stags = {str(k).lower(): v for k, v in s.get("tags", {}).items()}
                a_br = int(_to_num(s.get("bit_rate") or stags.get("bps") or stags.get("bps-eng", 0)))

                ch_str = f"1 Channel ({layout})" if ch == 1 else f"{ch} Channels ({layout})"
                a_items = [
                    ("Codec", f"{acodec} ({profile})" if profile else acodec),
                    ("Bitrate", format_bitrate(a_br) if a_br > 0 else None),
                    ("Channels", ch_str),
                    ("Sample Rate", f"{float(sr)/1000.0:.1f} kHz"),
                    ("Language", stags.get("language")),
                    ("Title", stags.get("title")),
                ]
                sections.append((f"AUDIO STREAM #{idx + 1}", [x for x in a_items if x[1]]))

            if s_streams:
                sub_items = []
                for idx, s in enumerate(s_streams):
                    stags = {str(k).lower(): v for k, v in s.get("tags", {}).items()}
                    lang = stags.get("language", "und")
                    title = stags.get("title", s.get("codec_name", "text"))
                    sub_items.append((f"Stream #{idx + 1}", f"{title} ({lang}) [{s.get('codec_name', '').upper()}]"))
                sections.append(("SUBTITLES", sub_items))

            if img_streams:
                att_items = []
                for idx, s in enumerate(img_streams):
                    att_items.append((f"Item #{idx + 1}", f"{s.get('codec_name', 'image').upper()} ({s.get('width', 0)}x{s.get('height', 0)})"))
                sections.append(("ATTACHMENTS / EMBEDDED COVERS", att_items))

        tb = getattr(self.inspector_text, "_textbox", self.inspector_text)
        tb.configure(state="normal")
        tb.delete("1.0", "end")

        self._update_inspector_tabs()
        self._inspector_two_col = (tb.winfo_width() > 560)

        tb.tag_configure("sec_h", font=("SF Pro Display", 12, "bold"), foreground=TEXT_PRIMARY, spacing1=8, spacing3=2)
        tb.tag_configure("lbl", font=("SF Pro Text", 11), foreground=TEXT_MUTED, spacing1=2, spacing3=2)
        tb.tag_configure("val", font=("SF Pro Text", 11, "bold"), foreground=TEXT_PRIMARY, spacing1=2, spacing3=2)

        for sec_idx, (sec_title, items) in enumerate(sections):
            if not items:
                continue
            if sec_idx > 0:
                tb.insert("end", "\n")
            tb.insert("end", f"  {sec_title}\n", "sec_h")

            i = 0
            while i < len(items):
                lbl1, val1 = items[i]
                is_wide1 = len(str(val1)) > 30 or len(str(lbl1)) > 17
                if is_wide1 or i + 1 >= len(items):
                    tb.insert("end", f"  {lbl1}\t", "lbl")
                    tb.insert("end", f"{val1}\n", "val")
                    i += 1
                else:
                    lbl2, val2 = items[i + 1]
                    is_wide2 = len(str(val2)) > 30 or len(str(lbl2)) > 17
                    if is_wide2:
                        tb.insert("end", f"  {lbl1}\t", "lbl")
                        tb.insert("end", f"{val1}\n", "val")
                        i += 1
                    else:
                        tb.insert("end", f"  {lbl1}\t", "lbl")
                        tb.insert("end", f"{val1}\t", "val")
                        tb.insert("end", f"{lbl2}\t", "lbl")
                        tb.insert("end", f"{val2}\n", "val")
                        i += 2

        tb.configure(state="disabled")
        self.inspector_scroller.sync_position()

    def _render_inspection_error(self, err):
        self.clear_badges()
        self.inspector_text.configure(state="normal")
        self.inspector_text.delete("1.0", "end")
        self.inspector_text.insert("1.0", f"\n❌ Failed to inspect file metadata:\n\n{err}\n")
        self.inspector_text.configure(state="disabled")

    def browse_inspect_file(self):
        f = filedialog.askopenfilename(
            title="Select File to Inspect",
            filetypes=[("All Media Files", " ".join(f"*{x}" for x in INSPECTOR_EXTENSIONS)), ("All Files", "*.*")]
        )
        if f: self.inspect_file(f)

    def send_inspected_to_queue(self):
        if self.inspected_path and os.path.exists(self.inspected_path):
            _, ext = os.path.splitext(self.inspected_path.lower())
            if ext not in SUPPORTED_EXTENSIONS:
                messagebox.showinfo("Unsupported Format", "Only supported video files can be added to the queue.")
                return
            self.handle_incoming_files([self.inspected_path])
            self.tabview.set("Batch Queue")

    def reveal_completed_item(self, item_id):
        with self.queue_lock:
            item = self.items_by_id.get(item_id)
            out_path = item.get("output_path") if item else None
        if out_path and os.path.exists(out_path):
            try:
                subprocess.Popen(["open", "-R", out_path])
            except Exception as e:
                self.append_log(f"[ERROR] Could not reveal file in Finder: {e}\n")

    def inspect_queued_item(self, item_id):
        with self.queue_lock:
            item = self.items_by_id.get(item_id)
            if item and os.path.exists(item["path"]):
                self.inspect_file(item["path"])

    def _on_active_scrollbar_drag(self, *args):
        self.active_jobs_canvas.yview(*args)
        self.active_jobs_canvas.scroller.sync_position()

    def _on_active_jobs_scroll_update(self, first, last):
        self.active_jobs_scrollbar.set(first, last)

    def _on_queue_scrollbar_drag(self, *args):
        self.canvas_queue.yview(*args)
        self.canvas_queue.scroller.sync_position()

    def _on_tab_changed(self, *args):
        try:
            if hasattr(self, "queue_top_bar"):
                if self.tabview.get() == "Batch Queue":
                    self.queue_top_bar.place(relx=1.0, x=-6, y=4, anchor="ne")
                    self.queue_top_bar.lift()
                else:
                    self.queue_top_bar.place_forget()
            if hasattr(self, "inspector_top_bar"):
                if self.tabview.get() == "Media Inspector":
                    self.inspector_top_bar.place(relx=1.0, x=-6, y=4, anchor="ne")
                    self.inspector_top_bar.lift()
                else:
                    self.inspector_top_bar.place_forget()
            if hasattr(self, "logs_top_bar"):
                if self.tabview.get() == "Live Console":
                    self.logs_top_bar.place(relx=1.0, x=-6, y=4, anchor="ne")
                    self.logs_top_bar.lift()
                else:
                    self.logs_top_bar.place_forget()
            if self.tabview.get() == "Live Console":
                self.log_text.see("end")
            elif self.tabview.get() == "Media Inspector":
                if hasattr(self, "_reflow_badges"):
                    self._reflow_badges(force=True)
                if hasattr(self, "inspector_scroller"):
                    self.inspector_scroller.sync_position()
        except Exception: pass

    def open_output_folder(self):
        out_dir = os.path.expanduser(self.dest_var.get().strip() or "~/Desktop")
        if os.path.isdir(out_dir):
            try:
                subprocess.Popen(["open", out_dir])
            except Exception as e:
                self.append_log(f"[ERROR] Could not open output folder: {e}\n")
        else:
            messagebox.showinfo("Output Folder", f"Folder does not exist yet:\n{out_dir}")

    def open_log_file(self):
        if os.path.exists(LOG_FILE):
            try:
                subprocess.Popen(["open", LOG_FILE])
            except Exception as e:
                self.append_log(f"[ERROR] Could not open log file: {e}\n")
        else:
            messagebox.showinfo("Log File", "No log file has been created yet.")

    def mark_custom_settings(self):
        if not self._preset_loading and not getattr(self, "_loading_selection_settings", False) and not getattr(self, "_updating_settings", False):
            self._updating_settings = True
            try:
                self.preset_var.set("Custom")
                if getattr(self, "selected_queue_ids", None):
                    self.update_settings_summary()
                    self.apply_settings_to_selected()
                    return
                self.save_last_preset_choice("Custom")
                try:
                    settings = self.get_current_settings()
                    self.presets["Custom"] = {
                        "codec": settings.get("codec", "HEVC (H.265)"),
                        "encoder": settings["encoder"],
                        "chroma": settings["chroma"],
                        "resolution": settings.get("resolution", "Original"),
                        "framerate": settings.get("framerate", "Original"),
                        "container": settings.get("container", "Auto"),
                        "quality": str(int(round(float(settings["quality"])))),
                        "quality_encoder": settings.get("quality_encoder", settings["encoder"]),
                        "audio": settings.get("audio", "Auto"),
                        "denoise": settings.get("denoise", False)
                    }
                    self.save_presets_to_disk()
                except Exception:
                    pass
                self.update_settings_summary()
                self.apply_settings_to_selected()
            finally:
                self._updating_settings = False

    def refresh_preset_dropdown(self, select_preset=None):
        keys = list(self.presets.keys())
        self.preset_cb.configure(values=keys)
        if select_preset and select_preset in keys: self.preset_var.set(select_preset)
        elif self.preset_var.get() not in keys: self.preset_var.set("Custom")

    def save_current_as_preset(self):
        dialog = ctk.CTkInputDialog(text="Enter preset name:", title="Save Preset")
        def _trigger_ok(event=None):
            try: dialog._ok_event()
            except Exception: pass
            return "break"
        for key_seq in ("<Return>", "<KP_Enter>"):
            dialog.bind(key_seq, _trigger_ok)
            if hasattr(dialog, "_entry"): dialog._entry.bind(key_seq, _trigger_ok)
        preset_name = dialog.get_input()
        if not preset_name or not preset_name.strip(): return
        preset_name = preset_name.strip()
        if preset_name in DEFAULT_PRESETS and preset_name != "Custom":
            messagebox.showerror("Error", f"'{preset_name}' is a built-in default preset.")
            return

        settings = self.get_current_settings()
        self.presets[preset_name] = {
            "codec": settings.get("codec", "HEVC (H.265)"),
            "encoder": settings["encoder"],
            "chroma": settings["chroma"],
            "resolution": settings.get("resolution", "Original"),
            "framerate": settings.get("framerate", "Original"),
            "container": settings.get("container", "Auto"),
            "quality": str(int(round(float(settings["quality"])))),
            "quality_encoder": settings.get("quality_encoder", settings["encoder"]),
            "audio": settings.get("audio", "Auto"),
            "denoise": settings.get("denoise", False)
        }
        self.save_presets_to_disk()
        self.save_last_preset_choice(preset_name)
        self.refresh_preset_dropdown(select_preset=preset_name)

    def delete_selected_preset(self):
        name = self.preset_var.get()
        if name in DEFAULT_PRESETS:
            messagebox.showinfo("Protected", "Cannot delete built-in presets.")
            return
        if messagebox.askyesno("Delete Preset", f"Delete preset '{name}'?"):
            if name in self.presets:
                del self.presets[name]
                self.save_presets_to_disk()
                self.refresh_preset_dropdown(select_preset="Log Footage")
                self.on_preset_change("Log Footage")

    def update_active_jobs_layout(self):
        count = self.active_jobs_canvas.job_count()
        target_height = getattr(self, "active_jobs_height", int(3.5 * QuartzActiveJobsCanvas.ROW_STEP) + 4)
        if not self.active_jobs_wrap.winfo_ismapped():
            self.active_jobs_wrap.pack(fill="x", padx=10, pady=(0, 10))
        if self.active_jobs_scrollbar.winfo_ismapped():
            self.active_jobs_scrollbar.pack_forget()
        self.active_jobs_canvas.configure(height=target_height)
        self.active_jobs_canvas.redraw_all()

    def _process_ui_queue(self):
        try:
            logs_buffer = []
            progress_updates = {}
            jobs_to_start = []
            jobs_to_end = {}
            latest_state = None
            refresh_stats = False

            for _ in range(400):
                if self.ui_queue.empty(): break
                event_type, payload = self.ui_queue.get_nowait()
                if event_type == "log": logs_buffer.append(payload)
                elif event_type == "job_start": jobs_to_start.append(payload)
                elif event_type == "job_end":
                    if isinstance(payload, (list, tuple)):
                        jobs_to_end[payload[0]] = payload[1]
                    else:
                        jobs_to_end[payload] = False
                elif event_type == "progress":
                    item_id, pdata = payload
                    progress_updates[item_id] = pdata
                elif event_type == "app_state": latest_state = payload
                elif event_type == "item_status":
                    item_id = payload[0]
                    status = payload[1]
                    ptext = payload[2] if len(payload) > 2 else None
                    rstats = payload[3] if len(payload) > 3 else False
                    dstats = payload[4] if len(payload) > 4 else None
                    sel_changed = False
                    with self.queue_lock:
                        item = self.items_by_id.get(item_id)
                        if item:
                            item["status"] = status
                            item["progress_text"] = ptext
                            if dstats is not None:
                                item["done_stats"] = dstats
                        if status != "queued" and item_id in self.selected_queue_ids:
                            self.selected_queue_ids.discard(item_id)
                            if getattr(self, "_selection_pivot_id", None) == item_id:
                                self._selection_pivot_id = next(iter(self.selected_queue_ids)) if self.selected_queue_ids else None
                            sel_changed = True
                    if sel_changed:
                        if not self.selected_queue_ids:
                            self._restore_global_settings()
                        self.canvas_queue.set_selected_ids(self.selected_queue_ids)
                        self.update_settings_header_label()
                        self.update_settings_summary()
                        self._update_select_all_btn()
                    self.canvas_queue.update_item_status(item_id, status, ptext, done_stats=dstats)
                    if rstats: refresh_stats = True
                elif event_type == "refresh_queue":
                    with self.queue_lock: items_snapshot = list(self.queue_items)
                    self.canvas_queue.set_items(items_snapshot)
                    refresh_stats = True
                elif event_type == "refresh_stats": refresh_stats = True

            for (item_id, display_title, tag) in jobs_to_start:
                self.active_jobs_canvas.start_job(item_id, display_title, tag)

            for item_id, (pct, t_str, s_str, f_str, eta_str) in progress_updates.items():
                self.active_jobs_canvas.update_progress(item_id, pct, t_str, s_str, f_str, eta_str)

            for item_id, is_completed in jobs_to_end.items():
                self.active_jobs_canvas.end_job(item_id, completed=is_completed)

            if jobs_to_start or jobs_to_end:
                self.update_active_jobs_layout()

            if latest_state is not None: self._apply_app_state(latest_state)
            if refresh_stats or progress_updates: self._update_queue_stats()

            if logs_buffer:
                combined_text = "".join(logs_buffer)
                is_console_visible = (self.tabview.get() == "Live Console")
                was_at_bottom = True
                if is_console_visible:
                    tb = getattr(self.log_text, "_textbox", None)
                    if tb and tb.winfo_ismapped():
                        try:
                            _, y_bot = tb.yview()
                            was_at_bottom = (y_bot >= 0.985)
                        except Exception: was_at_bottom = True

                self.log_text.insert("end", combined_text)
                line_count = int(self.log_text.index("end-1c").split(".")[0])
                if line_count > 2500:
                    self.log_text.delete("1.0", "400.0")
                    self.log_scroller.sync_position()
                    if was_at_bottom: self.log_text.see("end")

                if is_console_visible and was_at_bottom and not self.log_scroller.is_animating:
                    self.log_text.see("end")
        except Exception: pass
        finally:
            self.root.after(100, self._process_ui_queue)

    def _apply_app_state(self, state):
        if state == "encoding":
            if hasattr(self, "active_jobs_canvas"): self.active_jobs_canvas.set_paused(False)
            self.status_badge.configure(text="● ENCODING", text_color=ULTRA_TEXT, fg_color=ULTRA_BG)
            self.btn_cancel.configure(state="normal")
            self.update_action_button_ui()
        elif state == "paused":
            if hasattr(self, "active_jobs_canvas"): self.active_jobs_canvas.set_paused(True)
            self.status_badge.configure(text="❚❚ PAUSED", text_color=HOLD_TEXT, fg_color=HOLD_BG)
            self.btn_cancel.configure(state="normal")
            self.update_action_button_ui()
        elif state == "idle_wait":
            if hasattr(self, "active_jobs_canvas"): self.active_jobs_canvas.set_paused(True)
            busy_app = getattr(self, "_idle_busy_app", None)
            rem = getattr(self, "_idle_wait_rem", 0)
            badge_txt = f"❚❚ BUSY ({busy_app})" if busy_app else (f"❚❚ WAIT IDLE ({rem}s)" if rem > 0 else "❚❚ WAIT IDLE")
            self.status_badge.configure(text=badge_txt, text_color=HOLD_TEXT, fg_color=HOLD_BG)
            self.btn_cancel.configure(state="normal")
            self.update_action_button_ui()
        elif state == "idle":
            if hasattr(self, "active_jobs_canvas"): self.active_jobs_canvas.set_paused(False)
            self.status_badge.configure(text="● IDLE", text_color=DONE_GREEN, fg_color=DONE_BG)
            self.btn_cancel.configure(state="disabled")
            self.update_action_button_ui()
        if hasattr(self, "lbl_batch_status"):
            self._update_queue_stats()

    def append_log(self, text):
        now_ts = time.strftime("[%H:%M:%S] ")
        lines = text.splitlines(True)
        formatted_lines = []
        for line in lines:
            if line.strip() and not line.startswith(" ") and not line.startswith("	"):
                formatted_lines.append(f"{now_ts}{line}")
            else:
                formatted_lines.append(line)
        formatted = "".join(formatted_lines)
        with LOG_LOCK:
            try:
                os.makedirs(os.path.dirname(LOG_FILE), exist_ok=True)
                with open(LOG_FILE, "a", encoding="utf-8") as f:
                    f.write(formatted)
                self._log_bytes_written = getattr(self, "_log_bytes_written", 0) + len(formatted)
                if self._log_bytes_written >= 1024 * 1024:
                    rotate_log_file()
                    self._log_bytes_written = 0
            except Exception:
                pass
        self.ui_queue.put(("log", formatted))

    def update_progress_ui(self, item_id, pct, time_str, speed_str, fps_str, eta_str):
        self.last_pct_map[item_id] = float(pct)
        self.last_progress_map[item_id] = (pct, time_str, speed_str, fps_str, eta_str)
        self.ui_queue.put(("progress", (item_id, (pct, time_str, speed_str, fps_str, eta_str))))

    def update_item_status_ui(self, item_id, status, progress_text=None, refresh_stats=False, done_stats=None):
        self.ui_queue.put(("item_status", (item_id, status, progress_text, refresh_stats, done_stats)))

    def on_active_job_done(self, item_id):
        with self.queue_lock:
            item = self.items_by_id.get(item_id)
            if item and item.get("status") not in ("cancelled", "failed"):
                item["status"] = "completed"
                dstats = item.pop("pending_done_stats", None)
                if dstats is not None:
                    item["done_stats"] = dstats
                else:
                    dstats = item.get("done_stats", "")
                self.canvas_queue.update_item_status(item_id, "completed", done_stats=dstats)
                self._update_queue_stats()
                if not getattr(self, "_closing_app", False):
                    self.save_queue_state()

    def set_app_state(self, state):
        self.ui_queue.put(("app_state", state))

    def step_quality(self, delta):
        is_vt = (self.encoder_var.get() == "AppleMediaEngine")
        min_q, max_q = (1, 100) if is_vt else (0, 51)
        val = max(min_q, min(max_q, int(round(self.quality_slider.get())) + delta))
        if is_vt: self.last_vt_quality = val
        else: self.last_cpu_crf = val
        self.quality_slider.set(val)
        self.lbl_quality_val.configure(text=get_quality_description(val, self.encoder_var.get()))
        self.mark_custom_settings()

    def step_concurrency(self, delta):
        modes = ["Sequential", "Balanced", "Turbo"]
        cur = getattr(self, "concurrency_mode", "Balanced")
        idx = modes.index(cur) if cur in modes else 1
        new_idx = max(0, min(len(modes) - 1, idx + delta))
        self.set_concurrency_mode(modes[new_idx])

    def edit_quality_dialog(self):
        is_vt = (self.encoder_var.get() == "AppleMediaEngine")
        if is_vt:
            dialog = ctk.CTkInputDialog(text="Enter VideoToolbox Quality (1 - 100):", title="Set Quality")
        else:
            dialog = ctk.CTkInputDialog(text="Enter Target CRF (0 - 51, lower is higher quality):", title="Set CRF")
        def _trigger_ok(event=None):
            try: dialog._ok_event()
            except Exception: pass
            return "break"
        for key_seq in ("<Return>", "<KP_Enter>"):
            dialog.bind(key_seq, _trigger_ok)
            if hasattr(dialog, "_entry"): dialog._entry.bind(key_seq, _trigger_ok)
        val_str = dialog.get_input()
        if val_str and val_str.strip():
            try:
                if is_vt:
                    val_int = max(1, min(100, int(val_str.strip())))
                    self.last_vt_quality = val_int
                else:
                    val_int = max(0, min(51, int(val_str.strip())))
                    self.last_cpu_crf = val_int
                self.quality_slider.set(val_int)
                self.lbl_quality_val.configure(text=get_quality_description(val_int, self.encoder_var.get()))
                self.mark_custom_settings()
            except ValueError: pass

    def edit_concurrency_dialog(self):
        modes = ["Sequential", "Balanced", "Turbo"]
        cur = getattr(self, "concurrency_mode", "Balanced")
        idx = modes.index(cur) if cur in modes else 1
        new_idx = (idx + 1) % len(modes)
        self.set_concurrency_mode(modes[new_idx])

    def on_quality_slider_change(self, value):
        val = int(round(float(value)))
        if self.encoder_var.get() == "AppleMediaEngine": self.last_vt_quality = val
        else: self.last_cpu_crf = val
        self.lbl_quality_val.configure(text=get_quality_description(val, self.encoder_var.get()))

    def sync_encoder_ui(self):
        is_vt = (self.encoder_var.get() == "AppleMediaEngine")
        is_h264 = ("H.264" in self.codec_var.get())
        opts = ["8-Bit 4:2:0"] if is_h264 else (["10-Bit 4:2:2", "10-Bit 4:2:0", "8-Bit 4:2:0"] if (not is_vt or HAS_VT_422) else ["10-Bit 4:2:0", "8-Bit 4:2:0"])
        self.chroma_cb.configure(values=opts)
        if self.chroma_var.get() not in opts: self.chroma_var.set(opts[0])

        if is_vt:
            self.lbl_quality_title.configure(text="Quality")
            self.quality_slider.configure(from_=1, to=100, number_of_steps=99)
            self.quality_slider.set(self.last_vt_quality)
        else:
            self.lbl_quality_title.configure(text="Quality")
            self.quality_slider.configure(from_=0, to=51, number_of_steps=51)
            self.quality_slider.set(self.last_cpu_crf)

        val = int(round(self.quality_slider.get()))
        self.lbl_quality_val.configure(text=get_quality_description(val, self.encoder_var.get()))

    def on_codec_menu_change(self, choice=None):
        if self._preset_loading or getattr(self, "_loading_selection_settings", False) or getattr(self, "_updating_settings", False):
            return
        self.sync_encoder_ui()
        self.mark_custom_settings()

    def on_preset_change(self, choice=None):
        name = self.preset_var.get()
        if name in self.presets:
            self.save_last_preset_choice(name)
            self._preset_loading = True
            self._updating_settings = True
            try:
                p = self.presets[name]
                c_val = str(p.get("container", "Auto")).strip().upper()
                c_disp = c_val if c_val in ("MP4", "MOV") else "Auto"
                self.current_container = c_disp
                if hasattr(self, "container_var"):
                    self.container_var.set(c_disp)
                a_val = normalize_audio_choice(p.get("audio", "Auto"))
                self.current_audio = a_val
                if hasattr(self, "audio_var"):
                    self.audio_var.set(a_val)
                self.codec_var.set(p.get("codec", "HEVC (H.265)"))
                if hasattr(self, "denoise_var"):
                    p_denoise = p.get("denoise", name in ("Log Footage", "Non-Log Footage"))
                    self.denoise_var.set(self._denoise_val_to_label(p_denoise))
                    self._style_denoise_menu()
                self.current_encoder = p.get("encoder", "AppleMediaEngine")
                self.encoder_var.set(self.current_encoder)
                chroma_setting = p.get("chroma", DEFAULT_CHROMA)
                if not HAS_VT_422 and "4:2:2" in chroma_setting: chroma_setting = "10-Bit 4:2:0"
                self.chroma_var.set(chroma_setting)
                res_setting = p.get("resolution", "Original")
                if hasattr(self, "resolution_var"):
                    self.resolution_var.set(res_setting if res_setting in self.resolution_cb.cget("values") else "Original")
                fps_setting = p.get("framerate", "Original")
                if hasattr(self, "framerate_var"):
                    self.framerate_var.set(fps_setting if fps_setting in self.framerate_cb.cget("values") else "Original")
                try: q_val = int(float(p.get("quality", 69)))
                except ValueError: q_val = 69
                q_enc = p.get("quality_encoder", p.get("encoder", "AppleMediaEngine"))
                if self.encoder_var.get() == "AppleMediaEngine":
                    if q_enc == "CPU":
                        q_val = crf_to_vt(q_val)
                    self.last_vt_quality = max(1, min(100, q_val))
                else:
                    if q_enc == "AppleMediaEngine":
                        q_val = vt_to_crf(q_val)
                    self.last_cpu_crf = max(0, min(51, q_val))
                self.sync_encoder_ui()
            finally:
                self._preset_loading = False
                self._updating_settings = False
            self.update_settings_summary()
            self.apply_settings_to_selected()

    def on_encoder_menu_change(self, choice=None):
        if self._preset_loading or getattr(self, "_loading_selection_settings", False) or getattr(self, "_updating_settings", False):
            return
        new_enc = self.encoder_var.get()
        if new_enc != self.current_encoder:
            cur_val = int(round(self.quality_slider.get()))
            if new_enc == "AppleMediaEngine":
                self.last_vt_quality = crf_to_vt(cur_val)
            else:
                self.last_cpu_crf = vt_to_crf(cur_val)
            self.current_encoder = new_enc
        self.sync_encoder_ui()
        self.mark_custom_settings()

    def setup_drag_and_drop(self):
        if not HAS_TKDND or not getattr(self.root, "TkdndVersion", None):
            self.append_log("[INFO] Drag & Drop library unavailable; manual browse buttons active.\n")
            return

        def on_drop(event):
            try:
                raw_data = getattr(event, 'data', '')
                if raw_data:
                    try:
                        files = self.root.tk.splitlist(raw_data)
                    except Exception:
                        pattern = r'\{([^}]+)\}|(\S+)'
                        matches = re.findall(pattern, raw_data)
                        files = [m[0] or m[1] for m in matches] if matches else [raw_data]
                    cleaned_files = [clean_file_path(f) for f in files if clean_file_path(f)]
                    if not cleaned_files:
                        return "break"
                    if hasattr(self, "tabview") and self.tabview.get() == "Media Inspector" and not os.path.isdir(cleaned_files[0]):
                        self.inspect_file(cleaned_files[0])
                    else:
                        if hasattr(self, "tabview") and self.tabview.get() == "Media Inspector":
                            self.tabview.set("Batch Queue")
                        self.handle_incoming_files(cleaned_files)
            except Exception as e:
                self.append_log(f"[ERROR] Drop processing error: {e}\n")
            return "break"

        def on_inspector_drop(event):
            try:
                raw_data = getattr(event, 'data', '')
                if raw_data:
                    try:
                        files = self.root.tk.splitlist(raw_data)
                    except Exception:
                        pattern = r'\{([^}]+)\}|(\S+)'
                        matches = re.findall(pattern, raw_data)
                        files = [m[0] or m[1] for m in matches] if matches else [raw_data]
                    cleaned_files = [clean_file_path(f) for f in files if clean_file_path(f)]
                    if cleaned_files:
                        if not os.path.isdir(cleaned_files[0]):
                            self.tabview.set("Media Inspector")
                            self.inspect_file(cleaned_files[0])
                        else:
                            self.tabview.set("Batch Queue")
                            self.handle_incoming_files(cleaned_files)
            except Exception as e:
                self.append_log(f"[ERROR] Inspector drop error: {e}\n")
            return "break"

        raw_targets = [
            self.root,
            getattr(self, "canvas_queue", None),
            getattr(self, "log_text", None),
            getattr(getattr(self, "log_text", None), "_textbox", None),
            getattr(self, "settings_card", None),
            getattr(self, "active_jobs_canvas", None),
            getattr(self, "status_card", None)
        ]
        targets = [w for w in raw_targets if w is not None]
        for w in targets:
            try:
                w.drop_target_register(DND_FILES)
                w.dnd_bind('<<Drop>>', on_drop)
            except Exception:
                pass

        inspector_targets = [
            getattr(self, "tab_inspector", None),
            getattr(self, "inspector_text", None),
            getattr(getattr(self, "inspector_text", None), "_textbox", None)
        ]
        for iw in [w for w in inspector_targets if w is not None]:
            try:
                iw.drop_target_register(DND_FILES)
                iw.dnd_bind('<<Drop>>', on_inspector_drop)
            except Exception:
                pass
    def _on_dest_changed(self, event=None):
        if getattr(self, "_dest_debounce_job", None):
            try:
                self.root.after_cancel(self._dest_debounce_job)
            except Exception:
                pass
            self._dest_debounce_job = None
        if getattr(self, "_loading_selection_settings", False) or getattr(self, "_preset_loading", False):
            return
        new_dest = self.dest_var.get().strip()
        if getattr(self, "selected_queue_ids", None):
            self.apply_settings_to_selected()
        else:
            self.save_output_dir(new_dest)
            with self.queue_lock:
                for item in self.queue_items:
                    if item.get("status") == "queued":
                        item["settings"]["dest_dir"] = os.path.expanduser(new_dest)

    def _debounce_dest_change(self, *args):
        if getattr(self, "_dest_debounce_job", None):
            try:
                self.root.after_cancel(self._dest_debounce_job)
            except Exception:
                pass
            self._dest_debounce_job = None
        if getattr(self, "_loading_selection_settings", False) or getattr(self, "_preset_loading", False):
            return
        self._dest_debounce_job = self.root.after(350, self._on_dest_changed)

    def browse_dest(self):
        folder = filedialog.askdirectory(initialdir=self.dest_var.get())
        if folder:
            self.dest_var.set(folder)
            self._on_dest_changed()

    def get_current_settings(self):
        try: q_val = int(round(float(self.quality_slider.get())))
        except Exception: q_val = 69 if self.encoder_var.get() == "AppleMediaEngine" else 18

        dest_dir = self.dest_var.get().strip() or os.path.expanduser("~/Desktop")
        preset_name = self.preset_var.get() if hasattr(self, "preset_var") else "Log Footage"
        cur_container = self.container_var.get() if hasattr(self, "container_var") else getattr(self, "current_container", "Auto")
        cur_audio = normalize_audio_choice(self.audio_var.get()) if hasattr(self, "audio_var") else ("LPCM (24-bit)" if cur_container == "MOV" else ("AAC" if cur_container == "MP4" else "Auto"))
        return {
            "dest_dir": os.path.expanduser(dest_dir),
            "preset": preset_name,
            "audio": cur_audio,
            "container": cur_container,
            "codec": self.codec_var.get(),
            "encoder": self.encoder_var.get(),
            "chroma": self.chroma_var.get(),
            "resolution": self.resolution_var.get() if hasattr(self, "resolution_var") else "Original",
            "framerate": self.framerate_var.get() if hasattr(self, "framerate_var") else "Original",
            "quality": q_val,
            "quality_encoder": self.encoder_var.get(),
            "speed": "fast",
            "concurrency": getattr(self, "concurrency_mode", "Balanced"),
            "tag_settings": bool(getattr(self, "tag_settings", False)),
            "denoise": self._denoise_label_to_val(self.denoise_var.get()) if hasattr(self, "denoise_var") else (preset_name in ("Log Footage", "Non-Log Footage")),
            "alpha_split": (preset_name == "Alpha Split (Fill + Matte)") or bool(self.presets.get(preset_name, {}).get("alpha_split", False))
        }

    def save_queue_state(self):
        try:
            with self.queue_lock:
                if not self.queue_items:
                    if os.path.exists(QUEUE_STATE_FILE):
                        try:
                            os.remove(QUEUE_STATE_FILE)
                        except OSError:
                            pass
                    return
                serialized = []
                for item in self.queue_items:
                    st = item.get("status", "queued")
                    if st in ("encoding", "suspended"):
                        st = "queued"
                    fi = item.get("folder_info")
                    fi_copy = {
                        "source_root": fi.get("source_root", ""),
                        "resolved": dict(fi.get("resolved", {})),
                        "resumed": bool(fi.get("resumed", False))
                    } if fi else None
                    serialized.append({
                        "path": item.get("path", ""),
                        "rel_dir": item.get("rel_dir", ""),
                        "folder_info": fi_copy,
                        "sub_rel": item.get("sub_rel", ""),
                        "filename": item.get("filename", ""),
                        "display_name": item.get("display_name", ""),
                        "settings": dict(item.get("settings", {})),
                        "status": st,
                        "done_stats": item.get("done_stats", ""),
                        "output_path": item.get("output_path"),
                        "replace_corrupt": bool(item.get("replace_corrupt", False)),
                    })
            os.makedirs(USER_PRESETS_DIR, exist_ok=True)
            tmp_path = QUEUE_STATE_FILE + ".tmp"
            with open(tmp_path, "w", encoding="utf-8") as f:
                json.dump(serialized, f, indent=2)
            os.replace(tmp_path, QUEUE_STATE_FILE)
        except Exception:
            pass

    def load_queue_state(self):
        try:
            if not os.path.exists(QUEUE_STATE_FILE):
                return
            with open(QUEUE_STATE_FILE, "r", encoding="utf-8") as f:
                data = json.load(f)
            if not isinstance(data, list) or not data:
                return
            folder_cache = {}
            restored = 0
            with self.queue_lock:
                for entry in data:
                    p = entry.get("path", "")
                    if not p or not os.path.exists(p):
                        continue
                    fi_raw = entry.get("folder_info")
                    fi_obj = None
                    if isinstance(fi_raw, dict) and fi_raw.get("source_root"):
                        res_items = tuple(sorted((fi_raw.get("resolved") or {}).items()))
                        fkey = (fi_raw["source_root"], res_items)
                        fi_obj = folder_cache.get(fkey)
                        if fi_obj is None:
                            fi_obj = {
                                "source_root": fi_raw["source_root"],
                                "resolved": dict(fi_raw.get("resolved") or {}),
                                "resumed": bool(fi_raw.get("resumed", True))
                            }
                            folder_cache[fkey] = fi_obj
                    st = entry.get("status", "queued")
                    if st not in ("queued", "completed", "failed", "cancelled"):
                        st = "queued"
                    self.item_counter += 1
                    item_data = {
                        "id": self.item_counter,
                        "path": p,
                        "rel_dir": entry.get("rel_dir", ""),
                        "folder_info": fi_obj,
                        "sub_rel": entry.get("sub_rel", ""),
                        "filename": entry.get("filename") or os.path.basename(p),
                        "display_name": entry.get("display_name") or os.path.basename(p),
                        "settings": dict(entry.get("settings") or self.get_current_settings()),
                        "status": st,
                        "progress_text": None,
                        "done_stats": entry.get("done_stats", ""),
                        "replace_corrupt": bool(entry.get("replace_corrupt", st == "queued"))
                    }
                    if entry.get("output_path"):
                        item_data["output_path"] = entry["output_path"]
                    self.queue_items.append(item_data)
                    self.items_by_id[self.item_counter] = item_data
                    restored += 1
            if restored > 0:
                self.canvas_queue.set_items(list(self.queue_items))
                self._update_queue_stats()
                q_cnt = sum(1 for q in self.queue_items if q["status"] == "queued")
                self.append_log(f"[INFO] Restored previous session ({restored} item(s), {q_cnt} queued).\n")
                self._start_background_probe()
        except Exception:
            pass

    def handle_incoming_files(self, files):
        job_settings = self.get_current_settings()
        dest_dir_check = job_settings.get("dest_dir", os.path.expanduser("~/Desktop"))
        resume_folder_map = {}
        filtered_files = []
        for f_in in files:
            clean_in = clean_file_path(f_in)
            if not clean_in:
                continue
            if os.path.isdir(clean_in):
                c_abs = os.path.abspath(clean_in)
                existing_outs = find_existing_output_folders(c_abs, dest_dir_check)
                if existing_outs:
                    cand_name = existing_outs[0]
                    ans = messagebox.askyesnocancel(
                        "Existing Output Folder Found",
                        f"Output folder '{cand_name}' already exists in:\n{dest_dir_check}\n\n"
                        f"• Yes: Resume into '{cand_name}' (skip completed videos, replace incomplete/corrupt files)\n"
                        f"• No: Create a new output folder\n"
                        f"• Cancel: Skip adding this folder"
                    )
                    if ans is None:
                        continue
                    elif ans is True:
                        resume_folder_map[c_abs] = cand_name
            filtered_files.append(f_in)
        if not filtered_files:
            return
        files = filtered_files
        with self.queue_lock: self.active_scans += 1

        def scan_worker(settings=job_settings, resume_map=resume_folder_map):
            batch_chunk = []
            total_added = 0
            batch_seen = set()
            dest_dir = settings.get("dest_dir", os.path.expanduser("~/Desktop"))

            def flush_chunk():
                nonlocal batch_chunk, total_added
                if not batch_chunk: return
                start_dispatcher = False
                added_count = 0
                queued_added = 0
                prepared_items = []
                for v_path, v_rel, f_info, s_rel in batch_chunk:
                    if v_path in batch_seen: continue
                    batch_seen.add(v_path)
                    file_name = os.path.basename(v_path)
                    disp_name = os.path.join(v_rel, file_name) if v_rel else file_name
                    item_status = "queued"
                    item_out_path = None
                    item_done_stats = ""
                    replace_corrupt = False

                    if f_info and f_info.get("resumed"):
                        res_name = f_info["resolved"].get(dest_dir)
                        if res_name:
                            target_dir = os.path.join(dest_dir, res_name, s_rel) if s_rel else os.path.join(dest_dir, res_name)
                            existing_out = find_existing_encoded_match(target_dir, v_path, settings)
                            if existing_out:
                                if is_valid_encoded_file(existing_out):
                                    item_status = "completed"
                                    item_out_path = existing_out
                                    try:
                                        orig_sz = os.path.getsize(v_path) if os.path.exists(v_path) else 0
                                        new_sz = os.path.getsize(existing_out)
                                        if orig_sz > 0 and new_sz > 0:
                                            diff_pct = ((orig_sz - new_sz) / float(orig_sz)) * 100.0
                                            pval = round(abs(diff_pct), 1)
                                            pnum = f"{int(pval)}%" if pval.is_integer() else f"{pval:.1f}%"
                                            pct_str = f"-{pnum}" if diff_pct >= 0 else f"+{pnum}"
                                            item_done_stats = f"• {format_bytes(new_sz)} ({pct_str}) • Resumed"
                                        else:
                                            item_done_stats = "• Resumed"
                                    except Exception:
                                        item_done_stats = "• Resumed"
                                else:
                                    replace_corrupt = True
                                    self.append_log(f"⚠️ [RESUME] Incomplete/corrupt file '{os.path.basename(existing_out)}' will be replaced for '{disp_name}'.\n")

                    item_data = {
                        "path": v_path, "rel_dir": v_rel,
                        "folder_info": f_info, "sub_rel": s_rel,
                        "filename": file_name, "display_name": disp_name,
                        "settings": dict(settings), "status": item_status, "progress_text": None,
                        "done_stats": item_done_stats,
                        "replace_corrupt": replace_corrupt
                    }
                    if item_out_path:
                        item_data["output_path"] = item_out_path
                    prepared_items.append(item_data)

                with self.process_lock:
                    with self.queue_lock:
                        for item_data in prepared_items:
                            self.item_counter += 1
                            item_data["id"] = self.item_counter
                            self.queue_items.append(item_data)
                            self.items_by_id[self.item_counter] = item_data
                            added_count += 1
                            if item_data["status"] == "queued":
                                queued_added += 1

                        if not self.dispatcher_alive and not self.is_running and queued_added > 0 and getattr(self, "auto_start", False):
                            self.dispatcher_alive = True
                            self.is_running = True
                            start_dispatcher = True

                batch_chunk = []
                if added_count > 0:
                    total_added += added_count
                    self.save_queue_state()
                    self.ui_queue.put(("refresh_queue", None))
                    if start_dispatcher:
                        if self.idle_only and get_system_idle_seconds() < float(getattr(self, "idle_delay", 5)):
                            self.is_idle_paused = True
                            self._idle_wait_rem = max(1, int(math.ceil(float(self.idle_delay) - get_system_idle_seconds())))
                            self.set_app_state("idle_wait")
                        else:
                            self.is_idle_paused = False
                            self.set_app_state("encoding")
                        threading.Thread(target=self._batch_dispatcher, daemon=True).start()

            try:
                for f in files:
                    clean = clean_file_path(f)
                    if not clean: continue
                    if os.path.isdir(clean):
                        clean_abs = os.path.abspath(clean)
                        if clean_abs in resume_map:
                            folder_name = resume_map[clean_abs]
                            folder_info = {"source_root": clean_abs, "resolved": {dest_dir: folder_name}, "resumed": True}
                        else:
                            folder_name = os.path.basename(os.path.normpath(clean_abs)) or "Encoded_Output"
                            folder_info = {"source_root": clean_abs, "resolved": {}}
                        for root_dir, _, filenames in os.walk(clean_abs):
                            sub_rel = os.path.relpath(root_dir, clean_abs)
                            sub_rel_clean = "" if sub_rel == "." else sub_rel
                            folder_rel = folder_name if sub_rel == "." else os.path.join(folder_name, sub_rel)
                            for fname in sorted(filenames):
                                if fname.startswith("."): continue
                                if fname.lower().endswith(SUPPORTED_EXTENSIONS):
                                    abs_path = os.path.abspath(os.path.join(root_dir, fname))
                                    batch_chunk.append((abs_path, folder_rel, folder_info, sub_rel_clean))
                                    if len(batch_chunk) >= 50: flush_chunk()
                    elif os.path.isfile(clean):
                        if not os.path.basename(clean).startswith("."):
                            if clean.lower().endswith(SUPPORTED_EXTENSIONS):
                                abs_path = os.path.abspath(clean)
                                batch_chunk.append((abs_path, "", None, ""))
                                if len(batch_chunk) >= 50: flush_chunk()

                flush_chunk()
                if total_added > 0:
                    self.append_log(f"[INFO] Added {total_added} file(s) to queue.\n")
                    self._start_background_probe()
            finally:
                with self.queue_lock: self.active_scans = max(0, self.active_scans - 1)

        threading.Thread(target=scan_worker, daemon=True).start()

    def remove_or_cancel_item(self, item_id):
        with self.queue_lock:
            item = self.items_by_id.get(item_id)
            if not item: return
            if item["status"] == "queued":
                self.queue_items.remove(item)
                self.items_by_id.pop(item_id, None)
                self.selected_queue_ids.discard(item_id)
                if getattr(self, "_selection_pivot_id", None) == item_id:
                    self._selection_pivot_id = None
                self.canvas_queue.set_items(self.queue_items)
                self.canvas_queue.set_selected_ids(self.selected_queue_ids)
                self.update_settings_header_label()
                self.update_settings_summary()
                self._update_queue_stats()
                self.save_queue_state()
                return
        self.cancel_single_item(item_id)

    def cancel_single_item(self, item_id):
        with self.process_lock:
            self.cancelled_ids.add(item_id)
            self.suspended_ids.discard(item_id)
            self.retrying_ids.discard(item_id)
            self._last_hw_release_time = time.time()
            proc = self.active_processes.get(item_id)

        def terminate_job():
            if proc and proc.poll() is None:
                try:
                    safe_killpg(proc, signal.SIGCONT, signal.SIGTERM)
                    try:
                        proc.wait(timeout=0.4)
                    except Exception:
                        safe_killpg(proc, signal.SIGKILL)
                        try:
                            proc.wait(timeout=0.4)
                        except Exception:
                            pass
                except Exception: pass

        threading.Thread(target=terminate_job, daemon=True).start()

    def clear_completed_items(self):
        self._last_batch_summary = None
        with self.queue_lock:
            self.queue_items = [q for q in self.queue_items if q["status"] not in ("completed", "failed", "cancelled")]
            self.items_by_id = {q["id"]: q for q in self.queue_items}
            remaining_ids = set(self.items_by_id.keys())
            self.last_pct_map = {k: v for k, v in self.last_pct_map.items() if k in remaining_ids}
            self.last_progress_map = {k: v for k, v in self.last_progress_map.items() if k in remaining_ids}
            items_snapshot = list(self.queue_items)
        self.canvas_queue.set_items(items_snapshot)
        self._update_queue_stats()
        self.save_queue_state()

    def clear_queued_items(self):
        with self.queue_lock:
            removed_count = sum(1 for q in self.queue_items if q["status"] == "queued")
            self.queue_items = [q for q in self.queue_items if q["status"] != "queued"]
            self.items_by_id = {q["id"]: q for q in self.queue_items}
            self.selected_queue_ids.clear()
            self._selection_pivot_id = None
            items_snapshot = list(self.queue_items)
        self._restore_global_settings()
        self.canvas_queue.set_items(items_snapshot)
        self.canvas_queue.set_selected_ids(self.selected_queue_ids)
        self.update_settings_header_label()
        self.update_settings_summary()
        self._update_queue_stats()
        self.save_queue_state()
        if removed_count > 0: self.append_log(f"[INFO] Cleared {removed_count} queued item(s).\n")

    def _update_queue_stats(self):
        with self.queue_lock:
            total = len(self.queue_items)
            completed = sum(1 for q in self.queue_items if q["status"] in ("completed", "failed", "cancelled"))
            running = sum(1 for q in self.queue_items if q["status"] == "encoding")
            on_hold = sum(1 for q in self.queue_items if q["status"] == "suspended")
            queued = sum(1 for q in self.queue_items if q["status"] == "queued")
            total_progress = 0.0
            rem_media_sec = 0.0
            known_durs = []
            unprobed_queued = 0
            active_speed_sum = 0.0
            active_speed_count = 0
            for q in self.queue_items:
                st = q.get("status")
                qid = q["id"]
                v_info = q.get("video_info")
                q_dur = float(v_info[0]) if (v_info and len(v_info) > 0 and v_info[0]) else 0.0
                if q_dur > 0:
                    known_durs.append(q_dur)
                if st in ("completed", "failed", "cancelled"):
                    total_progress += 1.0
                elif st == "queued":
                    if q_dur > 0:
                        rem_media_sec += q_dur
                    else:
                        unprobed_queued += 1
                elif st in ("encoding", "suspended"):
                    item_pct = float(self.last_pct_map.get(qid, 0.0))
                    total_progress += min(0.999, max(0.0, item_pct / 100.0))
                    lm = self.item_live_metrics.get(qid)
                    if lm:
                        c_sec, l_dur, sp_v = lm
                        eff_dur = l_dur if l_dur > 0 else q_dur
                        if eff_dur > 0:
                            rem_media_sec += max(0.0, eff_dur - c_sec)
                        if st == "encoding" and sp_v > 0:
                            active_speed_sum += sp_v
                            active_speed_count += 1
                    elif q_dur > 0:
                        rem_media_sec += q_dur * (1.0 - min(1.0, max(0.0, item_pct / 100.0)))
            if unprobed_queued > 0 and known_durs:
                rem_media_sec += unprobed_queued * (sum(known_durs) / len(known_durs))

        if total == 0:
            self._last_batch_summary = None
            self._batch_speed_ema = None
            self.lbl_batch_status.configure(text="Queue is empty")
            self.batch_target_pct = 0.0
            self.batch_cur_pct = 0.0
            self.batch_velocity = 0.0
            if getattr(self, "batch_anim_job", None) is not None:
                try: self.root.after_cancel(self.batch_anim_job)
                except Exception: pass
                self.batch_anim_job = None
            self.lbl_batch_pct.configure(text="0%")
            self.batch_progress_bar.set(0)
            cols = (TEXT_MUTED, TEXT_MUTED, ULTRA_TEXT)
            if getattr(self, "_last_batch_colors", None) != cols:
                self.lbl_batch_status.configure(text_color=cols[0])
                self.lbl_batch_pct.configure(text_color=cols[1])
                self.batch_progress_bar.configure(progress_color=cols[2])
                self._last_batch_colors = cols
            self._update_select_all_btn()
        else:
            is_batch_done = (completed == total and running == 0 and on_hold == 0 and queued == 0)
            target_p = min(100.0, max(0.0, (total_progress / total) * 100.0)) if total > 0 else 0.0
            self.batch_target_pct = target_p
            self.batch_cur_pct = target_p
            if is_batch_done:
                new_p = 1.0
                new_pct_str = "100%"
                cols = (DONE_GREEN, DONE_GREEN, DONE_GREEN)
            else:
                new_p = max(0.0, min(0.99, target_p / 100.0))
                new_pct_str = f"{min(99, int(round(target_p)))}%"
                if self.is_paused or self.is_idle_paused:
                    cols = (HOLD_TEXT, HOLD_TEXT, HOLD_TEXT)
                elif running > 0 or on_hold > 0:
                    cols = (ULTRA_TEXT, ULTRA_TEXT, ULTRA_TEXT)
                else:
                    cols = (TEXT_PRIMARY, TEXT_MUTED, ULTRA_TEXT)
            if hasattr(self, "batch_progress_bar"):
                if abs(self.batch_progress_bar.get() - new_p) > 0.001:
                    self.batch_progress_bar.set(new_p)
                if getattr(self, "_last_batch_colors", None) != cols:
                    self.lbl_batch_status.configure(text_color=cols[0])
                    self.lbl_batch_pct.configure(text_color=cols[1])
                    self.batch_progress_bar.configure(progress_color=cols[2])
                    self._last_batch_colors = cols
            if hasattr(self, "lbl_batch_pct") and self.lbl_batch_pct.cget("text") != new_pct_str:
                self.lbl_batch_pct.configure(text=new_pct_str)
            if is_batch_done:
                self._batch_speed_ema = None
            elif active_speed_sum > 0 and not self.is_paused and not self.is_idle_paused:
                now_m = time.monotonic()
                if getattr(self, "_batch_speed_ema", None) is None:
                    init_speed = active_speed_sum * (running / active_speed_count) if (running > active_speed_count > 0) else active_speed_sum
                    self._batch_speed_ema = init_speed
                    self._last_batch_eta_t = now_m
                elif (now_m - getattr(self, "_last_batch_eta_t", 0.0)) >= 0.8:
                    self._batch_speed_ema = 0.25 * active_speed_sum + 0.75 * self._batch_speed_ema
                    self._last_batch_eta_t = now_m

            txt = f"Batch: {completed}/{total} Completed"
            parts = []
            if running > 0: parts.append(f"{running} Active")
            if on_hold > 0: parts.append(f"{on_hold} On Hold")
            if queued > 0: parts.append(f"{queued} Queued")
            if not is_batch_done and self.is_running:
                eff_speed = getattr(self, "_batch_speed_ema", None)
                if self.is_paused or self.is_idle_paused:
                    parts.append("ETA: --:--")
                elif rem_media_sec > 0 and eff_speed and eff_speed > 0:
                    parts.append(format_eta_str(rem_media_sec / eff_speed))
                elif running > 0:
                    parts.append("ETA: --:--")
            if parts: txt += " • " + " • ".join(parts)
            elif completed > 0 and getattr(self, "_last_batch_summary", None):
                txt += f"  •  {self._last_batch_summary}"
            if self.lbl_batch_status.cget("text") != txt:
                self.lbl_batch_status.configure(text=txt)
            self._update_select_all_btn()

    def add_files_dialog(self):
        ext_patterns = " ".join(f"*{ext}" for ext in SUPPORTED_EXTENSIONS)
        files = filedialog.askopenfilenames(title="Select Video Files", filetypes=[("Supported Videos", ext_patterns), ("All Files", "*.*")])
        if files: self.handle_incoming_files(files)

    def add_folder_dialog(self):
        folder = filedialog.askdirectory(title="Select Folder to Encode")
        if folder: self.handle_incoming_files([folder])

    def handle_action_button(self):
        if not self.is_running:
            self.start_batch()
        else:
            self.toggle_pause()

    def update_action_button_ui(self):
        if not hasattr(self, "btn_pause"):
            return
        if not self.is_running:
            self.btn_pause.configure(
                text="▶  Start",
                fg_color=ULTRA_BG,
                hover_color=ULTRA_BG_HOVER,
                text_color=ULTRA_TEXT,
                border_width=1,
                border_color=ULTRA_BORDER,
                state="normal"
            )
        elif self.is_paused:
            self.btn_pause.configure(
                text="▶  Resume",
                fg_color=HOLD_BG,
                hover_color=HOLD_BG_HOVER,
                text_color=HOLD_TEXT,
                border_width=1,
                border_color=HOLD_BORDER,
                state="normal"
            )
        else:
            self.btn_pause.configure(
                text="⏸  Pause",
                fg_color=NEUTRAL_BTN,
                hover_color=NEUTRAL_BTN_HOVER,
                text_color=TEXT_PRIMARY,
                border_width=0,
                state="normal"
            )

    def _start_background_probe(self):
        with self.queue_lock:
            if getattr(self, "_bg_probe_running", False):
                return
            self._bg_probe_running = True

        def _probe_worker():
            probed_since_ui = 0
            try:
                while not getattr(self, "_closing_app", False):
                    cand = None
                    with self.queue_lock:
                        for q in self.queue_items:
                            if q.get("status") == "queued" and "video_info" not in q and not q.get("_probing"):
                                q["_probing"] = True
                                cand = q
                                break
                    if not cand:
                        break
                    try:
                        self.get_item_res_weight(cand)
                    finally:
                        cand.pop("_probing", None)
                    probed_since_ui += 1
                    if probed_since_ui >= 4:
                        probed_since_ui = 0
                        self.ui_queue.put(("refresh_stats", None))
                    time.sleep(0.02)
            finally:
                with self.queue_lock:
                    self._bg_probe_running = False
                if not getattr(self, "_closing_app", False):
                    self.ui_queue.put(("refresh_stats", None))

        threading.Thread(target=_probe_worker, daemon=True).start()

    def start_batch(self):
        if self.is_running:
            return
        self.clear_selection()
        self._dispatcher_crash_count = 0
        self._start_background_probe()
        with self.queue_lock:
            has_queued = any(q["status"] == "queued" for q in self.queue_items)
            if not has_queued:
                self.append_log("[INFO] No queued items to encode.\n")
                return
            if not self.dispatcher_alive:
                self.dispatcher_alive = True
                self.is_running = True
                self.is_paused = False
                if self.idle_only:
                    idle_now = get_system_idle_seconds()
                    if idle_now < float(getattr(self, "idle_delay", 5)):
                        self.is_idle_paused = True
                        self._idle_wait_rem = max(1, int(math.ceil(float(self.idle_delay) - idle_now)))
                        self.set_app_state("idle_wait")
                        self.append_log(f"❚❚ [IDLE-WAIT] Armed — encoding will start after {self.idle_delay}s of inactivity.\n")
                    else:
                        self.is_idle_paused = False
                        self.set_app_state("encoding")
                else:
                    self.is_idle_paused = False
                    self.set_app_state("encoding")
                threading.Thread(target=self._batch_dispatcher, daemon=True).start()

    def on_queue_item_selected(self, item_id, event=None):
        if item_id is None:
            self.clear_selection()
            return
        with self.queue_lock:
            item = self.items_by_id.get(item_id)
            if not item or item.get("status") != "queued":
                self.clear_selection()
                return
        if not getattr(self, "selected_queue_ids", None) and getattr(self, "_saved_global_settings", None) is None:
            self._saved_global_settings = self.get_current_settings()

        state = getattr(event, "state", 0) if event else 0
        if not isinstance(state, int):
            state = 0

        is_shift = bool(state & 0x0001)
        is_cmd_or_ctrl = bool(state & 0x0004 or state & 0x0008 or state & 0x0010 or state & 0x0018)

        if is_shift:
            pivot_id = getattr(self, "_selection_pivot_id", None)
            with self.queue_lock:
                all_ids = [q["id"] for q in self.queue_items]
            if pivot_id in all_ids and item_id in all_ids:
                idx1 = all_ids.index(pivot_id)
                idx2 = all_ids.index(item_id)
                low, high = min(idx1, idx2), max(idx1, idx2)
                with self.queue_lock:
                    range_ids = {
                        q["id"] for q in self.queue_items[low:high + 1]
                        if q.get("status") == "queued"
                    }
                if is_cmd_or_ctrl:
                    self.selected_queue_ids.update(range_ids)
                else:
                    self.selected_queue_ids = range_ids
            else:
                self.selected_queue_ids = {item_id}
                self._selection_pivot_id = item_id
        elif is_cmd_or_ctrl:
            if item_id in self.selected_queue_ids:
                self.selected_queue_ids.remove(item_id)
                if getattr(self, "_selection_pivot_id", None) == item_id:
                    self._selection_pivot_id = next(iter(self.selected_queue_ids)) if self.selected_queue_ids else None
            else:
                self.selected_queue_ids.add(item_id)
                self._selection_pivot_id = item_id
        else:
            if self.selected_queue_ids == {item_id}:
                self.selected_queue_ids.clear()
                self._selection_pivot_id = None
            else:
                self.selected_queue_ids = {item_id}
                self._selection_pivot_id = item_id

        self.canvas_queue.set_selected_ids(self.selected_queue_ids)
        self.load_selected_item_settings()
        self._update_select_all_btn()

    def load_selected_item_settings(self):
        if not self.selected_queue_ids:
            self.update_settings_header_label()
            self.update_settings_summary()
            return
        # If 1 item is selected, load its values. If multiple items are selected,
        # load the pivot/clicked item's settings so user can use them as a base to override.
        target_id = getattr(self, "_selection_pivot_id", None)
        if not target_id or target_id not in self.selected_queue_ids:
            target_id = next(iter(self.selected_queue_ids))
        with self.queue_lock:
            item = self.items_by_id.get(target_id)
            st = dict(item.get("settings", {})) if item else None
        if st:
            self._loading_selection_settings = True
            try:
                p_val = st.get("preset")
                if p_val and hasattr(self, "preset_var") and p_val in self.presets:
                    self.preset_var.set(p_val)
                c_val = st.get("codec", "HEVC (H.265)")
                self.codec_var.set(c_val)
                e_val = st.get("encoder", "AppleMediaEngine")
                self.current_encoder = e_val
                self.encoder_var.set(e_val)
                self.sync_encoder_ui()

                chr_val = st.get("chroma", DEFAULT_CHROMA)
                if not HAS_VT_422 and "4:2:2" in chr_val:
                    chr_val = "10-Bit 4:2:0"
                self.chroma_var.set(chr_val)
                if "resolution" in st and hasattr(self, "resolution_var"):
                    r_v = st.get("resolution", "Original")
                    self.resolution_var.set(r_v if r_v in self.resolution_cb.cget("values") else "Original")
                if "framerate" in st and hasattr(self, "framerate_var"):
                    f_v = st.get("framerate", "Original")
                    self.framerate_var.set(f_v if f_v in self.framerate_cb.cget("values") else "Original")
                if "container" in st and hasattr(self, "container_var"):
                    c_v = st.get("container", "Auto")
                    self.container_var.set(c_v if c_v in self.container_cb.cget("values") else "Auto")
                if hasattr(self, "audio_var"):
                    a_v = normalize_audio_choice(st.get("audio", "Auto"))
                    self.audio_var.set(a_v if a_v in self.audio_cb.cget("values") else "Auto")

                q_val = int(st.get("quality", 69))
                q_enc = st.get("quality_encoder", e_val)
                if e_val == "AppleMediaEngine":
                    if q_enc == "CPU":
                        q_val = crf_to_vt(q_val)
                    self.last_vt_quality = max(1, min(100, q_val))
                    self.quality_slider.set(self.last_vt_quality)
                else:
                    if q_enc == "AppleMediaEngine":
                        q_val = vt_to_crf(q_val)
                    self.last_cpu_crf = max(0, min(51, q_val))
                    self.quality_slider.set(self.last_cpu_crf)
                val = int(round(self.quality_slider.get()))
                self.lbl_quality_val.configure(text=get_quality_description(val, e_val))

                if "dest_dir" in st and st["dest_dir"]:
                    self.dest_var.set(st["dest_dir"])
                if "tag_settings" in st and hasattr(self, "cb_tag_settings"):
                    self.tag_settings = bool(st["tag_settings"])
                    if self.tag_settings: self.cb_tag_settings.select()
                    else: self.cb_tag_settings.deselect()
                if "denoise" in st and hasattr(self, "denoise_var"):
                    self.denoise_var.set(self._denoise_val_to_label(st["denoise"]))
                    self._style_denoise_menu()
            finally:
                self._loading_selection_settings = False
        self.update_settings_header_label()
        self.update_settings_summary()

    def _restore_global_settings(self):
        st = getattr(self, "_saved_global_settings", None)
        self._saved_global_settings = None
        if not st:
            return
        self._loading_selection_settings = True
        try:
            p_val = st.get("preset")
            if p_val and hasattr(self, "preset_var") and p_val in self.presets:
                self.preset_var.set(p_val)
            self.codec_var.set(st.get("codec", "HEVC (H.265)"))
            e_val = st.get("encoder", "AppleMediaEngine")
            self.current_encoder = e_val
            self.encoder_var.set(e_val)
            self.sync_encoder_ui()
            chr_val = st.get("chroma", DEFAULT_CHROMA)
            if not HAS_VT_422 and "4:2:2" in chr_val:
                chr_val = "10-Bit 4:2:0"
            self.chroma_var.set(chr_val)
            if hasattr(self, "resolution_var"):
                r_v = st.get("resolution", "Original")
                self.resolution_var.set(r_v if r_v in self.resolution_cb.cget("values") else "Original")
            if hasattr(self, "framerate_var"):
                f_v = st.get("framerate", "Original")
                self.framerate_var.set(f_v if f_v in self.framerate_cb.cget("values") else "Original")
            if hasattr(self, "container_var"):
                c_v = st.get("container", "Auto")
                self.container_var.set(c_v if c_v in self.container_cb.cget("values") else "Auto")
            if hasattr(self, "audio_var"):
                a_v = normalize_audio_choice(st.get("audio", "Auto"))
                self.audio_var.set(a_v if a_v in self.audio_cb.cget("values") else "Auto")
            q_val = int(st.get("quality", 69))
            if e_val == "AppleMediaEngine":
                self.last_vt_quality = max(1, min(100, q_val))
                self.quality_slider.set(self.last_vt_quality)
            else:
                self.last_cpu_crf = max(0, min(51, q_val))
                self.quality_slider.set(self.last_cpu_crf)
            self.lbl_quality_val.configure(text=get_quality_description(int(round(self.quality_slider.get())), e_val))
            if st.get("dest_dir"):
                self.dest_var.set(st["dest_dir"])
            if hasattr(self, "cb_tag_settings"):
                self.tag_settings = bool(st.get("tag_settings", False))
                if self.tag_settings: self.cb_tag_settings.select()
                else: self.cb_tag_settings.deselect()
            if hasattr(self, "denoise_var"):
                self.denoise_var.set(self._denoise_val_to_label(st.get("denoise", False)))
                self._style_denoise_menu()
        finally:
            self._loading_selection_settings = False

    def clear_selection(self):
        if getattr(self, "selected_queue_ids", None):
            self.selected_queue_ids.clear()
            self._selection_pivot_id = None
            self._restore_global_settings()
            self.canvas_queue.set_selected_ids(self.selected_queue_ids)
            self.update_settings_header_label()
            self.update_settings_summary()
            self._update_select_all_btn()

    def select_all_queue_items(self):
        with self.queue_lock:
            queued_ids = {q["id"] for q in self.queue_items if q.get("status") == "queued"}
        if not queued_ids:
            return
        if self.selected_queue_ids == queued_ids:
            self.clear_selection()
        else:
            if not getattr(self, "selected_queue_ids", None) and getattr(self, "_saved_global_settings", None) is None:
                self._saved_global_settings = self.get_current_settings()
            self.selected_queue_ids = set(queued_ids)
            self._selection_pivot_id = next(iter(self.selected_queue_ids))
            self.canvas_queue.set_selected_ids(self.selected_queue_ids)
            self.load_selected_item_settings()
        self._update_select_all_btn()

    def _update_select_all_btn(self):
        if not hasattr(self, "btn_select_all"):
            return
        with self.queue_lock:
            queued_ids = {q["id"] for q in self.queue_items if q.get("status") == "queued"}
        btn_txt = "Deselect All" if (queued_ids and self.selected_queue_ids == queued_ids) else "Select All"
        if self.btn_select_all.cget("text") != btn_txt:
            self.btn_select_all.configure(text=btn_txt)

    def _on_select_all_key(self, event=None):
        try:
            focused = self.root.focus_get()
            if focused:
                w_class = focused.winfo_class()
                if w_class in ("Entry", "Text", "TEntry", "TCombobox"):
                    return
        except Exception:
            pass
        if hasattr(self, "tabview") and self.tabview.get() == "Batch Queue":
            self.select_all_queue_items()
            return "break" 

    def _on_delete_key(self, event=None):
        try:
            focused = self.root.focus_get()
            if focused:
                w_class = focused.winfo_class()
                if w_class in ("Entry", "Text", "TEntry", "TCombobox"):
                    return
        except Exception:
            pass
        if getattr(self, "selected_queue_ids", None):
            self.delete_selected_queue_items()
            return "break"

    def delete_selected_queue_items(self):
        sel = list(getattr(self, "selected_queue_ids", set()))
        if not sel:
            return
        removed_count = 0
        to_cancel = []
        with self.queue_lock:
            for iid in sel:
                item = self.items_by_id.get(iid)
                if not item:
                    continue
                if item.get("status") == "queued":
                    if item in self.queue_items:
                        self.queue_items.remove(item)
                    self.items_by_id.pop(iid, None)
                    removed_count += 1
                else:
                    to_cancel.append(iid)
            self.selected_queue_ids.clear()
            self._selection_pivot_id = None
            items_snapshot = list(self.queue_items)

        for cid in to_cancel:
            self.cancel_single_item(cid)

        self._restore_global_settings()
        self.canvas_queue.set_items(items_snapshot)
        self.canvas_queue.set_selected_ids(self.selected_queue_ids)
        self.update_settings_header_label()
        self.update_settings_summary()
        self._update_queue_stats()
        self.save_queue_state()
        if removed_count > 0:
            self.append_log(f"[INFO] Removed {removed_count} selected item(s) from queue.\n")

    def apply_settings_to_selected(self):
        if getattr(self, "_loading_selection_settings", False):
            return
        if not getattr(self, "selected_queue_ids", None):
            return
        current_settings = self.get_current_settings()
        with self.queue_lock:
            for iid in list(self.selected_queue_ids):
                item = self.items_by_id.get(iid)
                if item and item.get("status") == "queued":
                    item["settings"] = dict(current_settings)
            items_snapshot = list(self.queue_items)
        self.canvas_queue.set_items(items_snapshot)
        self.canvas_queue.set_selected_ids(self.selected_queue_ids)
        self.save_queue_state()

    def _update_item_hold_clock(self, item_id):
        st = self.item_hold_state.setdefault(item_id, {"held_total": 0.0, "held_since": None})
        is_held = self.is_paused or self.is_idle_paused or (item_id in self.suspended_ids)
        now_m = time.monotonic()
        if is_held and st["held_since"] is None:
            st["held_since"] = now_m
        elif not is_held and st["held_since"] is not None:
            st["held_total"] += max(0.0, now_m - st["held_since"])
            st["held_since"] = None

    def _get_item_active_time(self, item_id):
        with self.process_lock:
            self._update_item_hold_clock(item_id)
            st = self.item_hold_state[item_id]
            held = st["held_total"]
            if st["held_since"] is not None:
                held += max(0.0, time.monotonic() - st["held_since"])
        return time.monotonic() - held

    def toggle_pause(self):
        if not self.is_running: return
        with self.process_lock:
            try:
                if not self.is_paused:
                    self.is_paused = True
                    self.is_idle_paused = False
                    self._idle_busy_app = None
                    for iid in list(self.running_ids | self.suspended_ids):
                        self._update_item_hold_clock(iid)
                    self.set_app_state("paused")
                    for proc in list(self.active_processes.values()):
                        if proc and proc.poll() is None:
                            safe_killpg(proc, signal.SIGSTOP)
                    self.append_log("❚❚ [PAUSED] Encoding queue paused.\n")
                else:
                    self.is_paused = False
                    idle_now = get_system_idle_seconds()
                    if self.idle_only and (idle_now < float(getattr(self, "idle_delay", 5)) or self._cached_nle_busy):
                        self.is_idle_paused = True
                        self._idle_wait_rem = max(1, int(math.ceil(float(self.idle_delay) - idle_now))) if idle_now < float(self.idle_delay) else 0
                        self.set_app_state("idle_wait")
                        self.append_log("❚❚ [IDLE-WAIT] Queue unpaused — waiting for system inactivity.\n")
                    else:
                        self.is_idle_paused = False
                        for iid in list(self.running_ids | self.suspended_ids):
                            self._update_item_hold_clock(iid)
                        self.set_app_state("encoding")
                        for item_id in list(self.running_ids):
                            proc = self.active_processes.get(item_id)
                            if proc and proc.poll() is None:
                                safe_killpg(proc, signal.SIGCONT)
                        self.append_log("▶ [RESUMED] Encoding queue resumed.\n")
            except Exception as e: self.append_log(f"[ERROR] Pause toggle failed: {e}\n")

    def cancel_current(self):
        with self.process_lock: has_active = bool(self.running_ids or self.active_processes)
        if not has_active or not self.is_running: return
        if messagebox.askyesno("Cancel Encodings", "Stop currently active encodes in this window?"):
            def terminate_active():
                procs_to_wait = []
                with self.process_lock:
                    active_ids = list(self.running_ids | set(self.active_processes.keys()))
                    self._last_hw_release_time = time.time()
                    for item_id in active_ids:
                        self.cancelled_ids.add(item_id)
                        self.suspended_ids.discard(item_id)
                        self.running_ids.discard(item_id)
                        proc = self.active_processes.get(item_id)
                        if proc and proc.poll() is None:
                            safe_killpg(proc, signal.SIGCONT, signal.SIGKILL)
                            procs_to_wait.append(proc)
                for proc in procs_to_wait:
                    try:
                        proc.wait(timeout=0.5)
                    except Exception:
                        pass
            threading.Thread(target=terminate_active, daemon=True).start()

    def probe_media_file(self, filepath, timeout=20):
        cmd = [
            FFPROBE_BIN, "-v", "error",
            "-show_format", "-show_streams", "-show_chapters",
            "-of", "json", filepath
        ]
        for attempt in range(2):
            try:
                to = timeout if attempt == 0 else max(timeout, 25)
                res = subprocess.run(cmd, capture_output=True, text=True, timeout=to)
                if res.returncode == 0 and res.stdout.strip():
                    return json.loads(res.stdout)
            except Exception:
                pass
        return {}

    def get_probe_data(self, item_or_path):
        if isinstance(item_or_path, dict):
            cached = item_or_path.get("probe_data")
            if cached and cached.get("streams"):
                return cached
            probe = self.probe_media_file(item_or_path["path"])
            if probe and probe.get("streams"):
                item_or_path["probe_data"] = probe
            return probe
        return self.probe_media_file(item_or_path)

    def get_video_stream_info(self, filepath, probe_data=None):
        duration, fps, width, height, timecode, pix_fmt = 0.0, 29.97, 0, 0, None, ""
        data = probe_data if (probe_data and probe_data.get("streams")) else self.probe_media_file(filepath)
        fdata = data.get("format", {})
        if "duration" in fdata:
            try: duration = max(0.0, float(fdata["duration"]))
            except ValueError: pass
        ftags = {str(k).lower(): v for k, v in fdata.get("tags", {}).items()}
        if "timecode" in ftags: timecode = ftags["timecode"]

        streams = data.get("streams", [])
        for s in streams:
            if "duration" in s:
                try: duration = max(duration, float(s["duration"]))
                except ValueError: pass
            if not timecode and (s.get("codec_tag_string") == "tmcd" or s.get("codec_name") == "bin_data"):
                d_tags = {str(k).lower(): v for k, v in (s.get("tags") or {}).items()}
                if "timecode" in d_tags: timecode = d_tags["timecode"]
        v_stream = next((s for s in streams if s.get("codec_type") == "video" and (s.get("disposition", {}) or {}).get("attached_pic") != 1), None)
        if v_stream:
            if "duration" in v_stream:
                try: duration = max(duration, float(v_stream["duration"]))
                except ValueError: pass
            if "width" in v_stream:
                try: width = int(v_stream["width"])
                except ValueError: pass
            if "height" in v_stream:
                try: height = int(v_stream["height"])
                except ValueError: pass
            stags = {str(k).lower(): v for k, v in v_stream.get("tags", {}).items()}
            if not timecode and "timecode" in stags: timecode = stags["timecode"]
            if "pix_fmt" in v_stream: pix_fmt = str(v_stream["pix_fmt"]).lower()

            def parse_rate(rate_str):
                if not rate_str or rate_str in ("0/0", "N/A"): return None
                try:
                    if "/" in rate_str:
                        n, d = rate_str.split("/", 1)
                        return (float(n) / float(d)) if float(d) > 0 else None
                    return float(rate_str)
                except: return None

            fps_cand = parse_rate(v_stream.get("avg_frame_rate")) or parse_rate(v_stream.get("r_frame_rate"))
            if fps_cand and 1.0 <= fps_cand <= 300.0: fps = fps_cand
        return duration, fps, width, height, timecode, pix_fmt

    def analyze_pcm_audio_tracks(self, filepath, probe_data=None, duration=0.0):
        import array as _array
        try:
            data = probe_data if (probe_data and probe_data.get("streams")) else self.probe_media_file(filepath)
            a_streams = [s for s in data.get("streams", []) if s.get("codec_type") == "audio"]
            if len(a_streams) != 4:
                return False, set(), ""
            for s in a_streams:
                cname = str(s.get("codec_name", "")).lower()
                try:
                    ch = int(s.get("channels") or 1)
                except (ValueError, TypeError):
                    ch = 1
                if ch != 1 or ("pcm" not in cname and cname not in ("wav", "aiff")):
                    return False, set(), ""

            idx0, idx1, idx2, idx3 = [s.get("index") for s in a_streams]
            if any(x is None for x in (idx0, idx1, idx2, idx3)):
                return False, set(), ""

            if duration and duration > 8.0:
                sample_windows = [(0.0, 3.0), (round(duration * 0.45, 2), 3.0)]
            else:
                sample_windows = [(0.0, 6.0)]

            max_amp = [0, 0, 0, 0]
            sum_abs = [0, 0, 0, 0]
            sum_diff_02 = 0
            sum_diff_13 = 0
            total_frames = 0

            for start_t, win_dur in sample_windows:
                cmd = [FFMPEG_BIN, "-v", "error"]
                if start_t > 0.0:
                    cmd.extend(["-ss", str(start_t)])
                cmd.extend([
                    "-t", str(win_dur),
                    "-i", filepath,
                    "-filter_complex", f"[0:{idx0}][0:{idx1}][0:{idx2}][0:{idx3}]amerge=inputs=4[aout]",
                    "-map", "[aout]",
                    "-f", "s16le", "-acodec", "pcm_s16le", "pipe:1"
                ])
                res = subprocess.run(cmd, capture_output=True, timeout=10)
                if res.returncode != 0 or not res.stdout:
                    continue
                raw = res.stdout
                usable_len = (len(raw) // 8) * 8
                if usable_len <= 0:
                    continue
                samples = _array.array("h")
                samples.frombytes(raw[:usable_len])
                if sys.byteorder == "big":
                    samples.byteswap()
                c0 = samples[0::4]
                c1 = samples[1::4]
                c2 = samples[2::4]
                c3 = samples[3::4]
                n_frames = len(c0)
                if n_frames == 0:
                    continue
                total_frames += n_frames

                for ch_i, ch_arr in enumerate((c0, c1, c2, c3)):
                    ch_max = max(abs(min(ch_arr)), abs(max(ch_arr)))
                    if ch_max > max_amp[ch_i]:
                        max_amp[ch_i] = ch_max
                    sum_abs[ch_i] += sum(abs(v) for v in ch_arr)

                sum_diff_02 += sum(abs(a - b) for a, b in zip(c0, c2))
                sum_diff_13 += sum(abs(a - b) for a, b in zip(c1, c3))

            if total_frames == 0:
                return False, set(), ""

            pair12_silent = (max_amp[0] <= 2 and max_amp[1] <= 2)
            pair34_silent = (max_amp[2] <= 2 and max_amp[3] <= 2)

            if pair34_silent and not pair12_silent:
                return True, {idx2, idx3}, "CH3/4 digitally silent"
            if pair12_silent and not pair34_silent:
                return True, {idx0, idx1}, "CH1/2 digitally silent"
            if pair12_silent and pair34_silent:
                return True, {idx2, idx3}, "all 4 channels silent"

            mean_abs_0 = sum_abs[0] / total_frames
            mean_abs_1 = sum_abs[1] / total_frames
            mean_diff_02 = sum_diff_02 / total_frames
            mean_diff_13 = sum_diff_13 / total_frames

            same_02 = (mean_diff_02 <= 2.0) or (mean_abs_0 > 20.0 and (mean_diff_02 / mean_abs_0) < 0.005)
            same_13 = (mean_diff_13 <= 2.0) or (mean_abs_1 > 20.0 and (mean_diff_13 / mean_abs_1) < 0.005)

            if same_02 and same_13:
                return True, {idx2, idx3}, "CH3/4 duplicate of CH1/2"

            return False, set(), "distinct 4-ch audio"
        except Exception:
            return False, set(), ""

    def get_audio_args(self, filepath, probe_data=None, keep_pcm=False, drop_indices=None, audio_mode="Auto", out_ext=".mp4"):
        audio_mode = normalize_audio_choice(audio_mode)
        if audio_mode == "Remove Audio":
            return ["-an"]
        data = probe_data if (probe_data and probe_data.get("streams")) else self.probe_media_file(filepath)
        streams = [s for s in data.get("streams", []) if s.get("codec_type") == "audio"]
        if not hasattr(self, "_decodable_audio_codecs"):
            dec_set = None
            try:
                cres = subprocess.run([FFMPEG_BIN, "-hide_banner", "-codecs"], capture_output=True, text=True, timeout=5)
                if cres.returncode == 0 and cres.stdout:
                    parsed = set()
                    in_body = False
                    for cline in cres.stdout.splitlines():
                        sline = cline.strip()
                        if sline.startswith("-------"):
                            in_body = True
                            continue
                        if not in_body or len(sline) < 8:
                            continue
                        parts = sline.split(None, 2)
                        if len(parts) >= 2 and len(parts[0]) == 6 and parts[0][0] == "D" and parts[0][2] == "A":
                            parsed.add(parts[1].lower())
                    if parsed:
                        dec_set = parsed
            except Exception:
                pass
            self._decodable_audio_codecs = dec_set
        fmt_name = str(data.get("format", {}).get("format_name") or "").lower()
        is_bmff_src = any(k in fmt_name for k in ("mov", "mp4", "m4a", "3gp"))
        std_aac_layouts = {"mono", "stereo", "3.0", "4.0", "5.0", "5.0(side)", "5.1", "5.1(side)", "7.1"}
        args = []
        out_a_idx = 0
        for s in streams:
            s_idx = s.get("index")
            if s_idx is None:
                continue
            if drop_indices and s_idx in drop_indices:
                continue
            codec = str(s.get("codec_name") or "").strip().lower()
            codec_tag = str(s.get("codec_tag_string") or "").strip().lower()
            no_dec = (codec in ("", "none", "unknown")) or (self._decodable_audio_codecs is not None and codec not in self._decodable_audio_codecs) or (self._decodable_audio_codecs is None and codec in ("apac", "apple_apac"))
            if no_dec:
                self.append_log(f"ℹ️ [AUDIO] Skipping unsupported audio stream #{s_idx} ({codec_tag or codec or 'unknown'}) in '{os.path.basename(filepath)}'.\n")
                continue
            try: ch = int(s.get("channels") or 2)
            except: ch = 2
            ch_layout = str(s.get("channel_layout") or "").strip().lower()
            try: sr = int(s.get("sample_rate") or 48000)
            except: sr = 48000
            br = "512k" if ch >= 8 else ("448k" if ch >= 6 else ("256k" if ch >= 4 else ("192k" if ch >= 2 else "128k")))
            st_raw = s.get("start_time") or data.get("format", {}).get("start_time")
            is_zero_start = True if st_raw is None else False
            if st_raw is not None and str(st_raw).strip() not in ("", "N/A"):
                try:
                    # Allow up to ~85ms of standard audio priming delay
                    is_zero_start = (abs(float(st_raw)) < 0.085)
                except (ValueError, TypeError):
                    is_zero_start = False
            args.extend(["-map", f"0:{s_idx}"])
            if audio_mode == "LPCM (24-bit)":
                pcm_target = "pcm_s16le" if ("pcm" in codec and "16" in codec and "24" not in codec and "32" not in codec) else "pcm_s24le"
                args.extend([f"-c:a:{out_a_idx}", pcm_target])
            elif audio_mode == "Copy (Original)":
                if out_ext == ".mp4" and ("pcm" in codec or codec in ("wav", "aiff")):
                    self.append_log(f"ℹ️ [AUDIO] Source PCM stream #{s_idx} is incompatible with MP4 container in '{os.path.basename(filepath)}'. Compressing to AAC.\n")
                    needs_downmix = (ch > 8) or (ch > 2 and ch_layout not in std_aac_layouts)
                    args.extend([f"-c:a:{out_a_idx}", "aac"])
                    if needs_downmix:
                        args.extend([f"-ac:a:{out_a_idx}", "2", f"-b:a:{out_a_idx}", "256k"])
                    else:
                        args.extend([f"-b:a:{out_a_idx}", br])
                    if sr > 96000 or sr < 8000:
                        args.extend([f"-ar:a:{out_a_idx}", "48000"])
                else:
                    args.extend([f"-c:a:{out_a_idx}", "copy"])
            elif keep_pcm and ("pcm" in codec or codec in ("wav", "aiff")):
                pcm_target = "pcm_s16le" if ("16" in codec and "24" not in codec and "32" not in codec) else "pcm_s24le"
                args.extend([f"-c:a:{out_a_idx}", pcm_target])
            elif codec == "aac" and is_zero_start and is_bmff_src:
                args.extend([f"-c:a:{out_a_idx}", "copy"])
            else:
                needs_downmix = (ch > 8) or (ch > 2 and ch_layout not in std_aac_layouts)
                args.extend([f"-c:a:{out_a_idx}", "aac"])
                if needs_downmix:
                    args.extend([f"-ac:a:{out_a_idx}", "2", f"-b:a:{out_a_idx}", "256k"])
                else:
                    args.extend([f"-b:a:{out_a_idx}", br])
                if sr > 96000 or sr < 8000:
                    args.extend([f"-ar:a:{out_a_idx}", "48000"])
            stags = s.get("tags", {}) or {}
            if "language" in stags:
                args.extend([f"-metadata:s:a:{out_a_idx}", f"language={stags['language']}"])
            if "title" in stags:
                args.extend([f"-metadata:s:a:{out_a_idx}", f"title={stags['title']}"])
            out_a_idx += 1
        if not args:
            args = ["-an"] if streams else ["-map", "0:a?", "-c:a", "copy"]
        return args

    def get_subtitle_args(self, filepath, probe_data=None):
        data = probe_data if probe_data is not None else self.probe_media_file(filepath)
        streams = [s for s in data.get("streams", []) if s.get("codec_type") == "subtitle"]
        args = []
        sub_out_idx = 0
        for s in streams:
            codec = s.get("codec_name", "").lower()
            s_idx = s.get("index")
            tags = s.get("tags", {}) or {}
            handler = str(tags.get("handler_name", "")).lower()
            if any(k in handler for k in ("telemetry", "gps", "data", "gpmd", "djmd")): continue
            if codec in ("mov_text", "subrip", "srt", "text", "webvtt") and s_idx is not None:
                args.extend(["-map", f"0:{s_idx}", f"-c:s:{sub_out_idx}", "mov_text", "-strict", "-2", f"-metadata:s:s:{sub_out_idx}", "handler_name=Subtitle"])
                sub_out_idx += 1
            elif codec in ("ass", "ssa", "hdmv_pgs_subtitle"):
                self.append_log(f"ℹ️ [INFO] Stylized/bitmap subtitle stream #{s_idx} ({codec}) dropped (incompatible with MP4 container).\n")
        return args

    def get_color_and_hdr_metadata(self, filepath, probe_data=None):
        range_ff, range_x265, c_space, c_prim, c_trc, master_display_str, cll_str = "tv", "limited", None, None, None, None, None
        data = probe_data if probe_data is not None else self.probe_media_file(filepath)
        streams = data.get("streams", [])
        v_stream = next((s for s in streams if s.get("codec_type") == "video" and (s.get("disposition", {}) or {}).get("attached_pic") != 1), None)
        if v_stream:
            raw_range = v_stream.get("color_range", "")
            range_ff, range_x265 = ("full", "full") if raw_range in ["pc", "full", "jpeg"] else ("tv", "limited")

            def sanitize_col(val):
                return None if (not val or str(val).strip().lower() in ("unknown", "unspecified", "reserved")) else str(val).strip()

            c_space = sanitize_col(v_stream.get("color_space"))
            if c_space in ("bt2020_ncl", "bt2020"): c_space = "bt2020nc"
            c_prim = sanitize_col(v_stream.get("color_primaries"))
            c_trc = sanitize_col(v_stream.get("color_transfer"))

            side_data_list = list(v_stream.get("side_data_list", []))

            for sd in side_data_list:
                sd_type = sd.get("side_data_type", "")
                if "Mastering display" in sd_type and not master_display_str:
                    def parse_coord(k):
                        val = sd.get(k)
                        if val is None: return None
                        val_str = str(val).strip()
                        try:
                            f_val = float(val_str.split("/")[0]) / float(val_str.split("/")[1]) if "/" in val_str else float(val_str)
                            return int(round(f_val)) if f_val > 1.0 else int(round(f_val * 50000))
                        except: return None

                    def parse_lum(k, mult=10000):
                        val = sd.get(k)
                        if val is None: return None
                        val_str = str(val).strip()
                        try:
                            f_val = float(val_str.split("/")[0]) / float(val_str.split("/")[1]) if "/" in val_str else float(val_str)
                            return int(round(f_val)) if f_val >= 100000 else int(round(f_val * mult))
                        except: return None

                    try:
                        rx, ry = parse_coord("red_x"), parse_coord("red_y")
                        gx, gy = parse_coord("green_x"), parse_coord("green_y")
                        bx, by = parse_coord("blue_x"), parse_coord("blue_y")
                        wpx, wpy = parse_coord("white_point_x"), parse_coord("white_point_y")
                        min_l, max_l = parse_lum("min_luminance"), parse_lum("max_luminance")
                        if all(v is not None for v in [gx, gy, bx, by, rx, ry, wpx, wpy, max_l, min_l]):
                            master_display_str = f"G({gx},{gy})B({bx},{by})R({rx},{ry})WP({wpx},{wpy})L({max_l},{min_l})"
                    except Exception: pass
                elif "Content light level" in sd_type and not cll_str:
                    try:
                        max_cll = int(float(sd.get("max_content") or 0))
                        max_fall = int(float(sd.get("max_average") or 0))
                        if max_cll > 0 or max_fall > 0: cll_str = f"{max_cll},{max_fall}"
                    except Exception: pass
        return range_ff, range_x265, c_space, c_prim, c_trc, master_display_str, cll_str

    def get_item_res_weight(self, item):
        if not item:
            return 1, False
        if "res_weight" in item:
            return item["res_weight"], item.get("is_8k", False)
        try:
            probe = self.get_probe_data(item)
            v_info = self.get_video_stream_info(item["path"], probe_data=probe)
            item["video_info"] = v_info
            _, _, w, h, _, _ = v_info
            w, h = (w or 0), (h or 0)
            pixels = w * h
            is_8k = (pixels >= 25_000_000) or (w >= 7000) or (h >= 4000)
            is_4k = (pixels >= 7_000_000) or (w >= 3500) or (h >= 2000)
            is_1440p = (pixels >= 3_000_000) or (w >= 2400) or (h >= 1300)
            if is_8k:
                weight = 4
            elif is_4k:
                weight = 2
            elif is_1440p:
                weight = 1
            else:
                weight = 1
            item["res_weight"] = weight
            item["is_8k"] = is_8k
            return weight, is_8k
        except Exception:
            item["res_weight"] = 1
            item["is_8k"] = False
            return 1, False

    def _batch_dispatcher(self):
        caffeinate_proc = None
        if shutil.which("caffeinate"):
            try: caffeinate_proc = subprocess.Popen(["caffeinate", "-dis", "-w", str(os.getpid())])
            except Exception: pass
        try:
            with self.queue_lock:
                if getattr(self, "_batch_start_time", None) is None:
                    self._batch_start_time = time.monotonic()
                    self._batch_orig_bytes = 0
                    self._batch_new_bytes = 0
                    self._batch_completed_count = 0
                    self._last_batch_summary = None
            while True:
                if self.is_paused or self.is_idle_paused:
                    with self.process_lock:
                        with self.queue_lock:
                            has_unfinished = any(q["status"] in ("queued", "encoding", "suspended") for q in self.queue_items)
                            has_active = bool(self.active_processes) or bool(self.running_ids) or bool(self.suspended_ids)
                            is_scanning = getattr(self, "active_scans", 0) > 0
                            if not has_unfinished and not has_active and not is_scanning:
                                self.is_paused = False
                                self.is_idle_paused = False
                                self.is_running = False
                                self.dispatcher_alive = False
                                break
                    time.sleep(0.3)
                    continue

                # Settle hardware media engine after cancellation / kill events
                hw_cooldown = max(0.0, 1.0 - (time.time() - getattr(self, "_last_hw_release_time", 0.0)))
                if hw_cooldown > 0:
                    time.sleep(min(0.1, hw_cooldown))
                    continue

                # Hold off dispatching new encodes while any job is retrying
                if self.retrying_ids:
                    time.sleep(0.3)
                    continue

                max_jobs = 1 if getattr(self, "concurrency_mode", "Balanced") == "Sequential" else self.get_concurrency_budget(encoder="AppleMediaEngine")["max_jobs"]

                with self.process_lock:
                    current_units, current_8k = self.rebalance_concurrency()

                # 3. Launch next queued jobs if resolution budget permits (hold if any job is retrying)
                now_t = time.time()
                stagger = 0.8 if current_8k > 0 else 0.2
                can_launch = (len(self.running_ids) < max_jobs)
                if can_launch and not self.retrying_ids and not self.suspended_ids and (now_t - getattr(self, "_last_launch_time", 0.0)) >= stagger:
                    # Pre-probe queued candidates outside locks so ffprobe doesn't freeze the GUI
                    probe_count = 0
                    while probe_count < 5:
                        cand_probe = None
                        with self.queue_lock:
                            for q in self.queue_items:
                                if q["status"] == "queued" and "res_weight" not in q:
                                    cand_probe = q
                                    break
                        if not cand_probe:
                            break
                        self.get_item_res_weight(cand_probe)
                        probe_count += 1
                        w, is8 = cand_probe.get("res_weight", 1), cand_probe.get("is_8k", False)
                        q_enc = cand_probe.get("settings", {}).get("encoder", "AppleMediaEngine")
                        with self.process_lock:
                            with self.queue_lock:
                                fits = self._pool_fits(self._get_running_pool_stats(), w=w, is8=is8, enc=q_enc)
                        if fits:
                            break

                    with self.process_lock:
                        with self.queue_lock:
                            stats = self._get_running_pool_stats()
                            next_cand = None
                            for q in self.queue_items:
                                if q["status"] == "queued":
                                    if "res_weight" not in q:
                                        break
                                    w, is8 = q["res_weight"], q.get("is_8k", False)
                                    q_enc = q.get("settings", {}).get("encoder", "AppleMediaEngine")
                                    if self._pool_fits(stats, w=w, is8=is8, enc=q_enc):
                                        next_cand = q
                                        cand_w, cand_is8 = w, is8
                                        break
                            if next_cand:
                                next_cand["status"] = "encoding"
                                item_id = next_cand["id"]
                                current_units += cand_w
                                if cand_is8:
                                    current_8k += 1

                        if next_cand:
                            self.running_ids.add(item_id)
                            self._last_launch_time = time.time()
                            self.worker_threads = [t for t in self.worker_threads if t.is_alive()]
                            t = threading.Thread(target=self._encode_single_file, args=(next_cand,), daemon=True)
                            self.worker_threads.append(t)
                            t.start()

                with self.process_lock:
                    with self.queue_lock:
                        has_unfinished = any(q["status"] in ("queued", "encoding", "suspended") for q in self.queue_items)
                        has_active = bool(self.active_processes) or bool(self.running_ids) or bool(self.suspended_ids)
                        is_scanning = getattr(self, "active_scans", 0) > 0
                        if not has_unfinished and not has_active and not is_scanning:
                            if not any(q["status"] == "queued" for q in self.queue_items):
                                if getattr(self, "_batch_completed_count", 0) > 0 and getattr(self, "_batch_start_time", None) is not None:
                                    elapsed = max(0.0, time.monotonic() - self._batch_start_time)
                                    dur_s = format_time_duration(elapsed, force_hours=(elapsed >= 3600))
                                    orig_b, new_b, comp_cnt = self._batch_orig_bytes, self._batch_new_bytes, self._batch_completed_count
                                    if orig_b > 0 and new_b > 0:
                                        saved_b = orig_b - new_b
                                        saved_pct = (saved_b / float(orig_b)) * 100.0
                                        sign_c = "-" if saved_b >= 0 else "+"
                                        word = "saved" if saved_b >= 0 else "added"
                                        saved_s = f"{format_bytes(abs(saved_b))} {word} ({sign_c}{abs(saved_pct):.1f}%)"
                                        self._last_batch_summary = f"{dur_s} • {saved_s}"
                                        self.append_log(f"✔ [BATCH COMPLETE] {comp_cnt} file{'s' if comp_cnt != 1 else ''} in {dur_s}  •  {format_bytes(orig_b)} → {format_bytes(new_b)} ({saved_s})\n")
                                    else:
                                        self._last_batch_summary = f"{dur_s}"
                                        self.append_log(f"✔ [BATCH COMPLETE] {comp_cnt} file{'s' if comp_cnt != 1 else ''} in {dur_s}\n")
                                self._batch_start_time = None
                                rotate_log_file()
                                if os.path.exists(SOUND_CHIME):
                                    try: subprocess.Popen(["afplay", SOUND_CHIME])
                                    except Exception: pass
                                self.is_running = False
                                self.dispatcher_alive = False
                                break
                time.sleep(0.35 if len(self.running_ids) >= max_jobs else 0.1)
        except Exception:
            self._dispatcher_crash_count = getattr(self, "_dispatcher_crash_count", 0) + 1
            self.append_log(f"✖ [DISPATCHER CRASH ({self._dispatcher_crash_count}/3)] {traceback.format_exc()}\n")
        finally:
            if caffeinate_proc and caffeinate_proc.poll() is None:
                try: caffeinate_proc.terminate()
                except Exception: pass
            respawn_needed = False
            respawn_delay = 0.0
            with self.process_lock:
                with self.queue_lock:
                    is_scanning = getattr(self, "active_scans", 0) > 0
                    has_queued = any(q["status"] == "queued" for q in self.queue_items)
                    crashes = getattr(self, "_dispatcher_crash_count", 0)
                    auto_start = getattr(self, "auto_start", False)
                    should_respawn = not self.cancel_requested and (
                        (has_queued and auto_start) or
                        (is_scanning and auto_start) or
                        (crashes > 0 and (has_queued or is_scanning))
                    )
                    if crashes >= 3:
                        self.is_paused = False
                        self.is_idle_paused = False
                        self._batch_start_time = None
                        self.is_running = False
                        self.dispatcher_alive = False
                        self.cancel_requested = False
                        self.set_app_state("idle")
                        self.ui_queue.put(("refresh_stats", None))
                        self.append_log("🛑 [DISPATCHER HALTED] Dispatcher stopped after 3 consecutive crashes. Please check logs or settings.\n")
                        self.root.after(0, lambda: messagebox.showerror("Dispatcher Error", "Dispatcher halted after 3 consecutive crashes.\nCheck the Live Console for details."))
                    elif should_respawn:
                        if crashes > 0:
                            respawn_delay = 1.0
                        self.is_running = True
                        self.dispatcher_alive = True
                        self.set_app_state("encoding")
                        respawn_needed = True
                    else:
                        self.is_paused = False
                        self.is_idle_paused = False
                        self._batch_start_time = None
                        self.is_running = False
                        self.dispatcher_alive = False
                        self.cancel_requested = False
                        self.set_app_state("idle")
                        self.ui_queue.put(("refresh_stats", None))
            if respawn_needed:
                if respawn_delay > 0:
                    time.sleep(respawn_delay)
                threading.Thread(target=self._batch_dispatcher, daemon=True).start()

    def _encode_single_file(self, current_item):
        f = current_item["path"]
        item_id = current_item["id"]
        base_name = current_item["filename"]
        display_name = current_item.get("display_name", base_name)
        rel_dir = current_item.get("rel_dir", "")
        proc, lock_file, out_file, temp_out_file = None, None, None, None
        matte_lock_file, matte_out_file, temp_matte_out_file = None, None, None
        exit_code = 1
        is_cancelled = False

        try:
            with self.process_lock:
                if item_id in self.cancelled_ids or self.cancel_requested:
                    with self.queue_lock: current_item["status"] = "cancelled"
                    self.update_item_status_ui(item_id, "cancelled", refresh_stats=True)
                    return

            settings = current_item.get("settings", {})
            dest_dir = settings.get("dest_dir", os.path.expanduser("~/Desktop"))
            codec_choice = settings.get("codec", "HEVC (H.265)")
            is_h264 = ("H.264" in codec_choice)
            encoder_choice = settings.get("encoder", "AppleMediaEngine")
            chroma_choice = settings.get("chroma", "10-Bit 4:2:2")
            res_choice = settings.get("resolution", "Original")
            fps_choice = settings.get("framerate", "Original")
            q_val = settings.get("quality", 69)
            speed_preset = settings.get("speed", "fast")
            is_videotoolbox = encoder_choice == "AppleMediaEngine"

            probe = self.get_probe_data(current_item)
            if not probe or not probe.get("streams"):
                self.append_log(f"⚠️ [WARNING] Metadata probe empty or timed out for '{display_name}'. Re-probing with extended timeout...\n")
                probe = self.probe_media_file(f, timeout=25)
                if probe and probe.get("streams"):
                    current_item["probe_data"] = probe
            if not probe or not probe.get("streams"):
                raise RuntimeError(f"FFprobe could not read media streams from '{display_name}'.")
            if "video_info" in current_item and current_item["video_info"][2] > 0:
                duration, fps, width, height, timecode, pix_fmt_in = current_item["video_info"]
            else:
                duration, fps, width, height, timecode, pix_fmt_in = self.get_video_stream_info(f, probe_data=probe)
                current_item["video_info"] = (duration, fps, width, height, timecode, pix_fmt_in)

            rot_deg = 0
            v_rot_s = next((s for s in probe.get("streams", []) if s.get("codec_type") == "video" and (s.get("disposition", {}) or {}).get("attached_pic") != 1), None)
            if v_rot_s:
                try:
                    raw_r = v_rot_s.get("tags", {}).get("rotate")
                    if raw_r is not None:
                        rot_deg = int(round(float(raw_r)))
                    else:
                        for sd in v_rot_s.get("side_data_list", []):
                            if "rotation" in sd:
                                rot_deg = int(round(float(sd["rotation"])))
                                break
                except (ValueError, TypeError):
                    rot_deg = 0
            is_rotated_90 = (abs(rot_deg) % 180 == 90)
            disp_w, disp_h = (height, width) if is_rotated_90 else (width, height)

            target_w, target_h = None, None
            max_w, max_h = None, None
            if "4K DCI" in res_choice or "4096" in res_choice:
                max_w, max_h = (2160, 4096) if disp_h > disp_w else (4096, 2160)
            elif "4K" in res_choice or "2160" in res_choice:
                max_w, max_h = (2160, 3840) if disp_h > disp_w else (3840, 2160)
            elif "1080" in res_choice:
                max_w, max_h = (1080, 1920) if disp_h > disp_w else (1920, 1080)
            elif "720" in res_choice:
                max_w, max_h = (720, 1280) if disp_h > disp_w else (1280, 720)

            if max_w and max_h and disp_w > 0 and disp_h > 0:
                if disp_w > max_w or disp_h > max_h:
                    scale_f = min(max_w / float(disp_w), max_h / float(disp_h))
                    target_w = int(round(disp_w * scale_f / 2.0)) * 2
                    target_h = int(round(disp_h * scale_f / 2.0)) * 2

            has_alpha = any(a in pix_fmt_in for a in ("yuva", "rgba", "bgra", "argb", "abgr", "gbrpa", "gbrap", "ya8", "ya16"))
            preset_name = settings.get("preset", "")
            want_alpha_split = (preset_name == "Alpha Split (Fill + Matte)") or bool(settings.get("alpha_split", False))
            is_alpha_split = has_alpha and want_alpha_split
            if want_alpha_split and not has_alpha:
                self.append_log(f"ℹ️ [ALPHA SPLIT] No alpha channel found in '{display_name}'. Encoding as standard single file.\n")
            if is_alpha_split and is_h264:
                self.append_log(f"ℹ️ [ALPHA SPLIT] Routing '{display_name}' to 10-bit HEVC for Fill + Matte split.\n")
                is_h264 = False
                codec_choice = "HEVC (H.265)"

            if has_alpha and not is_alpha_split and (not is_videotoolbox or is_h264):
                self.append_log(f"⚠️ [NOTICE] Alpha channel (transparency) detected in '{display_name}'. CPU / H.264 encoders do not support alpha transparency; automatically routing to AppleMediaEngine (hevc_videotoolbox) to preserve alpha.\n")
                is_videotoolbox = True
                is_h264 = False
                codec_choice = "HEVC (H.265)"
                encoder_choice = "AppleMediaEngine"
                q_val = getattr(self, "last_vt_quality", 69)

            eff_w = target_w or disp_w
            eff_h = target_h or disp_h
            if not has_alpha and is_videotoolbox and eff_w > 0 and eff_h > 0:
                if is_h264 and (eff_w > 4096 or eff_h > 4096):
                    self.append_log(f"ℹ️ [NOTICE] Resolution ({eff_w}x{eff_h}) exceeds H.264 hardware limit (4096px) for '{display_name}'. Routing to CPU (libx264).\n")
                    is_videotoolbox = False
                    encoder_choice = "CPU"
                elif eff_w < 128 or eff_h < 128:
                    self.append_log(f"ℹ️ [NOTICE] Resolution ({eff_w}x{eff_h}) below VideoToolbox minimum for '{display_name}'. Routing to CPU encoder.\n")
                    is_videotoolbox = False
                    encoder_choice = "CPU"

            saved_enc = settings.get("quality_encoder", settings.get("encoder", "AppleMediaEngine"))
            raw_q = int(settings.get("quality", 69 if is_videotoolbox else 18))

            if is_videotoolbox:
                if saved_enc == "CPU":
                    q_val = crf_to_vt(raw_q)
                else:
                    q_val = max(1, min(100, int(raw_q)))
            else:
                if saved_enc == "AppleMediaEngine":
                    q_val = vt_to_crf(raw_q)
                else:
                    q_val = max(0, min(51, int(raw_q)))

            if is_videotoolbox:
                if is_h264: codec_name, profile_str, pix_fmt_str = "h264_videotoolbox", "high", "nv12"
                else:
                    codec_name = "hevc_videotoolbox"
                    if has_alpha and not is_alpha_split: profile_str, pix_fmt_str = None, "bgra"
                    elif "4:2:2" in chroma_choice and check_vt_422_support(): profile_str, pix_fmt_str = "main42210", "p210le"
                    elif "10-Bit" in chroma_choice: profile_str, pix_fmt_str = "main10", "p010le"
                    else: profile_str, pix_fmt_str = "main", "nv12"
            else:
                if is_h264:
                    codec_name = "libx264"
                    if has_alpha:
                        self.append_log(f"⚠️ [WARNING] libx264 cannot encode alpha channel for '{display_name}'. Alpha will be stripped to black.\n")
                    profile_str, pix_fmt_str = "high", "yuv420p"
                else:
                    codec_name = "libx265"
                    if has_alpha and not is_alpha_split:
                        self.append_log(f"⚠️ [WARNING] libx265 cannot encode alpha channel for '{display_name}'. Alpha will be stripped to black.\n")
                    if "4:2:2" in chroma_choice: profile_str, pix_fmt_str = "main422-10", "yuv422p10le"
                    elif "10-Bit" in chroma_choice: profile_str, pix_fmt_str = "main10", "yuv420p10le"
                    else: profile_str, pix_fmt_str = "main", "yuv420p"

            has_pcm_audio = any("pcm" in str(s.get("codec_name", "")).lower() or str(s.get("codec_name", "")).lower() in ("wav", "aiff") for s in probe.get("streams", []) if s.get("codec_type") == "audio")
            has_any_audio = any(s.get("codec_type") == "audio" for s in probe.get("streams", []))
            preset_name = settings.get("preset", "")
            container_mode = str(settings.get("container", "Auto")).strip().upper()
            audio_mode = normalize_audio_choice(settings.get("audio", "Auto"))
            drop_audio_indices = set()

            if audio_mode == "Remove Audio":
                keep_lpcm = False
                if container_mode == "MOV" or (has_alpha and not is_h264):
                    if container_mode == "MP4" and has_alpha and not is_h264:
                        self.append_log(f"ℹ️ [CONTAINER] Alpha channel transparency detected in '{display_name}'. Retaining .mov container to preserve alpha.\n")
                    out_ext = ".mov"
                else:
                    out_ext = ".mp4"
            elif audio_mode == "LPCM (24-bit)":
                keep_lpcm = has_any_audio
                if container_mode == "MP4" and has_any_audio:
                    self.append_log(f"ℹ️ [CONTAINER] LPCM (24-bit) audio requires .mov container for '{display_name}'. Using .mov.\n")
                out_ext = ".mov" if (has_any_audio or container_mode == "MOV" or (has_alpha and not is_h264)) else ".mp4"
            elif audio_mode == "Copy (Original)":
                keep_lpcm = False
                if container_mode == "MP4":
                    if has_alpha and not is_h264:
                        self.append_log(f"ℹ️ [CONTAINER] Alpha channel transparency detected in '{display_name}'. Retaining .mov container to preserve alpha.\n")
                        out_ext = ".mov"
                    else:
                        out_ext = ".mp4"
                elif container_mode == "MOV":
                    out_ext = ".mov"
                else:
                    out_ext = ".mov" if ((has_alpha and not is_h264) or has_pcm_audio) else ".mp4"
            elif audio_mode == "AAC":
                keep_lpcm = False
                if container_mode == "MOV" or (has_alpha and not is_h264):
                    if container_mode == "MP4" and has_alpha and not is_h264:
                        self.append_log(f"ℹ️ [CONTAINER] Alpha channel transparency detected in '{display_name}'. Retaining .mov container to preserve alpha.\n")
                    out_ext = ".mov"
                else:
                    out_ext = ".mp4"
            else:
                if container_mode == "MP4":
                    if has_alpha and not is_h264:
                        self.append_log(f"ℹ️ [CONTAINER] Alpha channel transparency detected in '{display_name}'. Retaining .mov container to preserve alpha.\n")
                        out_ext = ".mov"
                        keep_lpcm = False
                    else:
                        out_ext = ".mp4"
                        keep_lpcm = False
                elif container_mode == "MOV":
                    out_ext = ".mov"
                    keep_lpcm = has_pcm_audio
                else:
                    # Auto (Smart) mode:
                    # Retains MOV with uncompressed 24-bit PCM for Log/Master workflows when 4-ch audio is distinct,
                    # or drops duplicate/silent backup channels and compresses to AAC (.mp4) on B-roll.
                    is_master_wf = (preset_name == "Log Footage") or ("4:2:2" in chroma_choice)
                    if has_alpha and not is_h264:
                        out_ext = ".mov"
                        keep_lpcm = False
                    elif has_pcm_audio and is_master_wf:
                        is_dup, drop_audio_indices, dedup_reason = self.analyze_pcm_audio_tracks(f, probe_data=probe, duration=duration)
                        if is_dup:
                            out_ext = ".mp4"
                            keep_lpcm = False
                            self.append_log(f"ℹ️ [AUDIO-DEDUP] {dedup_reason} in '{display_name}'. Dropping duplicate/silent tracks and compressing to AAC (.mp4).\n")
                        else:
                            out_ext = ".mov"
                            keep_lpcm = True
                            if dedup_reason:
                                self.append_log(f"ℹ️ [AUDIO-MASTER] Distinct 4-ch audio detected in '{display_name}'. Preserving 24-bit LPCM (.mov).\n")
                    else:
                        out_ext = ".mp4"
                        keep_lpcm = False
            folder_info = current_item.get("folder_info")
            if folder_info:
                with RESERVED_PATHS_LOCK:
                    safe_top = folder_info["resolved"].get(dest_dir)
                    if not safe_top:
                        safe_top = get_safe_output_folder(folder_info["source_root"], dest_dir)
                        folder_info["resolved"][dest_dir] = safe_top
                sub_rel = current_item.get("sub_rel", "")
                rel_dir = safe_top if not sub_rel else os.path.join(safe_top, sub_rel)
            settings_tag = get_settings_filename_tag(settings) if settings.get("tag_settings", False) else ""
            should_replace = bool(current_item.get("replace_corrupt") or (folder_info and folder_info.get("resumed")))
            if is_alpha_split:
                out_file, lock_file = generate_safe_output_path(f, dest_dir, rel_dir=rel_dir, ext=f"_Fill{out_ext}", suffix=settings_tag, replace_corrupt=should_replace)
                matte_out_file, matte_lock_file = generate_safe_output_path(f, dest_dir, rel_dir=rel_dir, ext=f"_Matte{out_ext}", suffix=settings_tag, replace_corrupt=should_replace)
                temp_out_file = os.path.join(os.path.dirname(out_file), f".partial_{os.path.basename(out_file)}")
                temp_matte_out_file = os.path.join(os.path.dirname(matte_out_file), f".partial_{os.path.basename(matte_out_file)}")
                with self.process_lock:
                    self.active_output_files[item_id] = (temp_out_file, lock_file)
                    self.active_output_files[f"{item_id}_matte"] = (temp_matte_out_file, matte_lock_file)
            else:
                out_file, lock_file = generate_safe_output_path(f, dest_dir, rel_dir=rel_dir, ext=out_ext, suffix=settings_tag, replace_corrupt=should_replace)
                temp_out_file = os.path.join(os.path.dirname(out_file), f".partial_{os.path.basename(out_file)}")
                with self.process_lock:
                    self.active_output_files[item_id] = (temp_out_file, lock_file)

            audio_args = self.get_audio_args(f, probe_data=probe, keep_pcm=keep_lpcm, drop_indices=drop_audio_indices, audio_mode=audio_mode, out_ext=out_ext)
            if not audio_args:
                audio_args = ["-map", "0:a?", "-c:a", "copy"]
            subtitle_args = self.get_subtitle_args(f, probe_data=probe)

            range_ff, range_x265, color_space, color_prim, color_trc, master_display_str, cll_str = self.get_color_and_hdr_metadata(f, probe_data=probe)
            v_s0_probe = next((s for s in probe.get("streams", []) if s.get("codec_type") == "video" and (s.get("disposition", {}) or {}).get("attached_pic") != 1), None)
            v_codec_in = str(v_s0_probe.get("codec_name", "")).lower() if v_s0_probe else ""
            is_nle_master = any(k in v_codec_in for k in ("prores", "dnxhd", "dnxhr"))
            preset_name = settings.get("preset", "")
            is_log_workflow = (preset_name == "Log Footage") or (preset_name == "Custom" and "10-Bit" in str(chroma_choice)) or ("log" in str(preset_name).lower())
            if not is_nle_master and is_log_workflow and range_ff != "tv":
                range_ff, range_x265 = ("full", "full")
            is_pq = color_trc in ("smpte2084", "pq")
            is_hlg = color_trc in ("arib-std-b67", "hlg", "arib_std_b67")
            is_bt2020 = color_prim in ("bt2020", "bt2020-10", "bt2020-12", "bt2020_10", "bt2020_12")
            is_p3 = str(color_prim).lower() in ("smpte431", "smpte432", "dci-p3", "dci_p3", "p3", "display-p3", "display_p3")
            wide_or_hdr = (is_pq or is_hlg) or is_bt2020 or bool(master_display_str or cll_str)
            if not wide_or_hdr and not is_log_workflow and range_ff != "full":
                range_ff, range_x265 = ("tv", "limited")

            is_sd = (width < 1280 and height < 720 and width > 0 and height > 0)
            default_matrix = "smpte170m" if is_sd else "bt709"
            default_num = 6 if is_sd else 1

            c_prim_num = PRIMARIES_MAP.get(str(color_prim).lower()) or (9 if wide_or_hdr else default_num)
            c_trc_num = TRANSFER_MAP.get(str(color_trc).lower()) or (16 if is_pq else (18 if is_hlg else default_num))
            c_matrix_num = MATRIX_MAP.get(str(color_space).lower()) or (9 if wide_or_hdr else default_num)
            ff_prim = FFMPEG_CANONICAL_PRIMARIES.get(str(color_prim).lower(), "bt2020" if wide_or_hdr else default_matrix) if color_prim else ("bt2020" if wide_or_hdr else default_matrix)
            ff_trc = FFMPEG_CANONICAL_TRC.get(str(color_trc).lower(), "smpte2084" if is_pq else ("arib-std-b67" if is_hlg else default_matrix)) if color_trc else ("smpte2084" if is_pq else ("arib-std-b67" if is_hlg else default_matrix))
            ff_space = FFMPEG_CANONICAL_SPACE.get(str(color_space).lower(), "bt2020nc" if wide_or_hdr else default_matrix) if color_space else ("bt2020nc" if wide_or_hdr else default_matrix)

            if not wide_or_hdr and not is_p3 and not is_sd:
                ff_prim = "bt709"
                ff_trc = "bt709"
                ff_space = "bt709"
                c_prim_num = 1
                c_trc_num = 1
                c_matrix_num = 1

            range_num = 1 if range_ff == "full" else 0

            vf_filters = []
            if not has_alpha and (width > 0 and height > 0):
                sp_pre = [f"range={range_ff}"]
                if ff_prim: sp_pre.append(f"color_primaries={ff_prim}")
                if ff_trc: sp_pre.append(f"color_trc={ff_trc}")
                if ff_space: sp_pre.append(f"colorspace={ff_space}")
                vf_filters.append(f"setparams={':'.join(sp_pre)}")

            field_order = str(v_s0_probe.get("field_order") or "").strip().lower() if v_s0_probe else ""
            is_interlaced = field_order in ("tt", "bb", "tb", "bt")
            if is_interlaced and not has_alpha and width > 0 and height > 0:
                vf_filters.append("bwdif=mode=0:parity=-1:deint=1")
                self.append_log(f"ℹ️ [DEINTERLACE] Interlaced source ({field_order}) detected for '{display_name}'. Applying bwdif deinterlacing.\n")

            if target_w and target_h and (target_w != disp_w or target_h != disp_h):
                vf_filters.append(f"scale={target_w}:{target_h}:flags=lanczos+accurate_rnd+full_chroma_int")
            elif disp_w % 2 != 0 or disp_h % 2 != 0:
                vf_filters.append("scale=trunc(iw/2)*2:trunc(ih/2)*2:flags=bicubic")

            # Emulate Apple AVAssetExportSession: auto-pad video tail to audio duration & conform low/VFR framerates
            has_vid = (width > 0 and height > 0)
            v_stream_dur = 0.0
            if v_s0_probe:
                try: v_stream_dur = float(v_s0_probe.get("duration", 0) or 0)
                except (ValueError, TypeError): v_stream_dur = 0.0
                if v_stream_dur <= 0 and "tags" in v_s0_probe:
                    v_tags_d = {str(k).lower(): v for k, v in v_s0_probe["tags"].items()}
                    d_tag = v_tags_d.get("duration") or v_tags_d.get("duration-eng")
                    if d_tag:
                        try:
                            if ":" in str(d_tag):
                                dp = str(d_tag).split(":")
                                v_stream_dur = float(dp[0]) * 3600 + float(dp[1]) * 60 + float(dp[2])
                            else:
                                v_stream_dur = float(d_tag)
                        except Exception: pass
                if v_stream_dur <= 0 and fps > 0:
                    try:
                        nb_f = int(v_s0_probe.get("nb_frames") or 0)
                        if nb_f > 0: v_stream_dur = nb_f / float(fps)
                    except Exception: pass

            # Framerate conforming & target FPS logic (placed before denoise so dropped frames are not denoised)
            orig_fps = fps
            is_vfr = bool(v_s0_probe and "vfr" in get_frame_rate_mode(v_s0_probe).lower())
            is_low = (fps < 23.976)
            is_vfr_or_low = is_vfr or is_low

            # Precise NTSC rate matching (0.03 tolerance cleanly isolates 59.94 from 60.00)
            is_ntsc_2997 = abs(fps - 29.97) < 0.03 or abs(fps - (30000.0 / 1001.0)) < 0.01
            is_ntsc_5994 = abs(fps - 59.94) < 0.03 or abs(fps - (60000.0 / 1001.0)) < 0.01
            is_ntsc_2398 = abs(fps - 23.976) < 0.03 or abs(fps - (24000.0 / 1001.0)) < 0.01

            chosen_fps_val = None
            if fps_choice and fps_choice != "Original":
                try: chosen_fps_val = float(fps_choice.replace("fps", "").strip())
                except ValueError: chosen_fps_val = None

            target_fps = None
            if chosen_fps_val:
                if abs(chosen_fps_val - 29.97) < 0.01:
                    if fps >= 28.0 or is_vfr or is_low:
                        target_fps = 29.97
                elif abs(chosen_fps_val - 59.94) < 0.01:
                    if fps >= 58.0 or (is_vfr and fps >= 50.0):
                        target_fps = 59.94
                elif abs(chosen_fps_val - 23.976) < 0.01:
                    if fps >= 23.9 or is_vfr or is_low:
                        target_fps = 23.976
                elif abs(chosen_fps_val - 30.0) < 0.1:
                    # Target 30 fps: only downsample videos 30 or over, never turn 29.97 into 30.0
                    if is_ntsc_2997:
                        # Video is already 29.97: keep 29.97 (conform to CFR if VFR)
                        if is_vfr:
                            target_fps = 29.97
                    elif fps >= 29.98:
                        if is_ntsc_5994:
                            target_fps = 29.97
                        else:
                            target_fps = 30.0
                    elif is_vfr or is_low:
                        target_fps = 29.97 if (is_low or is_ntsc_2398) else (30.0 if is_vfr else fps)
                elif chosen_fps_val < fps:
                    # Generic downsampling (e.g. 60 -> 24, 60 -> 25)
                    if abs(chosen_fps_val - 24.0) < 0.1 and (is_ntsc_5994 or is_ntsc_2997 or is_ntsc_2398):
                        target_fps = 23.976
                    elif abs(chosen_fps_val - 60.0) < 0.1 and is_ntsc_5994:
                        target_fps = 59.94
                    else:
                        target_fps = chosen_fps_val
                elif is_vfr or is_low:
                    target_fps = 29.97 if (is_low or is_ntsc_2997) else 30.0
            elif is_vfr or is_low:
                # "Original" framerate: conform VFR or very low framerate to CFR for FCP compatibility
                target_fps = 29.97 if (is_low or is_ntsc_2997) else (30.0 if (is_vfr and abs(fps - 30.0) < 1.0) else fps)

            if target_fps and has_vid and (abs(target_fps - fps) > 0.005 or is_vfr or is_low):
                if abs(target_fps - 29.97) < 0.03:
                    fps_filter_val = "30000/1001"
                elif abs(target_fps - 23.976) < 0.03:
                    fps_filter_val = "24000/1001"
                elif abs(target_fps - 59.94) < 0.03:
                    fps_filter_val = "60000/1001"
                else:
                    fps_filter_val = f"{target_fps}"
                vf_filters.append(f"fps=fps={fps_filter_val}:round=near")
                if is_vfr or is_low:
                    self.append_log(f"ℹ️ [CFR CONFORM] Variable/Low framerate ({fps:.2f} fps) conformed to {target_fps:.2f} fps CFR for FCP compatibility.\n")
                else:
                    self.append_log(f"ℹ️ [FRAMERATE] Converted framerate from {fps:.2f} fps to {target_fps:.2f} fps.\n")
                fps = target_fps

            gop_size = max(24, int(round(fps)))
            min_keyint = max(1, int(round(fps * 0.5)))

            denoise_raw = settings.get("denoise", False)
            if denoise_raw in ("light", "Denoise: Light"):
                denoise_mode = "light"
            elif denoise_raw in (True, "full", "Denoise: Full", "standard"):
                denoise_mode = "full"
            else:
                denoise_mode = "off"
            is_adaptive_denoise = (denoise_mode != "off")
            if is_adaptive_denoise and not has_alpha and (width > 0 and height > 0):
                is_10bit = ("10-Bit" in chroma_choice)
                is_422 = ("4:2:2" in chroma_choice)
                if is_10bit and is_422:
                    yuv_fmt, c_scale = "yuv422p10le", "iw/2:ih"
                elif is_10bit:
                    yuv_fmt, c_scale = "yuv420p10le", "iw/2:ih/2"
                else:
                    yuv_fmt, c_scale = "yuv420p", "iw/2:ih/2"

                eff_w = target_w or disp_w
                eff_h = target_h or disp_h
                l_sigma = 0.85 if max(eff_w, eff_h) >= 7000 else (0.68 if max(eff_w, eff_h) >= 3000 else 0.55)
                c_sigma = 4.8 if max(eff_w, eff_h) >= 7000 else (3.5 if max(eff_w, eff_h) >= 3000 else 2.4)
                if denoise_mode == "light":
                    l_sigma = round(l_sigma * 0.75, 2)
                    c_sigma = round(c_sigma * 0.70, 2)
                ata_a, ata_b = ("0.016", "0.034") if denoise_mode == "light" else ("0.024", "0.052")
                ata_ca, ata_cb = ("0.018", "0.040") if denoise_mode == "light" else ("0.028", "0.060")
                mask_expr = "(0.29*maxval-val)*6.5" if denoise_mode == "light" else "(0.33*maxval-val)*8.0"
                denoise_subgraph = (
                    f"format={yuv_fmt},"
                    f"split=3[dn_orig][dn_in][dn_mask];"
                    f"[dn_in]gblur=sigma={l_sigma}:steps=1:planes=1,"
                    f"gblur=sigma={c_sigma}:steps=1:planes=6,"
                    f"atadenoise=0a={ata_a}:0b={ata_b}:1a={ata_ca}:1b={ata_cb}:2a={ata_ca}:2b={ata_cb}:s=5:p=7:a=p[dn_filt];"
                    f"[dn_mask]setparams=range=full,lutyuv=y='{mask_expr}',extractplanes=y,setsar=1,split=2[dn_my][dn_mc_in];"
                    f"[dn_mc_in]scale={c_scale}:flags=fast_bilinear,setsar=1[dn_mc];"
                    f"[dn_my][dn_mc]mergeplanes=mapping=0x001010:format={yuv_fmt}[dn_m];"
                    f"[dn_orig][dn_filt][dn_m]maskedmerge=planes=7"
                )
                vf_filters.append(denoise_subgraph)

            if has_vid and v_stream_dur > 0 and duration > (v_stream_dur + 0.08):
                tail_pad = duration - v_stream_dur
                vf_filters.append(f"tpad=stop_mode=clone:stop_duration={tail_pad:.3f}")
                self.append_log(f"ℹ️ [AV-SYNC] Video stream ({v_stream_dur:.2f}s) is shorter than audio ({duration:.2f}s). Padded tail by {tail_pad:.2f}s with cloned frames.\n")

            if has_alpha and not is_alpha_split:
                fmt_tags = {str(k).lower(): str(v).lower() for k, v in probe.get("format", {}).get("tags", {}).items()}
                v_s0 = next((s for s in probe.get("streams", []) if s.get("codec_type") == "video"), {})
                v_tags = {str(k).lower(): str(v).lower() for k, v in v_s0.get("tags", {}).items()}
                alpha_mode_raw = (
                    fmt_tags.get("alpha_mode") or
                    v_tags.get("alpha_mode") or
                    fmt_tags.get("com.apple.quicktime.alpha_mode") or
                    v_tags.get("com.apple.quicktime.alpha_mode") or
                    str(v_s0.get("alpha_mode") or "")
                ).strip().lower()
                if not alpha_mode_raw:
                    for sd in v_s0.get("side_data_list", []):
                        if "alpha_mode" in sd:
                            alpha_mode_raw = str(sd["alpha_mode"]).strip().lower()
                            break
                is_premultiplied = any(p in alpha_mode_raw for p in ("premult", "pre-mult", "pre_mult")) or alpha_mode_raw == "2"
                if not is_premultiplied:
                    vf_filters.append("premultiply=inplace=1")
                else:
                    self.append_log(f"ℹ️ [INFO] Input '{display_name}' has premultiplied alpha (alpha_mode: {alpha_mode_raw}). Omitting premultiply filter.\n")
                vf_filters.append(f"format={pix_fmt_str}")
            elif not is_alpha_split:
                if not vf_filters or not vf_filters[-1].startswith("setparams="):
                    sp_parts = [f"range={range_ff}"]
                    if ff_prim: sp_parts.append(f"color_primaries={ff_prim}")
                    if ff_trc: sp_parts.append(f"color_trc={ff_trc}")
                    if ff_space: sp_parts.append(f"colorspace={ff_space}")
                    vf_filters.append(f"setparams={':'.join(sp_parts)}")

            hdr_tag = " [HDR]" if (is_pq or is_hlg or master_display_str) else ""
            cap_info = f"CQ:{q_val}" if is_videotoolbox else f"CRF:{q_val}"
            split_tag = " [Fill+Matte]" if is_alpha_split else ""
            codec_tag = f"{codec_name}{split_tag}{hdr_tag}"
            current_item["codec_tag"] = codec_tag

            self.ui_queue.put(("job_start", (item_id, display_name, codec_tag)))
            self.update_item_status_ui(item_id, "encoding", "0%", refresh_stats=True)
            res_lbl = get_common_resolution_label(width, height).strip(" ()") or f"{width}x{height}"
            enc_name = "AppleMediaEngine" if is_videotoolbox else "CPU (Software)"
            audio_tag_str = "Removed (No Audio)" if audio_mode == "Remove Audio" else ("24-Bit LPCM" if keep_lpcm else ("Copy (Original)" if audio_mode == "Copy (Original)" else ("AAC" if (audio_args and audio_args != ["-an"]) else "None")))
            scale_log = f" • Scale: {target_w}x{target_h} [Lanczos]" if (target_w and target_h and target_w != disp_w) else ""
            dn_desc = "Light (Fast)" if denoise_mode == "light" else "Full (Fast)"
            denoise_log = f" • Denoise: {dn_desc} Motion-Safe Shadow Stabilization + Chroma Diffusion (C-Log Optimized)" if is_adaptive_denoise and not has_alpha else ""
            self.append_log(
                f"\n▶ [START] {display_name}\n"
                f"  • Settings: {codec_choice} ({enc_name}) • {chroma_choice} • {cap_info}{scale_log}{denoise_log} • Audio: {audio_tag_str}\n"
                f"  • Source:   {width}x{height} ({res_lbl}) @ {orig_fps:.2f} fps • {format_time_duration(duration, duration >= 3600)}\n"
                + (f"  • Output:   {out_file}\n  • Matte:    {matte_out_file}\n" if is_alpha_split else f"  • Output:   {out_file}\n")
            )

            has_video = (width > 0 and height > 0)
            in_codec = ""
            in_profile = ""
            if is_videotoolbox and has_video:
                v_s = v_s0_probe or next((s for s in probe.get("streams", []) if s.get("codec_type") == "video"), {})
                in_codec = str(v_s.get("codec_name", "")).lower()
                in_profile = str(v_s.get("profile", "")).lower()

            is_10bit = any(x in pix_fmt_in for x in ("10le", "10be", "p010", "p210", "10")) or ("10" in in_profile)
            is_h264_input = in_codec in ("h264", "avc", "avc1")
            is_true_hdr = (is_pq or is_hlg or bool(master_display_str or cll_str))
            is_unsupported_hwdec_fmt = any(x in pix_fmt_in for x in ("444", "gbr", "rgb")) or (pix_fmt_in in ("yuv422p", "yuvj422p"))
            can_hwaccel_dec = (
                has_video and not is_true_hdr and not has_alpha and not is_vfr_or_low and not is_h264_input and not is_interlaced and not is_unsupported_hwdec_fmt and (
                    ("hevc" in in_codec or "h265" in in_codec) or
                    ("prores" in in_codec)
                )
            )

            cmd = [FFMPEG_BIN, "-hide_banner", "-nostdin", "-y", "-nostats", "-progress", "pipe:1"]
            if is_videotoolbox and can_hwaccel_dec:
                cmd.extend(["-hwaccel", "videotoolbox"])
            elif is_videotoolbox and is_true_hdr and has_video:
                self.append_log(f"ℹ️ [INFO] HDR stream detected for '{display_name}'. Using software decoding to preserve HDR10 mastering display and light level side data.\n")
            elif is_videotoolbox and is_h264_input and has_video:
                self.append_log(f"ℹ️ [INFO] H.264 input detected for '{display_name}'. Using software decoding to prevent VideoToolbox decode stutter.\n")
            total_cpus = os.cpu_count() or 8
            if is_videotoolbox:
                if (is_adaptive_denoise and not has_alpha) or not can_hwaccel_dec or (target_w and target_h):
                    budget_est = self.get_concurrency_budget(encoder=encoder_choice)
                    is_8k_est = (width >= 7000 or height >= 4000)
                    active_jobs_est = 1 if getattr(self, "concurrency_mode", "Balanced") == "Sequential" else (max(1, min(budget_est["max_8k"], budget_est["max_jobs"])) if is_8k_est else max(1, budget_est["max_jobs"]))
                    threads_per_proc = str(max(4, min(16, total_cpus // active_jobs_est)))
                else:
                    threads_per_proc = "4"
            else:
                budget = self.get_concurrency_budget(encoder=encoder_choice)
                threads_per_proc = str(max(2, total_cpus // max(1, budget["max_jobs"])))
            fc_args = []
            if is_alpha_split and has_video:
                v_idx = v_s0_probe.get("index", 0) if v_s0_probe else 0
                pre_chain = (",".join(vf_filters) + ",") if vf_filters else ""
                matte_pix_fmt = "p010le" if is_videotoolbox else "yuv420p10le"
                fc_str = (
                    f"[0:{v_idx}]{pre_chain}split=2[v_fill_in][v_matte_in];"
                    f"[v_fill_in]format={pix_fmt_str}[v_fill];"
                    f"[v_matte_in]alphaextract,scale=in_range=full:out_range=tv,format={matte_pix_fmt}[v_matte]"
                )
                fc_args = ["-filter_complex", fc_str]
                v_map_args = ["-map", "[v_fill]"]
            else:
                v_map_args = ["-map", "0:V:0?"] if has_video else ["-vn"]

            cmd.extend([
                "-threads", threads_per_proc,
                "-filter_threads", threads_per_proc,
                "-filter_complex_threads", threads_per_proc,
                "-i", f
            ] + fc_args + v_map_args + [
                "-map", "-0:d?", "-map", "-0:t?",
                "-map_metadata", "0:g", "-ignore_unknown", "-avoid_negative_ts", "auto",
            ] + (["-metadata", f"creation_time={v_s0_probe['tags']['creation_time']}"] if (v_s0_probe and (v_s0_probe.get("tags") or {}).get("creation_time") and not (probe.get("format", {}).get("tags") or {}).get("creation_time")) else []) + [
                "-threads", threads_per_proc
            ])
            cmd.extend(audio_args)
            cmd.extend(subtitle_args)

            tc_args = []
            vt_extra = []
            movflags_str = "+faststart+use_metadata_tags+write_colr"
            if has_video:
                if timecode:
                    tc_str = str(timecode).strip()
                    if ";" in tc_str and not (29.9 < fps < 29.99 or 59.9 < fps < 59.98): tc_str = tc_str.replace(";", ":")
                    if re.match(r"^\d{2}:\d{2}:\d{2}[:;]\d{2}$", tc_str):
                        tc_args = ["-timecode", tc_str]
                        cmd.extend(tc_args)

                cmd.extend(["-sws_flags", "lanczos+accurate_rnd+full_chroma_int"])
                if vf_filters and not is_alpha_split: cmd.extend(["-vf", ",".join(vf_filters)])

                cmd.extend(["-c:v", codec_name])
                if profile_str: cmd.extend(["-profile:v", profile_str])
                cmd.extend(["-pix_fmt", pix_fmt_str, "-fps_mode:v", "cfr"])
                if (is_alpha_split or not has_alpha) and "4:2:2" not in chroma_choice: cmd.extend(["-chroma_sample_location", "topleft" if wide_or_hdr else "left"])
                if is_alpha_split or not (has_alpha and is_videotoolbox):
                    cmd.extend(["-color_range", range_ff])
                    if ff_space: cmd.extend(["-colorspace", ff_space])
                    if ff_prim: cmd.extend(["-color_primaries", ff_prim])
                    if ff_trc: cmd.extend(["-color_trc", ff_trc])

                v_tag = "avc1" if is_h264 else "hvc1"
                tag_args = ["-tag:v", v_tag, "-vtag", v_tag] if (has_alpha and not is_alpha_split) else ["-tag:v", v_tag]
                if is_videotoolbox:
                    cmd.extend(["-allow_sw", "1"])
                    if has_alpha and not is_alpha_split:
                        cmd.extend(["-alpha_quality", "0.75"])
                    vt_extra = (
                        (["-spatial_aq", "1"] if check_vt_spatial_aq_support() else []) +
                        ["-prio_speed", "0", "-realtime", "0", "-power_efficient", "0"]
                    )
                    cmd.extend(["-q:v", str(q_val)] + vt_extra + ["-g", str(gop_size)] + tag_args + ["-movflags", movflags_str, "-strict", "experimental"])
                else:
                    c_prim_val = c_prim_num
                    c_trc_val = c_trc_num
                    c_matrix_val = c_matrix_num
                    if is_h264:
                        x264_opts_list = [f"colorprim={ff_prim}", f"transfer={ff_trc}", f"colormatrix={ff_space}", f"fullrange={'on' if range_ff == 'full' else 'off'}"]
                        cmd.extend(["-crf", str(q_val), "-preset", speed_preset, "-g", str(gop_size), "-keyint_min", str(min_keyint), "-x264-params", ":".join(x264_opts_list), "-tag:v", v_tag, "-movflags", movflags_str, "-strict", "experimental"])
                    else:
                        x265_opts_list = ["sao=0", "aq-mode=3", "aq-strength=0.8", "rc-lookahead=25", "deblock=-1,-1", "psy-rd=1.5", "psy-rdoq=1.0", f"keyint={gop_size}", f"min-keyint={min_keyint}", f"range={range_x265}", "repeat-headers=1"]
                        x265_opts_list.append(f"pools={threads_per_proc}")
                        x265_opts_list.append(f"frame-threads={min(int(threads_per_proc), 4)}")
                        if c_prim_val: x265_opts_list.append(f"colorprim={c_prim_val}")
                        if c_trc_val: x265_opts_list.append(f"transfer={c_trc_val}")
                        if c_matrix_val is not None: x265_opts_list.append(f"colormatrix={c_matrix_val}")
                        if is_pq: x265_opts_list.extend(["hdr10-opt=1", "hdr10=1"])
                        if master_display_str: x265_opts_list.append(f"master-display={master_display_str}")
                        if cll_str: x265_opts_list.append(f"max-cll={cll_str}")
                        cmd.extend(["-crf", str(q_val), "-preset", speed_preset, "-g", str(gop_size), "-keyint_min", str(min_keyint), "-x265-params", ":".join(x265_opts_list), "-tag:v", v_tag, "-movflags", movflags_str, "-strict", "experimental"])
            else:
                cmd.extend(["-movflags", "+faststart+use_metadata_tags"])

            cmd.append(temp_out_file)

            if is_alpha_split and has_video and temp_matte_out_file:
                matte_q = min(100, max(q_val, 75)) if is_videotoolbox else max(0, min(q_val, 16))
                cmd.extend([
                    "-map", "[v_matte]",
                    "-map_metadata", "0:g", "-ignore_unknown", "-avoid_negative_ts", "auto",
                    "-threads", threads_per_proc,
                    "-an",
                ])
                if tc_args: cmd.extend(tc_args)
                cmd.extend(["-sws_flags", "lanczos+accurate_rnd+full_chroma_int"])
                if is_videotoolbox:
                    cmd.extend([
                        "-c:v", "hevc_videotoolbox", "-profile:v", "main10", "-pix_fmt", "p010le",
                        "-fps_mode:v", "cfr", "-color_range", "tv",
                        "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709",
                        "-allow_sw", "1", "-q:v", str(matte_q),
                    ] + vt_extra + [
                        "-g", str(gop_size), "-tag:v", "hvc1", "-movflags", movflags_str, "-strict", "experimental"
                    ])
                else:
                    matte_x265_opts = [
                        "sao=0", "aq-mode=3", "aq-strength=0.8", "rc-lookahead=25", "deblock=-1,-1",
                        "psy-rd=1.5", "psy-rdoq=1.0", f"keyint={gop_size}", f"min-keyint={min_keyint}",
                        "range=limited", "repeat-headers=1", f"pools={threads_per_proc}",
                        f"frame-threads={min(int(threads_per_proc), 4)}",
                        "colorprim=1", "transfer=1", "colormatrix=1"
                    ]
                    cmd.extend([
                        "-c:v", "libx265", "-profile:v", "main10", "-pix_fmt", "yuv420p10le",
                        "-fps_mode:v", "cfr", "-color_range", "tv",
                        "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709",
                        "-crf", str(matte_q), "-preset", speed_preset,
                        "-g", str(gop_size), "-keyint_min", str(min_keyint),
                        "-x265-params", ":".join(matte_x265_opts),
                        "-tag:v", "hvc1", "-movflags", movflags_str, "-strict", "experimental"
                    ])
                cmd.append(temp_matte_out_file)

            exit_code = 1
            stderr_dump = ""
            is_cancelled = False

            for attempt in range(4):
                if attempt > 0:
                    if temp_matte_out_file and os.path.exists(temp_matte_out_file):
                        try: os.remove(temp_matte_out_file)
                        except OSError: pass
                    self.last_pct_map[item_id] = 0.0
                    self.update_progress_ui(item_id, 0.0, "00:00 / --:--", "0.0x", "0 fps", "ETA: --:--")
                stderr_lines = deque(maxlen=1000)
                if os.path.exists("/usr/bin/taskpolicy"):
                    exec_cmd = ["/usr/bin/taskpolicy", "-c", "utility", "-d", "throttle"] + cmd
                else:
                    exec_cmd = cmd
                with self.hw_launch_lock:
                    with self.process_lock:
                        if item_id in self.cancelled_ids or self.cancel_requested:
                            is_cancelled = True
                            self.retrying_ids.discard(item_id)
                            with self.queue_lock: current_item["status"] = "cancelled"
                            self.update_item_status_ui(item_id, "cancelled", refresh_stats=True)
                            return
                    now_l = time.time()
                    is_8k = (width >= 7000 or height >= 4000)
                    stagger_needed = (0.8 if is_8k else 0.2) if is_videotoolbox else 0.05
                    elapsed_launch = now_l - getattr(self, "_last_hw_launch_time", 0.0)
                    if elapsed_launch < stagger_needed:
                        time.sleep(stagger_needed - elapsed_launch)
                    proc = subprocess.Popen(exec_cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, errors="replace", bufsize=1, start_new_session=True)
                    try:
                        os.setpriority(os.PRIO_PROCESS, proc.pid, 20)
                    except Exception:
                        pass
                    self._last_hw_launch_time = time.time()
                    with self.process_lock:
                        self.retrying_ids.discard(item_id)
                with self.process_lock:
                    self.active_processes[item_id] = proc
                    if item_id in self.cancelled_ids or self.cancel_requested:
                        is_cancelled = True
                        safe_killpg(proc, signal.SIGCONT, signal.SIGKILL)
                        try:
                            proc.wait(timeout=0.3)
                        except Exception: pass
                        with self.queue_lock: current_item["status"] = "cancelled"
                        self.update_item_status_ui(item_id, "cancelled", refresh_stats=True)
                        return
                    if item_id in self.suspended_ids or self.is_paused or self.is_idle_paused:
                        safe_killpg(proc, signal.SIGSTOP)

                last_heartbeat = [time.time()]
                first_frame_seen = [False]

                def capture_stderr(p):
                    try:
                        chunk, last_flush = [], time.time()
                        ignored_patterns = (
                            "non monotonically increasing dts", "dts < pts", "pts < dts",
                            "past duration", "last message repeated", "configuration:",
                            "built with", "libav", "input #", "output #", "stream mapping:",
                            "press [q] to stop", "x265 [info]:", "side data:", "frame=",
                            "fps=", "stream #", "metadata:", "encoder :", "duration:"
                        )
                        for eline in iter(p.stderr.readline, ''):
                            if eline:
                                last_heartbeat[0] = time.time()
                                stderr_lines.append(eline)
                                line_lower = eline.lower()
                                if any(noise in line_lower for noise in ignored_patterns):
                                    continue
                                if any(k in line_lower for k in ("error", "warning", "fatal", "failed", "unsupported", "does not match", "no decoder", "no encoder", "invalid argument")):
                                    clean_e = eline.strip()
                                    if clean_e:
                                        chunk.append(f"  [{display_name}] {clean_e}\n")
                                now = time.time()
                                if chunk and (len(chunk) >= 10 or (now - last_flush) >= 0.25):
                                    if not self.cancel_requested and item_id not in self.cancelled_ids:
                                        self.append_log("".join(chunk))
                                    chunk, last_flush = [], now
                        if chunk and not self.cancel_requested and item_id not in self.cancelled_ids:
                            self.append_log("".join(chunk))
                    except Exception: pass

                stderr_thread = threading.Thread(target=capture_stderr, args=(proc,), daemon=True)
                stderr_thread.start()

                def vt_watchdog(p):
                    while p and p.poll() is None:
                        time.sleep(1.5)
                        with self.process_lock:
                            is_held = self.is_paused or self.is_idle_paused or (item_id in self.suspended_ids)
                        if is_held:
                            last_heartbeat[0] = time.time()
                            continue
                        watchdog_timeout = 90.0 if first_frame_seen[0] else 180.0
                        if (time.time() - last_heartbeat[0]) > watchdog_timeout:
                            self.append_log(f"\n⚠️ [WATCHDOG] VideoToolbox stalled on {display_name}. Terminating hung ffmpeg process...\n")
                            with self.process_lock: self._last_hw_release_time = time.time()
                            safe_killpg(p, signal.SIGCONT, signal.SIGKILL)
                            try: p.wait(timeout=0.4)
                            except Exception: pass
                            break

                if is_videotoolbox and has_video:
                    watchdog_thread = threading.Thread(target=vt_watchdog, args=(proc,), daemon=True)
                    watchdog_thread.start()

                v_s0 = next((s for s in probe.get("streams", []) if s.get("codec_type") == "video" and (s.get("disposition", {}) or {}).get("attached_pic") != 1), None)
                total_frames = 0
                if (is_vfr_or_low or abs(fps - orig_fps) > 0.005) and duration > 0 and fps > 0:
                    total_frames = int(round(duration * fps))
                elif v_s0:
                    try: total_frames = int(v_s0.get("nb_frames") or 0)
                    except (ValueError, TypeError): total_frames = 0
                if total_frames <= 0 and duration > 0 and fps > 0:
                    total_frames = int(round(duration * fps))

                cur_sec, raw_time_sec, cur_frame = 0.0, 0.0, 0
                max_cur_sec, max_pct = 0.0, 0.0
                speed, fps_display, last_progress_push = "1.0x", "0", 0.0
                rate_window = deque()
                last_sample_frame, last_sample_sec = 0, 0.0
                inst_fps_ema, inst_speed_ema = None, None
                for line in iter(proc.stdout.readline, ''):
                    if not line: break
                    first_frame_seen[0] = True
                    last_heartbeat[0] = time.time()
                    line = line.strip()
                    if "=" in line:
                        k, v = [x.strip() for x in line.split("=", 1)]
                        if k == "frame":
                            try: cur_frame = max(cur_frame, int(v))
                            except ValueError: pass
                        elif k == "out_time_us":
                            try: raw_time_sec = max(0.0, int(v) / 1_000_000.0)
                            except ValueError: pass
                        elif k == "out_time" and ":" in v:
                            try:
                                sign = -1.0 if v.startswith("-") else 1.0
                                p_list = v.lstrip("-+").split(":")
                                if len(p_list) == 3: raw_time_sec = max(0.0, sign * (float(p_list[0]) * 3600 + float(p_list[1]) * 60 + float(p_list[2])))
                            except ValueError: pass
                        elif k == "speed": speed = v if v and v != "N/A" else "0.0x"
                        elif k == "fps":
                            try: fps_display = f"{float(v):.0f}"
                            except ValueError: fps_display = v or "0"
                        elif k == "progress":
                            now_t = time.monotonic()
                            active_t = self._get_item_active_time(item_id)
                            if has_video and total_frames > 0:
                                raw_pct = min(99.9, max(0.0, (cur_frame / float(total_frames)) * 100.0))
                                v_sec = (cur_frame / float(fps)) if fps > 0 else raw_time_sec
                                cur_sec = max(max_cur_sec, v_sec if v_sec > 0 else raw_time_sec)
                            else:
                                cur_sec = max(max_cur_sec, raw_time_sec)
                                raw_pct = min(99.9, max(0.0, (cur_sec / duration) * 100.0)) if duration > 0 else 0.0
                            pct = max(max_pct, raw_pct)
                            max_pct = pct
                            max_cur_sec = cur_sec
                            progressed = (cur_frame > last_sample_frame) if has_video else (cur_sec > last_sample_sec + 0.001)
                            if progressed:
                                rate_window.append((active_t, cur_frame, cur_sec))
                                last_sample_frame = cur_frame
                                last_sample_sec = cur_sec
                                while len(rate_window) > 2 and (rate_window[-1][0] - rate_window[1][0]) >= 4.0:
                                    rate_window.popleft()
                            inst_fps, inst_speed = None, None
                            if len(rate_window) >= 2:
                                t0, f0, s0 = rate_window[0]
                                t1, f1, s1 = rate_window[-1]
                                dt = (active_t - t0) if (active_t - t1) > 1.5 else (t1 - t0)
                                if dt > 0.05:
                                    if has_video and f1 > f0:
                                        inst_fps = (f1 - f0) / dt
                                    if s1 > s0:
                                        inst_speed = (s1 - s0) / dt
                                    elif has_video and f1 > f0 and fps > 0:
                                        inst_speed = ((f1 - f0) / fps) / dt
                            if inst_fps is not None:
                                inst_fps_ema = inst_fps if inst_fps_ema is None else (0.5 * inst_fps + 0.5 * inst_fps_ema)
                                fps_display = f"{inst_fps_ema:.0f}" if inst_fps_ema >= 10.0 else f"{inst_fps_ema:.1f}"
                            try: sp_val = float(speed.replace("x", "").strip())
                            except ValueError: sp_val = 0.0
                            if inst_speed is not None and inst_speed > 0:
                                inst_speed_ema = inst_speed if inst_speed_ema is None else (0.4 * inst_speed + 0.6 * inst_speed_ema)
                                sp_val = inst_speed_ema
                                speed = f"{sp_val:.1f}x" if sp_val >= 10.0 else (f"{sp_val:.2f}x" if sp_val >= 1.0 else f"{sp_val:.3f}x")
                            if v == "end":
                                max_pct = 100.0
                                cur_sec = duration if duration > 0 else max_cur_sec
                                show_hours = (duration >= 3600) or (cur_sec >= 3600)
                                t_str = f"Time: {format_time_duration(cur_sec, show_hours)} / {format_time_duration(duration if duration > 0 else cur_sec, show_hours)}"
                                self.item_live_metrics.pop(item_id, None)
                                self.update_progress_ui(item_id, 100.0, t_str, f"Speed: {speed}", f"FPS: {fps_display}", "ETA: 00:00")
                                self.update_item_status_ui(item_id, "encoding", "100%")
                                break
                            else:
                                if (now_t - last_progress_push) >= 1.0:
                                    last_progress_push = now_t
                                    eta_str = format_eta_str(max(0.0, (duration - cur_sec) / sp_val)) if (sp_val > 0 and cur_sec < duration) else "ETA: --:--"
                                    show_hours = (duration >= 3600) or (cur_sec >= 3600)
                                    t_str = f"Time: {format_time_duration(cur_sec, show_hours)} / {format_time_duration(duration, show_hours)}"
                                    with self.process_lock:
                                        is_suspended = (item_id in self.suspended_ids) or self.is_paused or self.is_idle_paused
                                    if not is_suspended:
                                        self.item_live_metrics[item_id] = (cur_sec, duration, sp_val)
                                        self.update_progress_ui(item_id, pct, t_str, f"Speed: {speed if 'x' in speed else speed + 'x'}", f"FPS: {fps_display}", eta_str)
                                        self.update_item_status_ui(item_id, "encoding", f"{int(pct)}%")

                proc.wait()
                stderr_thread.join(timeout=2.0)
                exit_code = proc.returncode
                stderr_dump = "".join(list(stderr_lines))
                is_cancelled = (self.cancel_requested or item_id in self.cancelled_ids)

                if exit_code != 0 and not is_cancelled and attempt < 3:
                    if any(k in stderr_dump.lower() for k in ("error writing trailer", "shifting data", "unable to re-open")):
                        self.append_log(f"⚠️ [RETRY {attempt + 1}/3] Container trailer finalization failed for {display_name}. Retrying with direct container writing...\n")
                        if temp_out_file and os.path.exists(temp_out_file):
                            try: os.remove(temp_out_file)
                            except OSError: pass
                        for idx, arg in enumerate(cmd):
                            if arg == "-movflags":
                                cmd[idx + 1] = "+use_metadata_tags"
                            elif arg == "-map_metadata":
                                cmd[idx + 1] = "-1"
                        continue
                    if "-timecode" in cmd and any(k in stderr_dump.lower() for k in ("timecode", "drop frame", "tmcd")):
                        self.append_log(f"⚠️ [WARNING] Timecode rejected for {display_name}. Retrying without timecode...\n")
                        if temp_out_file and os.path.exists(temp_out_file):
                            try: os.remove(temp_out_file)
                            except OSError: pass
                        while "-timecode" in cmd:
                            tc_idx = cmd.index("-timecode")
                            cmd.pop(tc_idx)
                            cmd.pop(tc_idx)
                        continue
                    if subtitle_args and any(arg in cmd for arg in subtitle_args) and any(k in stderr_dump.lower() for k in ("subtitle", "mov_text", "packet too large", "failed to convert", "subrip")):
                        self.append_log(f"⚠️ [WARNING] Subtitle muxing failed for {display_name}. Retrying without subtitles...\n")
                        if temp_out_file and os.path.exists(temp_out_file):
                            try: os.remove(temp_out_file)
                            except OSError: pass
                        sub_len = len(subtitle_args)
                        for idx in range(len(cmd) - sub_len + 1):
                            if cmd[idx:idx + sub_len] == subtitle_args:
                                del cmd[idx:idx + sub_len]
                                break
                        subtitle_args = []
                        continue
                    if "-hwaccel" in cmd and any(k in stderr_dump.lower() for k in ("failed to decode", "error while decoding", "decode error", "decoding failed", "video decode", "hwaccel", "vt hardware decode", "videotoolbox decoding", "videotoolbox format", "format videotoolbox", "not support hardware", "failed to map underlying", "decompression")):
                        hw_idx = cmd.index("-hwaccel")
                        del cmd[hw_idx:hw_idx + 2]
                        self.append_log(f"⚠️ Retrying '{display_name}' using software decoding...\n")
                        if temp_out_file and os.path.exists(temp_out_file):
                            try: os.remove(temp_out_file)
                            except OSError: pass
                        continue
                    is_hw_err = any(k in stderr_dump for k in ("-17691", "-12903", "-12905", "-12912", "-12915", "-542398533", "Error while opening encoder", "Error submitting video frame")) or exit_code in (187, -22, -9, -signal.SIGKILL)
                    if is_hw_err:
                        is_8k = (width >= 7000 or height >= 4000)
                        jitter = ((item_id * 37) % 9) * 0.4
                        base_backoff = 4.0 if is_8k else 2.5
                        backoff = base_backoff * (attempt + 1) + jitter
                        self.append_log(f"⚠️ [RETRY {attempt + 1}/3] Hardware media engine busy for {display_name}. Waiting {backoff:.1f}s to recover...\n")
                        if temp_out_file and os.path.exists(temp_out_file):
                            try: os.remove(temp_out_file)
                            except OSError: pass
                        with self.process_lock:
                            self.retrying_ids.add(item_id)
                            self._last_hw_release_time = time.time()
                        self.update_item_status_ui(item_id, "encoding", f"RETRY {attempt + 1}")
                        sleep_end = time.time() + backoff
                        while time.time() < sleep_end:
                            if self.cancel_requested or item_id in self.cancelled_ids:
                                break
                            time.sleep(0.1)
                        continue
                break

            if exit_code == 0:
                self._dispatcher_crash_count = 0
                if temp_out_file and os.path.exists(temp_out_file):
                    if out_ext in (".mp4", ".mov") and _transplant_mp4_udta_and_uuid(f, temp_out_file):
                        self.append_log(f"ℹ️ [META] Preserved camera & GPMF metadata atoms for '{display_name}'.\n")
                    os.replace(temp_out_file, out_file)
                if temp_matte_out_file and os.path.exists(temp_matte_out_file):
                    os.replace(temp_matte_out_file, matte_out_file)
                stats_str, orig_sz, new_sz = "", 0, 0
                try:
                    orig_sz = os.path.getsize(f) if (f and os.path.exists(f)) else 0
                    new_sz = os.path.getsize(out_file) if (out_file and os.path.exists(out_file)) else 0
                    if matte_out_file and os.path.exists(matte_out_file):
                        new_sz += os.path.getsize(matte_out_file)
                    final_dur = duration if duration > 0 else cur_sec
                    avg_bps = (new_sz * 8.0 / final_dur) if (final_dur > 0 and new_sz > 0) else 0
                    avg_br_str = format_bitrate(avg_bps)
                    new_sz_str = format_bytes(new_sz)
                    orig_sz_str = format_bytes(orig_sz)
                    if orig_sz > 0 and new_sz > 0:
                        diff_pct = ((orig_sz - new_sz) / float(orig_sz)) * 100.0
                        pval = round(abs(diff_pct), 1)
                        pnum = f"{int(pval)}%" if pval.is_integer() else f"{pval:.1f}%"
                        pct_str = f"-{pnum}" if diff_pct >= 0 else f"+{pnum}"
                    else:
                        pct_str = "0%"
                    stats_str = f"• {avg_br_str} • {new_sz_str} ({pct_str})"
                    self.append_log(f"✔ [COMPLETE] {display_name}  [{orig_sz_str} → {new_sz_str} ({pct_str}) • {avg_br_str}]\n")
                except Exception:
                    stats_str = ""
                    self.append_log(f"✔ [COMPLETE] {display_name}\n")
                with self.queue_lock:
                    if orig_sz > 0 and new_sz > 0:
                        self._batch_orig_bytes += orig_sz
                        self._batch_new_bytes += new_sz
                    self._batch_completed_count += 1
                    current_item["output_path"] = out_file
                    current_item["pending_done_stats"] = stats_str
                with self.process_lock:
                    self.active_output_files.pop(item_id, None)
                    self.active_output_files.pop(f"{item_id}_matte", None)
                if not getattr(self, "_closing_app", False):
                    self.save_queue_state()
            else:
                if is_cancelled:
                    self.append_log(f"⚠ [CANCELLED] Skipped: {display_name}\n")
                    with self.queue_lock: current_item["status"] = "cancelled"
                    self.update_item_status_ui(item_id, "cancelled", refresh_stats=True)
                else:
                    err_hint = ""
                    if stderr_lines:
                        for el in reversed(list(stderr_lines)):
                            el_s = el.strip()
                            if el_s and any(w in el_s.lower() for w in ("error", "failed", "invalid", "fatal", "not supported", "cannot")):
                                err_hint = f"\n  Reason: {el_s}"
                                break
                    self.append_log(f"✖ [ERROR] Failed: {display_name} (Code {exit_code}){err_hint}\n")
                    with self.queue_lock: current_item["status"] = "failed"
                    self.update_item_status_ui(item_id, "failed", refresh_stats=True)
                if not getattr(self, "_closing_app", False):
                    self.save_queue_state()
        except Exception:
            self.append_log(f"✖ [CRASH] {traceback.format_exc()}\n")
            with self.queue_lock: current_item["status"] = "failed"
            self.update_item_status_ui(item_id, "failed", refresh_stats=True)
        finally:
            self.item_live_metrics.pop(item_id, None)
            is_completed = (exit_code == 0 and not is_cancelled)
            self.ui_queue.put(("job_end", (item_id, is_completed)))
            with self.process_lock:
                self.active_output_files.pop(item_id, None)
                self.active_output_files.pop(f"{item_id}_matte", None)
                self.retrying_ids.discard(item_id)
                if exit_code != 0 or is_cancelled:
                    self._last_hw_release_time = time.time()
                active_proc = self.active_processes.pop(item_id, None)
                self.running_ids.discard(item_id)
                self.suspended_ids.discard(item_id)
                self.cancelled_ids.discard(item_id)
                self.item_hold_state.pop(item_id, None)
                if active_proc and active_proc.poll() is None:
                    safe_killpg(active_proc, signal.SIGCONT, signal.SIGKILL)
                    try:
                        active_proc.wait(timeout=0.5)
                    except Exception: pass
            if not is_completed and temp_out_file and os.path.exists(temp_out_file):
                try:
                    os.remove(temp_out_file)
                except OSError:
                    pass
            if not is_completed and temp_matte_out_file and os.path.exists(temp_matte_out_file):
                try:
                    os.remove(temp_matte_out_file)
                except OSError:
                    pass
            release_output_path(lock_file)
            release_output_path(matte_lock_file)
            self.rebalance_concurrency()

def main():
    def app_exit_handler():
        if _GLOBAL_APP_INSTANCE:
            try: _GLOBAL_APP_INSTANCE.kill_own_processes()
            except Exception: pass
        cleanup_system_ffmpeg()

    atexit.register(app_exit_handler)
    signal.signal(signal.SIGINT, lambda sig, frame: sys.exit(0))
    signal.signal(signal.SIGTERM, lambda sig, frame: sys.exit(0))
    if hasattr(signal, "SIGHUP"):
        signal.signal(signal.SIGHUP, lambda sig, frame: sys.exit(0))

    try:
        initial_files = [clean_file_path(f) for f in sys.argv[1:] if os.path.exists(clean_file_path(f)) and not f.startswith("-psn")]
        root = CTkWithDnD()
        app = EncoderApp(root, initial_files=initial_files)

        def on_mac_open(*args):
            found = []
            for arg in args:
                if isinstance(arg, (list, tuple)):
                    for item in arg:
                        c = clean_file_path(item)
                        if os.path.exists(c): found.append(c)
                elif isinstance(arg, str):
                    c = clean_file_path(arg)
                    if os.path.exists(c): found.append(c)
            if found:
                has_folder = any(os.path.isdir(x) for x in found)
                is_cold_start = (time.time() - getattr(app, "_startup_time", 0.0)) < 1.2
                should_inspect = (not is_cold_start) and (not has_folder) and (app.tabview.get() == "Media Inspector")
                if should_inspect:
                    def _do_inspect():
                        app.tabview.set("Media Inspector")
                        app.inspect_file(found[0])
                    root.after(0, _do_inspect)
                else:
                    if has_folder and hasattr(app, "tabview"):
                        root.after(0, lambda: app.tabview.set("Batch Queue"))
                    root.after(0, lambda: app.handle_incoming_files(found))

        try: root.createcommand("::tk::mac::OpenDocument", on_mac_open)
        except Exception: pass
        root.mainloop()
    except Exception:
        with open(os.path.expanduser("~/Library/Logs/MediaEngine_crash.log"), "w") as f:
            f.write(traceback.format_exc())
        raise
    finally:
        cleanup_system_ffmpeg()

if __name__ == "__main__":
    main()
PYEOF

# 5. Convert PNG to Multi-Resolution Apple ICNS Format
PYINSTALLER_ICON_ARG=""
if [ -f "$ICON_SRC" ]; then
    echo "🎨 Processing icon from $ICON_SRC..."
    ICONSET_DIR="/tmp/AppIcon.iconset"
    ICNS_PATH="$WORKDIR/AppIcon.icns"
    rm -rf "$ICONSET_DIR" "$ICNS_PATH"
    mkdir -p "$ICONSET_DIR"

    sips -z 16 16     "$ICON_SRC" --out "$ICONSET_DIR/icon_16x16.png" >/dev/null 2>&1
    sips -z 32 32     "$ICON_SRC" --out "$ICONSET_DIR/icon_16x16@2x.png" >/dev/null 2>&1
    sips -z 32 32     "$ICON_SRC" --out "$ICONSET_DIR/icon_32x32.png" >/dev/null 2>&1
    sips -z 64 64     "$ICON_SRC" --out "$ICONSET_DIR/icon_32x32@2x.png" >/dev/null 2>&1
    sips -z 128 128   "$ICON_SRC" --out "$ICONSET_DIR/icon_128x128.png" >/dev/null 2>&1
    sips -z 256 256   "$ICON_SRC" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null 2>&1
    sips -z 256 256   "$ICON_SRC" --out "$ICONSET_DIR/icon_256x256.png" >/dev/null 2>&1
    sips -z 512 512   "$ICON_SRC" --out "$ICONSET_DIR/icon_256x256@2x.png" >/dev/null 2>&1
    sips -z 512 512   "$ICON_SRC" --out "$ICONSET_DIR/icon_512x512.png" >/dev/null 2>&1
    sips -z 1024 1024 "$ICON_SRC" --out "$ICONSET_DIR/icon_512x512@2x.png" >/dev/null 2>&1

    iconutil -c icns "$ICONSET_DIR" -o "$ICNS_PATH"
    rm -rf "$ICONSET_DIR"

    if [ -f "$ICNS_PATH" ]; then
        PYINSTALLER_ICON_ARG="--icon=$ICNS_PATH"
        echo "✔ Generated standalone Apple ICNS icon"
    fi
fi

# 6. Build with PyInstaller
echo "🔨 Running PyInstaller..."
"$VENV_DIR/bin/pyinstaller" --windowed --noconfirm --clean \
    ${PYINSTALLER_ICON_ARG:+"$PYINSTALLER_ICON_ARG"} \
    --additional-hooks-dir=. \
    --collect-all customtkinter \
    --collect-all tkinterdnd2 \
    --collect-all tkinter \
    --collect-all PIL \
    --osx-bundle-identifier "com.local.mediaengine" \
    --name "MediaEngine" \
    video_encoder_gui.py

# 7. Embed Standalone Static FFmpeg & FFprobe
echo "📦 Embedding static FFmpeg binaries into App bundle..."
BIN_DEST="dist/MediaEngine.app/Contents/MacOS"
mkdir -p "$BIN_DEST"

cp "$BIN_CACHE/ffmpeg" "$BIN_DEST/ffmpeg"
cp "$BIN_CACHE/ffprobe" "$BIN_DEST/ffprobe"
chmod +x "$BIN_DEST/ffmpeg" "$BIN_DEST/ffprobe"

# 8. Configure Info.plist
"$PYTHON_EXEC" - << 'PYPLIST'
import plistlib, os
plist_path = "dist/MediaEngine.app/Contents/Info.plist"
if os.path.exists(plist_path):
    with open(plist_path, "rb") as f:
        pl = plistlib.load(f)
    pl["CFBundleDocumentTypes"] = [{
        "CFBundleTypeName": "Media Files",
        "CFBundleRole": "Viewer",
        "LSHandlerRank": "Alternate",
        "LSItemContentTypes": ["public.movie", "public.video", "public.audio", "public.image", "public.folder", "public.directory"],
        "CFBundleTypeExtensions": ["mp4", "mov", "mkv", "m4v", "avi", "wmv", "flv", "webm", "ts", "mts", "m2ts", "wav", "mp3", "aac", "flac", "png", "jpg", "jpeg", "tiff"]
    }]
    pl["NSHighResolutionCapable"] = True
    pl["NSRequiresAquaSystemAppearance"] = False
    pl["NSAppSleepDisabled"] = True
    pl["NSSupportsAutomaticTermination"] = False
    pl["NSSupportsAutomaticGraphicsSwitching"] = True
    pl["NSDesktopFolderUsageDescription"] = "MediaEngine requires access to read and save converted videos."
    pl["NSDocumentsFolderUsageDescription"] = "MediaEngine requires access to process documents."
    pl["NSDownloadsFolderUsageDescription"] = "MediaEngine requires access to process files in Downloads."
    pl["NSRemovableVolumesUsageDescription"] = "MediaEngine requires access to encode footage from external drives and SD cards."
    pl["NSNetworkVolumesUsageDescription"] = "MediaEngine requires access to encode footage from network shares and NAS storage."
    with open(plist_path, "wb") as f:
        plistlib.dump(pl, f)
PYPLIST

APP_PATH="$HOME/Desktop/MediaEngine.app"
rm -rf "$APP_PATH"
mv "dist/MediaEngine.app" "$HOME/Desktop/"
touch "$APP_PATH"

# 9. Code Sign Locally
xattr -cr "$APP_PATH"
codesign --force --deep --sign - "$APP_PATH"

# 10. Create Standalone .DMG Installer
echo "📦 Creating Drag & Drop .dmg distribution file..."
DMG_PATH="$HOME/Desktop/MediaEngine.dmg"

# Force unmount any existing MediaEngine volumes and eject parent disk devices
for mount in /Volumes/MediaEngine*; do
    if [ -d "$mount" ]; then
        diskutil unmountDisk force "$mount" >/dev/null 2>&1 || hdiutil detach "$mount" -force >/dev/null 2>&1 || true
    fi
done

hdiutil info 2>/dev/null | grep -B 5 "MediaEngine" | grep -E '^/dev/disk[0-9]+' | awk '{print $1}' | while read -r dev; do
    hdiutil detach "$dev" -force >/dev/null 2>&1 || true
done

rm -f "$DMG_PATH"

DMG_TMP="/tmp/dmg_staging"
rm -rf "$DMG_TMP"
mkdir -p "$DMG_TMP"

ditto "$APP_PATH" "$DMG_TMP/MediaEngine.app"
ln -s /Applications "$DMG_TMP/Applications"

cat << 'READMEEOF' > "$DMG_TMP/⚠️ FIRST-TIME USERS - READ ME.txt"
======================================================================
              MediaEngine - First-Time Setup Instructions
======================================================================

Because MediaEngine is self-built and ad-hoc signed, macOS Gatekeeper
will flag it as "damaged" or block it on first launch.

----------------------------------------------------------------------
👉 1-STEP FIX (Works on all macOS versions, including Sequoia):
----------------------------------------------------------------------

1. Drag "MediaEngine" into the "Applications" folder shortcut.

2. Open Terminal (press Cmd + Space, type "Terminal", press Enter).

3. Paste and run this command:
   xattr -cr /Applications/MediaEngine.app

✔ Done! This removes the quarantine flag. MediaEngine will now open
  immediately with a normal double-click.

----------------------------------------------------------------------
ℹ️ WHY IS THIS REQUIRED?
----------------------------------------------------------------------
macOS automatically quarantines downloaded files. Because MediaEngine is
built locally without an expensive Apple Developer certificate, macOS
falsely reports the app as "damaged". The command above simply removes
the quarantine tag so macOS treats it as a trusted local app.
======================================================================
READMEEOF

# Prevent Spotlight from scanning and locking staging volume during creation
touch "$DMG_TMP/.metadata_never_index" 2>/dev/null || true

# Robust creation loop with -fs HFS+ to bypass APFS XProtect lock contention
DMG_DONE=0
for i in 1 2 3; do
    rm -f "$DMG_PATH"
    if hdiutil create -volname "MediaEngine" -srcfolder "$DMG_TMP" -ov -format UDZO -fs HFS+ "$DMG_PATH" >/dev/null 2>&1; then
        DMG_DONE=1
        break
    else
        sleep 1.5
    fi
done

if [ $DMG_DONE -eq 0 ]; then
    hdiutil create -volname "MediaEngine" -srcfolder "$DMG_TMP" -ov -format UDZO "$DMG_PATH"
fi

rm -rf "$DMG_TMP"

cd "$HOME"
rm -rf "$WORKDIR" "$VENV_DIR"

echo ""
echo "=================================================="
echo "  🎉 SUCCESS! Your distributor DMG is ready:     "
echo "  $DMG_PATH"
echo "=================================================="
