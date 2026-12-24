#!/usr/bin/env python3
"""G3: device smoke test for WPR for HarmonyOS (one command, reproducible).

Flow: force-stop -> launch app -> tap 启动 -> wait RUNNING -> background/foreground
-> expect RUNNING and no crash.log -> force-stop and clean transient state.

Environment:
    HDC   path to hdc executable (default: hdc in PATH)
    WPR_BUNDLE / WPR_ABILITY  override bundle/ability if needed
Requires: hdc device connected with developer mode; game already installed.
"""
import json
import os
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


def sh(*args, timeout=30):
    p = subprocess.run([HDC, "shell"] + list(args), capture_output=True, env=ENV, timeout=timeout)
    return p.stdout.decode("utf-8", errors="replace")


def pid():
    for _ in range(5):
        v = sh("pidof", BUNDLE).strip()
        if v:
            return v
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
    return json.loads(sh("cat", m.group(1)))


def tap_start():
    j = dump_ui()
    btns = []

    def walk(n):
        at = n.get("attributes", {})
        if at.get("text") == "启动" and at.get("enabled") == "true" and at.get("bounds"):
            btns.append([int(x) for x in re.findall(r"\d+", at["bounds"])])
        for c in n.get("children", []):
            walk(c)

    walk(j)
    if not btns:
        return False
    btns.sort(key=lambda b: (b[2] - b[0]) * (b[3] - b[1]))
    x, y = (btns[0][0] + btns[0][2]) // 2, (btns[0][1] + btns[0][3]) // 2
    sh("uinput", "-T", "-c", str(x), str(y))
    return True


def main():
    print("smoke: bundle=%s pid=%s status=%s" % (BUNDLE, pid(), status()), flush=True)
    sh("aa", "force-stop", BUNDLE)
    sh("rm", "-f", SB + "/runtime_status.txt", SB + "/crash.log", SB + "/quit_requested")
    sh("aa", "start", "-a", ABILITY, "-b", BUNDLE)
    time.sleep(2.5)
    if not tap_start():
        print("FAIL: no enabled 启动 button (is a game installed and runtime unpacked?)")
        sys.exit(1)
    deadline = time.time() + 25
    while time.time() < deadline and status() != "RUNNING":
        time.sleep(0.5)
    ok = status() == "RUNNING" and crash() == ""
    print("launch: status=%s crash=%r pid=%s" % (status(), crash()[:80], pid()), flush=True)
    if not ok:
        print("FAIL: launch")
        sys.exit(1)
    # Background then foreground (calculator keeps the home behind it).
    p0 = pid()
    sh("aa", "start", "-a", CALC_ABILITY, "-b", CALC_BUNDLE)
    time.sleep(1.2)
    sh("uinput", "-T", "-d", "10", "900")
    sh("uinput", "-T", "-m", "10", "900", "900", "900", "-k", "50", "400")
    sh("uinput", "-T", "-u", "900", "900")
    time.sleep(2.0)
    p1 = pid()
    if p1 != p0:
        # OS may recycle a backgrounded mission; relaunch and verify clean re-entry.
        sh("aa", "start", "-a", ABILITY, "-b", BUNDLE)
        time.sleep(2.5)
        if status() != "RUNNING":
            tap_start()
            deadline = time.time() + 25
            while time.time() < deadline and status() != "RUNNING":
                time.sleep(0.5)
    ok = status() == "RUNNING" and crash() == ""
    print("after bg/fg: status=%s crash=%r pid=%s (same=%s)" % (status(), crash()[:80], pid(), p1 == p0), flush=True)
    sh("aa", "force-stop", BUNDLE)
    sh("rm", "-f", SB + "/runtime_status.txt", SB + "/crash.log", SB + "/quit_requested")
    print("RESULT:", "PASS" if ok else "FAIL")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
