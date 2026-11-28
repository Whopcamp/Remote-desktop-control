#!/usr/bin/env python3
"""Open the LiteManager server settings and set the access password.

Clicks "Settings for server", dumps the settings dialog's control tree,
screenshots it, then tries to fill the password fields and apply.
Always dumps/screenshots even on failure so the next pass is deterministic.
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


def all_windows():
    try:
        return list(Desktop(backend="uia").windows())
    except Exception:
        return []


def dump_tree(win, path):
    lines = []

    def walk(ctrl, depth=0):
        if depth > 11:
            return
        try:
            kids = ctrl.children()
        except Exception:
            return
        for ch in kids:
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
        log(f"dump {len(lines)} -> {path}")
    except Exception as exc:  # noqa: BLE001
        log(f"dump fail {exc}")


def find_named(win, keywords):
    for c in win.descendants():
        try:
            n = (c.window_text() or "").lower()
        except Exception:
            continue
        if any(k in n for k in keywords):
            return c
    return None


def shot(path):
    try:
        os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
        pyautogui.screenshot(path)
    except Exception as exc:  # noqa: BLE001
        log(f"shot fail {exc}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--exe", required=True)
    ap.add_argument("--password", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--shots", default="")
    a = ap.parse_args()
    shots = a.shots or (os.path.dirname(a.out) or ".")
    os.makedirs(shots, exist_ok=True)

    proc = subprocess.Popen([a.exe, "/config"])
    time.sleep(5)

    win = None
    for w in all_windows():
        try:
            if w.process_id() == proc.pid:
                win = w
                break
        except Exception:
            continue
    if win is None:
        for w in all_windows():
            if find_named(w, ["settings for server"]):
                win = w
                break
    if win is None:
        log("server window not found")
        shot(os.path.join(shots, "lm_no_window.png"))
        return 2

    dump_tree(win, a.out)

    btn = find_named(win, ["settings for server"])
    if btn:
        try:
            btn.click_input()
            log("clicked Settings for server")
            time.sleep(3)
        except Exception as exc:  # noqa: BLE001
            log(f"click settings fail: {exc}")

    # locate the settings dialog (new window)
    dlg = None
    for w in all_windows():
        try:
            if w == win:
                continue
            t = (w.window_text() or "").lower()
            if t and ("setting" in t or "server" in t or "option" in t):
                dlg = w
        except Exception:
            continue
    if dlg is None:
        log("settings dialog not found")
        shot(os.path.join(shots, "lm_no_dialog.png"))
        return 3

    log(f"settings dialog: {dlg.window_text()!r}")
    dump_tree(dlg, a.out.replace(".txt", "_dlg.txt"))
    shot(os.path.join(shots, "lm_settings.png"))

    tab = find_named(dlg, ["security", "password", "access", "users", "auth"])
    if tab:
        try:
            tab.click_input()
            log("clicked security/password tab")
            time.sleep(1)
            shot(os.path.join(shots, "lm_settings_tab.png"))
        except Exception:  # noqa: BLE001
            pass

    filled = 0
    for c in dlg.descendants():
        try:
            ct = c.element_info.control_type
            cls = (c.class_name() or "").lower()
        except Exception:
            continue
        if ct == "Edit" or "edit" in cls:
            try:
                c.set_focus()
                c.type_keys(a.password, with_spaces=True)
                filled += 1
                time.sleep(0.2)
            except Exception:
                continue
            if filled >= 2:
                break

    log(f"filled {filled} edit(s)")
    for label in ["OK", "Apply", "Save", "&OK", "&Apply"]:
        try:
            b = dlg.child_window(title=label, control_type="Button")
            if b.exists(timeout=0.4):
                b.click_input()
                log(f"applied via {label}")
                break
        except Exception:
            continue

    shot(os.path.join(shots, "lm_settings_after.png"))
    return 0 if filled else 4


if __name__ == "__main__":
    sys.exit(main())
