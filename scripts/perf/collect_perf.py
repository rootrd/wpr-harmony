#!/usr/bin/env python3
"""D1: reproducible performance collection for WPR for HarmonyOS.

Collects, for one installed game on a connected device:
  * cold_start_home_ms   : `aa start` -> EntryAbility loadContent success (hilog)
  * launch_to_running_ms : tap 「启动」 -> runtime_status.txt == RUNNING
  * fps                  : average FPS while the game is in the foreground (SDL frame counter lines)
  * fps_min              : lowest 1-second FPS sample (proxy for 1% low on a 1 s bucket)
  * pss_mb / cpu_pct     : memory (hidumper --mem) and CPU (hidumper --cpuusage) of the app process

Usage:
    HDC=/path/to/hdc python scripts/perf/collect_perf.py --seconds 30 --out perf.json
Environment:
    HDC              hdc executable (default: hdc in PATH)
    WPR_BUNDLE       bundle name (default com.rootrd.wpr)
    WPR_ABILITY      ability name (default EntryAbility)
    WPR_BG_BUNDLE    optional: system app used to return to home before starting
Notes:
    The device must be unlocked, the app installed and the game listed on the home page.
    Frame lines are read from `hilog -x -P <pid>` looking for the SDL OHOS frame counter
    (`count=N`); if the line carries a cumulative counter the script uses deltas, otherwise
    it counts lines per second.
"""
import argparse
import json
import os
import re
import statistics
import subprocess
import sys
import time

HDC = os.environ.get("HDC", "hdc")
BUNDLE = os.environ.get("WPR_BUNDLE", "com.rootrd.wpr")
ABILITY = os.environ.get("WPR_ABILITY", "EntryAbility")
SB = "/data/app/el2/100/base/%s/haps/entry/files/wpr" % BUNDLE
ENV = dict(os.environ, MSYS_NO_PATHCONV="1")
TS_RE = re.compile(r"^(\d\d-\d\d \d\d:\d\d:\d\d\.\d+)\s+(.*)$")


def sh(*args, timeout=30):
    p = subprocess.run([HDC, "shell"] + list(args), capture_output=True, env=ENV, timeout=timeout)
    return p.stdout.decode("utf-8", errors="replace")


def pid():
    for _ in range(10):
        v = sh("pidof", BUNDLE).strip()
        if v:
            return v.split()[0]
        time.sleep(0.2)
    return ""


def status():
    return sh("cat", SB + "/runtime_status.txt").strip()


def dump_ui():
    out = sh("uitest", "dumpLayout")
    m = re.search(r"DumpLayout saved to:(\S+)", out)
    if not m:
        return {}
    try:
        return json.loads(sh("cat", m.group(1)))
    except Exception:
        return {}


