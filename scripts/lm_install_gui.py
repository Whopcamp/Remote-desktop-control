#!/usr/bin/env python3
"""Drive the LiteManager server MSI through its GUI wizard and set the
remote-access password on the security page.

The silent `/qn` install skips that page, so no password gets stored. This
replays the wizard, types the password twice, confirms, and finishes.
Screenshots every step into --shots for debugging.
"""
import argparse
import os
import subprocess
import sys
import time

import pyautogui

pyautogui.FAILSAFE = True
pyautogui.PAUSE = 0.4

SHOTS = None


def log(msg):
    print(f"[lm-gui] {msg}", flush=True)


def shot(name):
    if not SHOTS:
        return
    os.makedirs(SHOTS, exist_ok=True)
    try:
        pyautogui.screenshot(os.path.join(SHOTS, f"{name}.png"))
    except Exception:
        pass


def click(x, y, wait=1.2):
    pyautogui.click(x, y, duration=0.3)
    time.sleep(wait)


def main():
    global SHOTS
    ap = argparse.ArgumentParser()
    ap.add_argument("--msi", required=True)
    ap.add_argument("--password", required=True)
    ap.add_argument("--shots", default="")
    a = ap.parse_args()
    SHOTS = a.shots

    log(f"launching {a.msi}")
    os.startfile(a.msi)  # noqa: S606
    time.sleep(12)
    shot("01-start")

    # wizard: next -> accept terms -> next x3 -> install
    click(610, 531); shot("02-next")
    click(286, 459); shot("03-accept")
    click(610, 531); shot("04-next")
    click(610, 531); shot("05-next")
    click(610, 531); shot("06-next")
    click(610, 531, wait=8); shot("07-installed")

    # security / password page
    pyautogui.click(387, 253, duration=0.3)
    time.sleep(0.4)
    pyautogui.write(a.password, interval=0.03)
    time.sleep(0.4)
    pyautogui.click(387, 298, duration=0.3)
    time.sleep(0.4)
    pyautogui.write(a.password, interval=0.03)
    time.sleep(0.4)
    shot("08-pass-typed")
    click(564, 598, wait=4); shot("09-pass-ok")

    # finish
    click(610, 531, wait=5); shot("10-finish")
    log("wizard done")
    return 0


if __name__ == "__main__":
    sys.exit(main())
