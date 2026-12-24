#!/usr/bin/env python3
"""D6: soak / stability regression for WPR for HarmonyOS (one command per mode).

Modes (all require: device connected, app installed, one game enabled on the home page):
  longrun      keep the game running, sample PSS/pid/status every 30 s (default 60 min)
  launchcycle  launch -> exit (pill + confirm) -> launch again, N times (default 10)
  bgfg         background (calculator) -> swipe back to foreground, N times (default 20)
  touch        high-frequency taps/swipes inside the game area for N minutes (default 10)
  all          longrun + launchcycle + bgfg + touch (durations via flags)

Output: JSON summary on stdout and (with --out) a JSON report file. A markdown report
skeleton can be generated with --markdown.
Exit code 0 only if every executed mode passed (no crash.log, status RUNNING at checks,
no pid restart in launchcycle, no OOM kill evidence in sampled PSS growth).
"""
import argparse
import json
import os
import random
import re
import subprocess
import sys
import time

HDC = os.environ.get("HDC", "hdc")
BUNDLE = os.environ.get("WPR_BUNDLE", "com.rootrd.wpr")
ABILITY = os.environ.get("WPR_ABILITY", "EntryAbility")
CALC_BUNDLE = os.environ.get("WPR_BG_BUNDLE", "com.huawei.hmos.calculator")
CALC_ABILITY = os.environ.get("WPR_BG_ABILITY", "CalculatorAbility")
SB = "/data/app/el2/100/base/%s/haps/entry/files/wpr" % BUNDLE
ENV = dict(os.environ, MSYS_NO_PATHCONV="1")
WRITE = ["uinput", "-T", "-c"]


def sh(*args, timeout=30):
    p = subprocess.run([HDC, "shell"] + list(args), capture_output=True, env=ENV, timeout=timeout)
    return p.stdout.decode("utf-8", errors="replace")


def pid():
    for _ in range(5):
        v = sh("pidof", BUNDLE).strip()
        if v:
            return v.split()[0]
        time.sleep(0.2)
    return ""


def status():
    return sh("cat", SB + "/runtime_status.txt").strip()


def crash():
    out = sh("cat", SB + "/crash.log").strip()
    if "No such file" in out or "not found" in out or "没有那个文件" in out or "不存在" in out:
        return ""
    return out


def dump_ui():
    out = sh("uitest", "dumpLayout")
    m = re.search(r"DumpLayout saved to:(\S+)", out)
    if not m:
        return {}
    try:
        return json.loads(sh("cat", m.group(1)))
    except Exception:
        return {}


