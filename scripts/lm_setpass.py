#!/usr/bin/env python3
"""Set LiteManager's single-password auth via the server settings UI.

Small "LiteManager Server" window -> "Settings for server" dropdown -> Security
-> Change password -> fill Password + Confirm -> OK.

Menu timing is flaky, so navigation retries both mouse and keyboard.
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
    pyautogui.click(int(x * w / 1024), int(y * h / 768), duration=0.2)


def find_title(keyword):
    for w in wins():
        try:
            if keyword in (w.window_text() or "").lower():
                return w
        except Exception:
            continue
    return None


def find_named(win, keys):
    for c in win.descendants():
        try:
            n = (c.window_text() or "").lower()
        except Exception:
            continue
        if any(k in n for k in keys):
            return c
    return None


def edit_list(win):
    out = []
    for c in win.descendants():
        try:
            ct = c.element_info.control_type
            cls = (c.class_name() or "").lower()
        except Exception:
            continue
        if ct == "Edit" or "edit" in cls:
            out.append(c)
    return out


def open_security(shots):
    for attempt in range(5):
        log(f"nav attempt {attempt + 1}")
        pyautogui.press("escape")
        time.sleep(0.5)
        click_scaled(430, 371)   # Settings for server
        time.sleep(1.0)
        click_scaled(430, 399)   # Security
        time.sleep(2.0)
        dlg = find_title("security")
        if dlg:
            return dlg
        pyautogui.press("down")
        pyautogui.press("enter")
        time.sleep(2.0)
        dlg = find_title("security")
        if dlg:
            return dlg
        shot(os.path.join(shots, f"lm_nav_{attempt}.png"))
    return None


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
    time.sleep(6)
    shot(os.path.join(shots, "lm_menu.png"))

    dlg = open_security(shots)
    if dlg is None:
        log("security dialog not found")
        shot(os.path.join(shots, "lm_sec_missing.png"))
        return 2

    log(f"dialog: {dlg.window_text()!r}")
    dump(dlg, a.out)
    shot(os.path.join(shots, "lm_sec_dlg.png"))

    btn = find_named(dlg, ["change password", "change"])
    if btn:
        try:
            btn.click_input()
            log("clicked Change password")
            time.sleep(1.5)
            shot(os.path.join(shots, "lm_change_pw.png"))
        except Exception as exc:  # noqa: BLE001
            log(f"change fail: {exc}")

    target = dlg
    modal = find_title("password")
    if modal is not None and modal != dlg:
        target = modal
        dump(target, a.out.replace(".txt", "_pwdlg.txt"))
        shot(os.path.join(shots, "lm_pwdlg.png"))

    fields = edit_list(target)
    if len(fields) < 2 and target is not dlg:
        fields = edit_list(dlg)
        target = dlg
    log(f"fields: {len(fields)}")
    filled = 0
    for f in fields[:2]:
        try:
            f.set_focus()
            f.type_keys(a.password, with_spaces=True)
            filled += 1
            time.sleep(0.2)
        except Exception:
            continue
    log(f"filled {filled}")
    shot(os.path.join(shots, "lm_sec_filled.png"))

    for lab in ["OK", "&OK", "Apply"]:
        try:
            b = target.child_window(title=lab, control_type="Button")
            if b.exists(timeout=0.4):
                b.click_input()
                log(f"clicked {lab} on {target.window_text()!r}")
                time.sleep(1)
                break
        except Exception:
            continue

    dlg2 = find_title("security")
    if dlg2 is not None:
        try:
            b = dlg2.child_window(title="OK", control_type="Button")
            if b.exists(timeout=0.5):
                b.click_input()
                log("security OK")
        except Exception:
            pass

    time.sleep(1)
    shot(os.path.join(shots, "lm_sec_after.png"))
    return 0 if filled >= 2 else 4


if __name__ == "__main__":
    sys.exit(main())
