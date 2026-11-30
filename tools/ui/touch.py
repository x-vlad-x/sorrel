#!/usr/bin/env python3
"""touch.py — run ON THE PHONE as root (tools/ui/ui.sh touch ...). Real touch input for UI tests:
a virtual multitouch screen (uinput) that the compositor treats like the panel, so gestures go
through phoc -> Wayland -> GTK -> Gecko exactly like a finger.

  touch.py tap X Y                      coordinates in screen pixels (as in a grim screenshot)
  touch.py hold X Y MS                  long press
  touch.py swipe X1 Y1 X2 Y2 [MS] [HOLD_MS]   finger moves in MS (default 300), optional rest at
                                        the end before lifting (HOLD_MS, e.g. to avoid a fling)
  several gestures in one call: separate them with a comma argument, e.g.
  touch.py tap 100 200 , swipe 300 1200 300 400 250
"""
import sys
import time

from evdev import AbsInfo, UInput, ecodes as e

W, H = 720, 1600


def device():
    caps = {
        e.EV_KEY: [e.BTN_TOUCH],
        e.EV_ABS: [
            (e.ABS_MT_SLOT, AbsInfo(0, 0, 9, 0, 0, 0)),
            (e.ABS_MT_TRACKING_ID, AbsInfo(0, 0, 65535, 0, 0, 0)),
            (e.ABS_MT_POSITION_X, AbsInfo(0, 0, W - 1, 0, 0, 0)),
            (e.ABS_MT_POSITION_Y, AbsInfo(0, 0, H - 1, 0, 0, 0)),
            (e.ABS_X, AbsInfo(0, 0, W - 1, 0, 0, 0)),
            (e.ABS_Y, AbsInfo(0, 0, H - 1, 0, 0, 0)),
        ],
    }
    ui = UInput(caps, name="furifox-test-touch", input_props=[e.INPUT_PROP_DIRECT])
    time.sleep(0.8)  # libinput / phoc pick the device up
    return ui


class Finger:
    def __init__(self, ui):
        self.ui = ui
        self.tid = int(time.time() * 10) % 60000

    def down(self, x, y):
        self.tid += 1
        u = self.ui
        u.write(e.EV_ABS, e.ABS_MT_SLOT, 0)
        u.write(e.EV_ABS, e.ABS_MT_TRACKING_ID, self.tid)
        u.write(e.EV_ABS, e.ABS_MT_POSITION_X, int(x))
        u.write(e.EV_ABS, e.ABS_MT_POSITION_Y, int(y))
        u.write(e.EV_KEY, e.BTN_TOUCH, 1)
        u.write(e.EV_ABS, e.ABS_X, int(x))
        u.write(e.EV_ABS, e.ABS_Y, int(y))
        u.syn()

    def move(self, x, y):
        u = self.ui
        u.write(e.EV_ABS, e.ABS_MT_POSITION_X, int(x))
        u.write(e.EV_ABS, e.ABS_MT_POSITION_Y, int(y))
        u.write(e.EV_ABS, e.ABS_X, int(x))
        u.write(e.EV_ABS, e.ABS_Y, int(y))
        u.syn()

    def up(self):
        u = self.ui
        u.write(e.EV_ABS, e.ABS_MT_TRACKING_ID, -1)
        u.write(e.EV_KEY, e.BTN_TOUCH, 0)
        u.syn()


def run(finger, args):
    cmd, vals = args[0], [float(a) for a in args[1:]]
    if cmd == "tap":
        finger.down(vals[0], vals[1])
        time.sleep(0.06)
        finger.up()
    elif cmd == "hold":
        finger.down(vals[0], vals[1])
        time.sleep(vals[2] / 1000)
        finger.up()
    elif cmd == "swipe":
        x1, y1, x2, y2 = vals[:4]
        ms = vals[4] if len(vals) > 4 else 300
        hold = vals[5] if len(vals) > 5 else 0
        steps = max(4, int(ms / 8))
        finger.down(x1, y1)
        time.sleep(0.03)
        for i in range(1, steps + 1):
            t = i / steps
            finger.move(x1 + (x2 - x1) * t, y1 + (y2 - y1) * t)
            time.sleep(ms / 1000 / steps)
        if hold:
            time.sleep(hold / 1000)
        finger.up()
    elif cmd == "sleep":
        time.sleep(vals[0] / 1000)
    else:
        raise SystemExit(f"unknown gesture {cmd}")
    time.sleep(0.12)


def main():
    argv = sys.argv[1:]
    if not argv:
        raise SystemExit(__doc__)
    groups, cur = [], []
    for a in argv:
        if a == ",":
            groups.append(cur)
            cur = []
        else:
            cur.append(a)
    groups.append(cur)
    ui = device()
    try:
        finger = Finger(ui)
        for g in groups:
            if g:
                run(finger, g)
    finally:
        time.sleep(0.1)
        ui.close()


if __name__ == "__main__":
    main()