def find_texts(node, text):
    res = []

    def walk(n):
        at = n.get("attributes", {}) or {}
        t = (at.get("text") or "") + (at.get("description") or "")
        if text in t and at.get("bounds"):
            b = [int(x) for x in re.findall(r"-?\d+", at["bounds"])]
            if len(b) == 4:
                res.append(((b[0] + b[2]) // 2, (b[1] + b[3]) // 2, (b[2] - b[0]) * (b[3] - b[1]), at.get("enabled") == "true"))
        for c in n.get("children", []) or []:
            walk(c)

    walk(node)
    return res


def tap_text(text, enabled_only=False, topmost=False):
    for _ in range(10):
        pts = find_texts(dump_ui(), text)
        if enabled_only:
            pts = [p for p in pts if p[3]]
        if pts:
            pts.sort(key=lambda p: (p[1] if topmost else 0, p[2]))
            x, y = pts[0][0], pts[0][1]
            sh("uinput", "-T", "-c", str(x), str(y))
            return True
        time.sleep(0.5)
    return False


def start_game(deadline_s=30):
    """Tap an enabled 启动 button and wait for RUNNING.

    A single tap is not enough: the game status flips to EXITED natively slightly before
    the ArkTS side finishes session teardown, so an immediate tap right after exit can
    land while the list is still settling (the launch is then rejected with a toast and
    nothing starts). Verify the tap actually moved the status to STARTING/RUNNING and
    re-tap until the deadline otherwise.
    """
    end = time.time() + deadline_s
    while time.time() < end:
        st = status()
        if st == "RUNNING":
            return True
        if st.startswith("ERROR"):
            return False
        if st == "STARTING":
            time.sleep(0.3)
            continue
        if not tap_text("启动", enabled_only=True):
            time.sleep(0.3)
            continue
        started = False
        for _ in range(10):  # 3 s for the tap to be accepted
            time.sleep(0.3)
            st = status()
            if st in ("STARTING", "RUNNING"):
                started = True
                break
        if not started:
            continue  # tap landed during teardown; retry
    return status() == "RUNNING"


def pss_mb(pid_value):
    out = sh("hidumper", "--mem", pid_value, timeout=40)
    m = re.search(r"Total\s+Pss\s*[:=]\s*([\d.]+)\s*(MB|KB|GB)?", out, re.I) or re.search(r"Pss\s*[:=]\s*([\d.]+)\s*(MB|KB|GB)?", out, re.I)
    if m:
        v, unit = float(m.group(1)), (m.group(2) or "KB").upper()
        return round(v / 1024.0 if unit == "KB" else (v * 1024.0 if unit == "GB" else v), 1)
    vals = [float(x) for x in re.findall(r"^\s*Pss\s*[:=]\s*(\d+)", out, re.M)]
    return round(sum(vals) / 1024.0, 1) if vals else None


def ensure_running():
    """Bring the game back to RUNNING after backgrounding/recycling."""
    time.sleep(1.5)
    if status() == "RUNNING":
        return True
    sh("aa", "start", "-a", ABILITY, "-b", BUNDLE)
    time.sleep(2.5)
    if status() == "RUNNING":
        return True
    return start_game()


def tap_exact(text):
    """Tap a clickable node whose text equals `text` exactly (e.g. dialog buttons)."""
    for _ in range(10):
        pts = []

        def walk(n):
            at = n.get("attributes", {}) or {}
            if at.get("text") == text and at.get("enabled") == "true" and at.get("bounds"):
                b = [int(x) for x in re.findall(r"-?\d+", at["bounds"])]
                if len(b) == 4:
                    pts.append(((b[0] + b[2]) // 2, (b[1] + b[3]) // 2))
            for c in n.get("children", []) or []:
                walk(c)

        walk(dump_ui())
        if pts:
            pts.sort(key=lambda p: -p[1])  # dialog buttons are the lowest on screen
            sh("uinput", "-T", "-c", str(pts[0][0]), str(pts[0][1]))
            return True
        time.sleep(0.4)
    return False


def exit_game():
    """Open the in-game menu (E4), tap 退出游戏, confirm 退出; True once status != RUNNING."""
    if not tap_text("菜单", topmost=True):
        return False
    time.sleep(0.6)
    if not tap_text("退出游戏"):
        return False
    time.sleep(0.7)
    if not tap_exact("退出"):
        return False
    end = time.time() + 15
    while time.time() < end:
        if status() != "RUNNING":
            return True
        time.sleep(0.3)
    return False


def mode_longrun(args):
    t0 = time.time()
    p0 = pid()
    samples = []
    ok = status() == "RUNNING"
    while time.time() - t0 < args.minutes * 60 and ok:
        p = pid()
        samples.append({"t": int(time.time() - t0), "pid": p, "status": status(), "pss_mb": pss_mb(p) if p else None})
        if p != p0 or status() != "RUNNING" or crash():
            ok = False
        time.sleep(30)
    pss = [s["pss_mb"] for s in samples if s["pss_mb"]]
    growth = round(pss[-1] - pss[0], 1) if len(pss) >= 2 else 0.0
    slope = round(growth / max(1.0, (args.minutes)), 2)
    return {"mode": "longrun", "minutes": round((time.time() - t0) / 60.0, 1), "samples": len(samples),
            "pss_first_mb": pss[0] if pss else None, "pss_last_mb": pss[-1] if pss else None,
            "pss_growth_mb": growth, "pss_slope_mb_per_min": slope,
            "ok": ok and growth < 1.0 * max(1, args.minutes)}


def mode_launchcycle(args):
    p0 = pid()
    same_pid = 0
    ok = True
    times = []
    for i in range(args.count):
        t = time.time()
        if not exit_game() or not start_game():
            ok = False
            break
        times.append(int((time.time() - t) * 1000))
        if pid() == p0:
            same_pid += 1
        if crash():
            ok = False
            break
        time.sleep(1.0)
    return {"mode": "launchcycle", "count": args.count, "same_pid": same_pid,
            "avg_cycle_ms": int(sum(times) / len(times)) if times else None, "ok": ok and same_pid == args.count}


def mode_bgfg(args):
    ok = True
    recycled = 0
    p0 = pid()
    for i in range(args.count):
        sh("aa", "start", "-a", CALC_ABILITY, "-b", CALC_BUNDLE)
        time.sleep(1.0)
        sh("uinput", "-T", "-d", "10", "900")
        sh("uinput", "-T", "-m", "10", "900", "900", "900", "-k", "50", "400")
        sh("uinput", "-T", "-u", "900", "900")
        time.sleep(1.5)
        if pid() != p0:
            recycled += 1
        if not ensure_running() or crash():
            ok = False
            print("  bgfg iteration %d failed: status=%s crash=%r" % (i + 1, status(), crash()[:80]), flush=True)
            break
    return {"mode": "bgfg", "count": args.count, "recycled": recycled, "ok": ok}


def mode_touch(args):
    ok = True
    t0 = time.time()
    taps = 0
    random.seed(1)
    # game area: below the title bar / exit pill, inside 2800x1840 logical pixels (scaled by device)
    w, h = 2800, 1840
    while time.time() - t0 < args.minutes * 60:
        x, y = random.randint(w // 5, w * 4 // 5), random.randint(h // 4, h * 4 // 5)
        sh("uinput", "-T", "-c", str(x), str(y))
        taps += 1
        if taps % 25 == 0:
            sh("uinput", "-T", "-d", str(x), str(y))
            sh("uinput", "-T", "-m", str(x), str(y), str(x + 150), str(y + 40), "-k", "80", "120")
            sh("uinput", "-T", "-u", str(x + 150), str(y + 40))
        if taps % 100 == 0 and (status() != "RUNNING" or crash()):
            ok = False
            break
        time.sleep(0.2)
    return {"mode": "touch", "minutes": round((time.time() - t0) / 60.0, 1), "taps": taps, "ok": ok and status() == "RUNNING" and not crash()}


def hilog_errors():
    out = sh("hilog", "-x")
    n = 0
    for line in out.splitlines():
        if " com.rootrd.wpr " in line and (" E " in line or " F " in line):
            n += 1
    return n


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mode", choices=["longrun", "launchcycle", "bgfg", "touch", "all"], default="launchcycle")
    ap.add_argument("--minutes", type=int, default=60, help="longrun duration in minutes")
    ap.add_argument("--touch-minutes", type=int, default=10)
    ap.add_argument("--count", type=int, default=10)
    ap.add_argument("--out", default="")
    ap.add_argument("--markdown", default="", help="write a markdown report to this path")
    args = ap.parse_args()

    sh("aa", "force-stop", BUNDLE)
    sh("rm", "-f", SB + "/runtime_status.txt", SB + "/crash.log", SB + "/quit_requested")
    sh("hilog", "-r")
    sh("aa", "start", "-a", ABILITY, "-b", BUNDLE)
    time.sleep(2.5)
    if not start_game():
        print("FAIL: could not launch game (no enabled 启动 button / runtime not ready?)")
        sys.exit(2)

    results = []
    modes = ["launchcycle", "bgfg", "touch", "longrun"] if args.mode == "all" else [args.mode]
    if args.mode == "all":
        args.minutes = args.minutes if args.minutes < 60 else 60
        args.touch_minutes = args.touch_minutes if args.touch_minutes < 10 else 10
        args.count = args.count if args.count < 10 else 10
    for m in modes:
        print("== soak mode:", m, flush=True)
        if m == "longrun":
            r = mode_longrun(args)
        elif m == "launchcycle":
            r = mode_launchcycle(args)
        elif m == "bgfg":
            r = mode_bgfg(args)
        else:
            r = mode_touch(args)
        results.append(r)
        print(json.dumps(r, ensure_ascii=False), flush=True)

    errs = hilog_errors()
    summary = {"bundle": BUNDLE, "timestamp": time.strftime("%Y-%m-%dT%H:%M:%S"), "modes": results,
               "crash_log": crash()[:200], "hilog_error_lines": errs,
               "ok": all(r["ok"] for r in results) and not crash()}
    print(json.dumps(summary, ensure_ascii=False, indent=2))
    if args.out:
        with open(args.out, "w", encoding="utf-8") as f:
            json.dump(summary, f, ensure_ascii=False, indent=2)
    if args.markdown:
        lines = ["# Soak 运行结果（自动生成）", "", "- 时间：%s" % summary["timestamp"], "- 结果：%s" % ("PASS" if summary["ok"] else "FAIL"),
                 "- hilog ERROR/FATAL 行数：%d" % errs, "", "| 模式 | 结果 | 详情 |", "|---|---|---|"]
        for r in results:
            lines.append("| %s | %s | %s |" % (r["mode"], "PASS" if r["ok"] else "FAIL",
                                                ", ".join("%s=%s" % (k, v) for k, v in r.items() if k not in ("mode", "ok"))))
        with open(args.markdown, "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
    sh("aa", "force-stop", BUNDLE)
    sys.exit(0 if summary["ok"] else 1)


if __name__ == "__main__":
    main()
