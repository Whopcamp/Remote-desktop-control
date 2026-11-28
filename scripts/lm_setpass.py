#!/usr/bin/env python3
"""Set the LiteManager server access password via its tray menu.

ROMServer /config shows the server tray menu. We click "Security", which opens
the security settings where the access password lives. Dumps + screenshots
every step so the run is debuggable.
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


def wins():
    try:
        return list(Desktop(backend="uia").windows())
    except Exception:
        return []


def dump_tree(win, path):
    lines = []

    def walk(c, d=0):
        if d > 11:
            return
        try:
            kids = c.children()
        except Exception:
            return
        for ch in kids:
            try:
                lines.append(
                    "  " * d
                    + f"{ch.element_info.control_type} | name={ch.window_text()!r} "
                    + f"| auto={ch.automation_id()!r} | class={ch.class_name()!r}"
                )
            except Exception:
                lines.append("  " * d + "?")
            walk(ch, d + 1)

    walk(win)
    try:
        with open(path, "w", encoding="utf-8") as fh:
            fh.write("\n".join(lines))
        log(f"dump {len(lines)} -> {path}")
    except Exception as exc:  # noqa: BLE001
        log(f"dump fail {exc}")


def shot(path):
    try:
        os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
        pyautogui.screenshot(path)
        log(f"shot {path}")
    except Exception as exc:  # noqa: BLE001
        log(f"shot fail {exc}")


def click_scaled(x, y):
    w, h = pyautogui.size()
    pyautogui.click(int(x * w / 1024), int(y * h / 768), duration=0.25)


def fill_password(win, password):
    filled = 0
    for c in win.descendants():
        try:
            ct = c.element_info.control_type
            cls = (c.class_name() or "").lower()
        except Exception:
            continue
        if ct == "Edit" or "edit" in cls:
            try:
                c.set_focus()
                c.type_keys(password, with_spaces=True)
                filled += 1
            except Exception:
                continue
            if filled >= 2:
                break
    return filled


def click_ok(win):
    for label in ["OK", "Apply", "Save", "&OK", "&Apply"]:
        try:
            b = win.child_window(title=label, control_type="Button")
            if b.exists(timeout=0.4):
                b.click_input()
                log(f"applied via {label}")
                return True
        except Exception:
            continue
    return False


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--exe", required=True)
    ap.add_argument("--password", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--shots", default="")
    a = ap.parse_args()
    shots = a.shots or (os.path.dirname(a.out) or ".")
    os.makedirs(shots, exist_ok=True)

    subprocess.Popen([a.exe, "/config"])
    time.sleep(4)
    shot(os.path.join(shots, "lm_menu.png"))

    # "Security" is the 2nd item in the tray menu (menu is ~centered, 1024x768 ref).
    click_scaled(430, 399)
    time.sleep(3)
    shot(os.path.join(shots, "lm_security.png"))

    # find the security dialog: any window from our process that is not the menu
    dlg = None
    for w in wins():
        try:
            t = (w.window_text() or "").lower()
            if any(k in t for k in ["security", "litemanager", "setting", "password", "access"]):
                dlg = w
        except Exception:
            continue
    if dlg is None:
        # fallback: click the first menu item "Settings for server", then Security
        click_scaled(430, 371)
        time.sleep(2)
        click_scaled(430, 399)
        time.sleep(3)
        shot(os.path.join(shots, "lm_security2.png"))
        for w in wins():
            try:
                if "security" in (w.window_text() or "").lower():
                    dlg = w
            except Exception:
                continue

    if dlg is None:
        log("security dialog not found")
        dump_tree(wins()[-1] if wins() else None, a.out) if False else None
        return 2

    log(f"dialog: {dlg.window_text()!r}")
    dump_tree(dlg, a.out)
    shot(os.path.join(shots, "lm_security_dlg.png"))

    filled = fill_password(dlg, a.password)
    log(f"filled {filled} edit(s)")
    click_ok(dlg)
    time.sleep(1)
    shot(os.path.join(shots, "lm_security_after.png"))
    return 0 if filled else 4


if __name__ == "__main__":
    sys.exit(main())
