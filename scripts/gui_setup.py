#!/usr/bin/env python3
"""Hardened GUI fallback for LiteManager.

Original setup.py = blind absolute-coordinate clicks after a fixed sleep.
This version:
  * waits for real windows instead of sleeping
  * clicks controls by name via UIA, falls back to keyboard navigation
  * bounds every loop
  * screenshots on failure
  * pulls the node ID from clipboard after an actual copy
"""
import argparse
import os
import re
import subprocess
import sys
import time

import pyautogui
import pyperclip

pyautogui.FAILSAFE = True
pyautogui.PAUSE = 0.5

SHOTS = None


def log(msg):
    print(f"[gui] {msg}", flush=True)


def shot(name):
    if not SHOTS:
        return
    os.makedirs(SHOTS, exist_ok=True)
    try:
        pyautogui.screenshot(os.path.join(SHOTS, f"{name}-{int(time.time())}.png"))
    except Exception as exc:  # noqa: BLE001
        log(f"screenshot failed: {exc}")


def wait_for_title(substrings, timeout=90):
    """Return the first window title containing any substring."""
    import pygetwindow as gw
    deadline = time.time() + timeout
    wanted = [s.lower() for s in substrings]
    while time.time() < deadline:
        try:
            for title in gw.getAllTitles():
                if title and any(w in title.lower() for w in wanted):
                    return title
        except Exception:
            pass
        time.sleep(1)
    return None


def activate(title):
    import pygetwindow as gw
    for w in gw.getWindowsWithTitle(title):
        try:
            if w.isMinimized:
                w.restore()
            w.activate()
            return True
        except Exception:
            continue
    return False


def uia_window(title_substr):
    from pywinauto import Desktop
    for win in Desktop(backend="uia").windows():
        try:
            if title_substr.lower() in win.window_text().lower():
                return win
        except Exception:
            continue
    return None


def click_by_name(win, labels, timeout=20):
    """Click the first descendant whose title matches one of labels."""
    import pywinauto
    deadline = time.time() + timeout
    pattern = "^(" + "|".join(re.escape(x) for x in labels) + ")$"
    while time.time() < deadline:
        for label in labels:
            try:
                ctrl = win.child_window(title_re=f".*{re.escape(label)}.*", found_index=0)
                if ctrl.exists(timeout=0.3):
                    ctrl.click_input()
                    log(f"clicked '{label}'")
                    return True
            except Exception:
                continue
        time.sleep(0.5)
    return False


def press_enter():
    pyautogui.press("enter")


def type_text(text):
    pyautogui.write(text, interval=0.03)


def click_through_installer(title, max_steps=40):
    """Cycle Next/Agree/Install/Finish, bounded."""
    activate(title)
    time.sleep(1)
    labels = ["Next", "I Agree", "Agree", "Accept", "Install", "Finish", "OK"]
    done = 0
    for _ in range(max_steps):
        win = uia_window(title)
        if not win:
            break
        if click_by_name(win, labels, timeout=1):
            done += 1
            time.sleep(0.8)
            continue
        # fallback: native keyboard path for standard MSI wizard
        press_enter()
        time.sleep(0.8)
    log(f"installer steps executed: {done}")
    return done


def find_exe(names, roots):
    for root in roots:
        if not os.path.isdir(root):
            continue
        for dirpath, _dirs, files in os.walk(root):
            for f in files:
                if f.lower() in [n.lower() for n in names]:
                    return os.path.join(dirpath, f)
    return None


def copy_node_id(title_exe):
    """Launch LiteManager, click connect, copy the node id from clipboard."""
    try:
        subprocess.Popen([title_exe])
    except Exception as exc:  # noqa: BLE001
        log(f"launch failed: {exc}")
        return None

    title = wait_for_title(["LiteManager"], timeout=60)
    if not title:
        log("LiteManager app window not found")
        shot("app-missing")
        return None

    activate(title)
    time.sleep(1.5)

    win = uia_window(title)
    if win:
        click_by_name(win, ["Connect", "Start", "OK"], timeout=10)
        time.sleep(1)

    # select all + copy within the focused control
    pyautogui.hotkey("ctrl", "a")
    time.sleep(0.3)
    pyautogui.hotkey("ctrl", "c")
    time.sleep(0.5)

    clip = (pyperclip.paste() or "").strip()
    match = re.search(r"\d{6,}", clip)
    if match:
        log(f"node id from clipboard: {match.group(0)}")
        return match.group(0)

    log(f"clipboard had no id: {clip!r}")
    shot("no-id")
    return None


def configure_options():
    """Auto-connect + timeout, best effort, never fatal."""
    try:
        win = uia_window("LiteManager")
        if not win:
            return
        click_by_name(win, ["Options", "Settings", "Preferences"], timeout=6)
        time.sleep(0.8)
        # leave defaults if controls are not discoverable
    except Exception as exc:  # noqa: BLE001
        log(f"configure_options: {exc}")


def run(msi, password, out_path):
    roots = [
        r"C:\Program Files (x86)\LiteManager Pro - Server",
        r"C:\Program Files\LiteManager Pro - Server",
        r"C:\Program Files (x86)\LiteManager",
        r"C:\Program Files\LiteManager",
    ]
    app = None

    if msi and os.path.isfile(msi):
        log(f"launching installer: {msi}")
        os.startfile(msi)  # noqa: S606
        title = wait_for_title(["LiteManager"], timeout=60)
        if title:
            click_through_installer(title)
        else:
            log("installer window not seen")
            shot("installer-missing")

    app = find_exe(["litemanager.exe", "lmclient.exe"], roots)
    if not app:
        app = find_exe(["litemanager.exe"], [r"C:\Program Files (x86)", r"C:\Program Files"])
    if not app:
        log("app exe not found")
        shot("app-not-found")
        return 1

    node_id = copy_node_id(app)
    configure_options()

    if not node_id:
        return 2

    with open(out_path, "w", encoding="utf-8") as fh:
        fh.write(node_id + "\n")
    log(f"wrote id -> {out_path}")
    return 0


def main():
    global SHOTS
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["litemanager"])
    ap.add_argument("--msi", default="")
    ap.add_argument("--password", default="")
    ap.add_argument("--out", required=True)
    ap.add_argument("--shots", default="")
    args = ap.parse_args()
    SHOTS = args.shots

    if args.mode == "litemanager":
        sys.exit(run(args.msi, args.password, args.out))


if __name__ == "__main__":
    main()
