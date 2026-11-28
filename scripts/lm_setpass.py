#!/usr/bin/env python3
"""Open LiteManager server settings and set the remote-access password.

Also dumps the UIA control tree so the exact control names are known for
follow-up runs. Best-effort: exits non-zero if it can't find a usable field,
but never blocks the pipeline.
"""
import argparse
import os
import subprocess
import sys
import time

import pyautogui
from pywinauto import Desktop


def log(msg):
    print(f"[lm-pass] {msg}", flush=True)


def dump_tree(win, path):
    lines = []

    def walk(ctrl, depth=0):
        if depth > 9:
            return
        try:
            children = ctrl.children()
        except Exception:
            return
        for ch in children:
            try:
                lines.append(
                    "  " * depth
                    + f"{ch.element_info.control_type} | name={ch.window_text()!r} "
                    + f"| auto={ch.automation_id()!r} | class={ch.class_name()!r}"
                )
            except Exception:
                lines.append("  " * depth + "?")
            walk(ch, depth + 1)

    walk(win)
    try:
        with open(path, "w", encoding="utf-8") as fh:
            fh.write("\n".join(lines))
        log(f"UIA dump -> {path} ({len(lines)} nodes)")
    except Exception as exc:  # noqa: BLE001
        log(f"dump failed: {exc}")


def find_settings_window(timeout=60):
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            for w in Desktop(backend="uia").windows():
                try:
                    t = w.window_text().lower()
                    if t and ("litemanager" in t or "lm server" in t or "settings" in t):
                        return w
                except Exception:
                    continue
        except Exception:
            pass
        time.sleep(1)
    return None


def click_labels(win, labels):
    for b in win.descendants(control_type="Button"):
        try:
            name = b.window_text().lower()
        except Exception:
            continue
        if any(lbl in name for lbl in labels):
            try:
                b.click_input()
                log(f"clicked {name!r}")
                return True
            except Exception:
                continue
    return False


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--exe", required=True)
    ap.add_argument("--password", required=True)
    ap.add_argument("--out", required=True)
    a = ap.parse_args()

    try:
        subprocess.Popen([a.exe, "/config"])
        log("launched settings")
    except Exception as exc:  # noqa: BLE001
        log(f"launch failed: {exc}")
        return 1

    win = find_settings_window()
    if not win:
        log("settings window not found")
        return 2

    dump_tree(win, a.out)

    # Try to reveal the password fields (button wording varies by version).
    click_labels(win, ["password", "set pass", "security", "access"])
    time.sleep(1)

    # Community: the security page uses two password edits; fill the first two.
    filled = 0
    try:
        edits = [e for e in win.descendants(control_type="Edit")]
    except Exception:
        edits = []
    for e in edits:
        if filled >= 2:
            break
        try:
            e.set_focus()
            e.type_keys(a.password, with_spaces=True)
            filled += 1
            log("filled a password field")
        except Exception:
            continue

    if filled == 0:
        log("no password field found")
        return 3

    for label in ["OK", "Apply", "Save", "&OK", "&Apply", "&Save"]:
        try:
            b = win.child_window(title=label, control_type="Button")
            if b.exists(timeout=0.5):
                b.click_input()
                log(f"saved via {label}")
                break
        except Exception:
            continue

    try:
        pyautogui.screenshot(os.path.join(os.path.dirname(a.out), "lm_setpass.png"))
    except Exception:
        pass

    return 0


if __name__ == "__main__":
    sys.exit(main())