def find_text(node, text):
    """Return (cx, cy) of the first node whose text/description contains `text`."""
    res = []

    def walk(n):
        a = n.get("attributes", {}) or {}
        t = (a.get("text") or "") + (a.get("description") or "")
        if text in t:
            b = n.get("bounds", "") or a.get("bounds", "")
            m = re.match(r"\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]", b)
            if m:
                x1, y1, x2, y2 = map(int, m.groups())
                res.append(((x1 + x2) // 2, (y1 + y2) // 2))
        for c in n.get("children", []) or []:
            walk(c)

    walk(node)
    return res[0] if res else None


def hilog_text(pid_value):
    p = subprocess.run([HDC, "shell", "hilog", "-x", "-P", pid_value],
                       capture_output=True, env=ENV, timeout=30)
    return p.stdout.decode("utf-8", errors="replace")


def mem_mb(pid_value):
    """Total PSS in MB from `hidumper --mem <pid>` (Total row, first column, kB)."""
    out = sh("hidumper", "--mem", pid_value, timeout=40)
    m = re.search(r"^\s*Total\s+(\d+)", out, re.M)
    if m:
        return round(int(m.group(1)) / 1024.0, 1)
    m = re.search(r"Total\s+Pss\s*[:=]\s*([\d.]+)\s*(MB|KB|GB)?", out, re.I)
    if m:
        v, unit = float(m.group(1)), (m.group(2) or "KB").upper()
        return round(v / 1024.0 if unit == "KB" else (v * 1024.0 if unit == "GB" else v), 1)
    return None


def cpu_pct(pid_value):
    """Process CPU usage (%) from the `hidumper --cpuusage <pid>` process table row."""
    out = sh("hidumper", "--cpuusage", pid_value, timeout=40)
    m = re.search(r"^\s*" + re.escape(pid_value) + r"\s+([\d.]+)%", out, re.M)
    if m:
        return round(float(m.group(1)), 1)
    m = re.search(r'"totalUsage"\s*:\s*([\d.]+)', out)
    if m:
        return round(float(m.group(1)), 1)
    return None


def read_fps():
    """FPS written every second by FNA (Game.Tick -> $HOME/fps.txt)."""
    out = sh("cat", SB + "/fps.txt", timeout=15)
    m = re.search(r'"fps"\s*:\s*([0-9.]+)', out)
    return float(m.group(1)) if m else None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seconds", type=int, default=30, help="FPS/memory sampling window")
    ap.add_argument("--out", default="", help="write JSON result to this file")
    ap.add_argument("--game-text", default="启动", help="button text that launches the game")
    args = ap.parse_args()

    result = {"bundle": BUNDLE, "seconds": args.seconds, "timestamp": time.strftime("%Y-%m-%dT%H:%M:%S")}

    # 1) cold start -> home
    sh("aa", "force-stop", BUNDLE)
    time.sleep(1.0)
    sh("hilog", "-r")
    time.sleep(0.3)
    t0 = time.time()
    sh("aa", "start", "-a", ABILITY, "-b", BUNDLE, timeout=20)
    p = pid()
    result["pid"] = p
    home_ms = None
    deadline = time.time() + 20
    while time.time() < deadline:
        txt = hilog_text(p)
        if "loadContent success" in txt:
            home_ms = int((time.time() - t0) * 1000)
            # try to refine with hilog timestamp delta
            break
        time.sleep(0.3)
    result["cold_start_home_ms"] = home_ms

    # 2) wait for UI, tap 启动
    time.sleep(1.5)
    j = dump_ui()
    pt = None
    for _ in range(15):
        pt = find_text(j, args.game_text)
        if pt:
            break
        time.sleep(0.6)
        j = dump_ui()
    if not pt:
        result["error"] = "game start button ('%s') not found in UI tree" % args.game_text
        print(json.dumps(result, ensure_ascii=False, indent=2))
        sys.exit(2)
    sh("uinput", "-T", "-c", str(pt[0]), str(pt[1]))
    t_click = time.time()
    run_ms = None
    while time.time() - t_click < 30:
        if status().startswith("RUNNING"):
            run_ms = int((time.time() - t_click) * 1000)
            break
        time.sleep(0.15)
    result["launch_to_running_ms"] = run_ms

    # 3) sample fps / memory / cpu
    time.sleep(1.0)
    sample_start = time.time()
    samples = []
    while time.time() - sample_start < args.seconds:
        p = pid()
        if p:
            samples.append({"t": round(time.time() - sample_start, 1), "fps": read_fps(),
                            "pss_mb": mem_mb(p), "cpu_pct": cpu_pct(p)})
        time.sleep(max(0.5, args.seconds / 12.0))

    fps_vals = [s["fps"] for s in samples if s["fps"] is not None]
    fps_avg = round(statistics.mean(fps_vals), 1) if fps_vals else None
    fps_min = round(min(fps_vals), 1) if fps_vals else None
    result["fps_samples"] = len(fps_vals)
    result["fps_avg"] = fps_avg
    result["fps_min_1s"] = fps_min

    pss = [s["pss_mb"] for s in samples if s["pss_mb"] is not None]
    cpu = [s["cpu_pct"] for s in samples if s["cpu_pct"] is not None]
    result["pss_mb_avg"] = round(statistics.mean(pss), 1) if pss else None
    result["pss_mb_max"] = round(max(pss), 1) if pss else None
    result["cpu_pct_avg"] = round(statistics.mean(cpu), 1) if cpu else None
    result["samples"] = samples

    print(json.dumps(result, ensure_ascii=False, indent=2))
    if args.out:
        with open(args.out, "w", encoding="utf-8") as f:
            json.dump(result, f, ensure_ascii=False, indent=2)


if __name__ == "__main__":
    main()
