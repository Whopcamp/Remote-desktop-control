#!/usr/bin/env python3
"""Set the LiteManager access password through the server settings UI.

Flow: ROMServer /config shows the tray menu. Click item 1 "Settings for server"
to open the tabbed settings dialog, switch to the "Security" tab, fill the
password fields, apply. Dumps the real dialog tree + screenshots at each step.
"""
import argparse
import os
import subprocess
import sys
import time

import pyautogui
from pywinauto import Desktop


def log(m):
    print(f"[lm-pass] {m}", flush=True)


def wins():
    try:
        return list(Desktop(backend="uia").windows())
    except Exception:
        return []


def dump(win, path):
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


def find_named(win, keys):
    for c in win.descendants():
        try:
            n = (c.window_text() or "").lower()
        except Exception:
            continue
        if any(k in n for k in keys):
            return c
    return None


def find_settings_dialog(menu_title):
    best = None
    for w in wins():
        try:
            t = (w.window_text() or "").lower()
            if not t or t == (menu_title or "").lower():
                continue
            if "setting" in t or "option" in t or "litemanager" in t:
                best = w
        except Exception:
            continue
    return best


def fill_and_ok(win, password):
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
    log(f"filled {filled} edit(s)")
    for label in ["OK", "Apply", "Save", "&OK", "&Apply"]:
        try:
            b = win.child_window(title=label, control_type="Button")
            if b.exists(timeout=0.4):
                b.click_input()
                log(f"applied via {label}")
                break
        except Exception:
            continue
    return filled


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
    time.sleep(5)
    shot(os.path.join(shots, "lm_menu.png"))

    menu_title = None
    for w in wins():
        try:
            if "litemanager server" in (w.window_text() or "").lower():
                menu_title = w.window_text()
                break
        except Exception:
            continue

    # item 1 = "Settings for server" (opens the tabbed settings)
    click_scaled(430, 371)
    time.sleep(4)
    shot(os.path.join(shots, "lm_settings_open.png"))

    dlg = find_settings_dialog(menu_title)
    if dlg is None:
        log("settings dialog not found after item1; trying keyboard")
        pyautogui.press("down")
        pyautogui.press("enter")
        time.sleep(4)
        shot(os.path.join(shots, "lm_settings_open2.png"))
        dlg = find_settings_dialog(menu_title)

    if dlg is None:
        log("no settings dialog")
        return 2

    log(f"dialog: {dlg.window_text()!r}")
    dump(dlg, a.out)
    shot(os.path.join(shots, "lm_settings_dlg.png"))

    # switch to Security tab if present
    tab = find_named(dlg, ["security", "password", "access", "auth"])
    if tab:
        try:
            tab.click_input()
            log("clicked security tab")
            time.sleep(1)
            shot(os.path.join(shots, "lm_security_tab.png"))
            dump(dlg, a.out.replace(".txt", "_sec.txt"))
        except Exception:  # noqa: BLE001
            pass

    filled = fill_and_ok(dlg, a.password)
    time.sleep(1)
    shot(os.path.join(shots, "lm_settings_after.png"))
    return 0 if filled else 4


if __name__ == "__main__":
    sys.exit(main())
