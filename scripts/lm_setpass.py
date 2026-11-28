#!/usr/bin/env python3
"""Open LiteManager Server -> Security, set the single-password auth password.

The tray menu opens with ROMServer /config. Down+Enter selects "Security",
which opens the dialog with Password / Confirm password + Change password.
We click Change password, fill both fields, and OK.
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


def find_title(keyword):
    for w in wins():
        try:
            t = (w.window_text() or "").lower()
            if keyword in t:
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


def edits(win):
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


def type_into(ctrl, text):
    try:
        ctrl.set_focus()
        ctrl.type_keys(text, with_spaces=True)
        return True
    except Exception:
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
    time.sleep(5)
    shot(os.path.join(shots, "lm_menu.png"))

    # menu -> Security (2nd item): down + enter
    pyautogui.press("down")
    time.sleep(0.4)
    pyautogui.press("enter")
    time.sleep(3)

    dlg = find_title("security")
    if dlg is None:
        pyautogui.press("enter")
        time.sleep(3)
        dlg = find_title("security")
    if dlg is None:
        log("security dialog not found")
        shot(os.path.join(shots, "lm_sec_missing.png"))
        return 2

    log(f"dialog: {dlg.window_text()!r}")
    dump(dlg, a.out)
    shot(os.path.join(shots, "lm_sec_dlg.png"))

    # enable/launch password change
    btn = find_named(dlg, ["change password", "change"])
    if btn:
        try:
            btn.click_input()
            log("clicked Change password")
            time.sleep(1.5)
            shot(os.path.join(shots, "lm_change_pw.png"))
        except Exception as exc:  # noqa: BLE001
            log(f"change fail: {exc}")

    # a small modal may open; otherwise fields are on the Security dialog
    target = dlg
    modal = find_title("password")
    if modal is not None and modal != dlg:
        target = modal
        dump(target, a.out.replace(".txt", "_pwdlg.txt"))
        shot(os.path.join(shots, "lm_sec_pwdlg.png"))

    fields = edits(target)
    if len(fields) < 2 and target is not dlg:
        fields = edits(dlg)
        target = dlg
    log(f"edit fields: {len(fields)}")
    filled = 0
    for f in fields[:2]:
        if type_into(f, a.password):
            filled += 1
            time.sleep(0.2)
    log(f"filled {filled}")
    shot(os.path.join(shots, "lm_sec_filled.png"))

    # OK on the active dialog, then OK on Security if still open
    for lab in ["OK", "Apply", "&OK"]:
        try:
            b = target.child_window(title=lab, control_type="Button")
            if b.exists(timeout=0.4):
                b.click_input()
                log(f"{target.window_text()!r} -> {lab}")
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
                log("security -> OK")
        except Exception:
            pass

    time.sleep(1)
    shot(os.path.join(shots, "lm_sec_after.png"))
    return 0 if filled >= 2 else 4


if __name__ == "__main__":
    sys.exit(main())
