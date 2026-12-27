"""Argumenty uruchomienia z zapisaną, wstrzymaną sesją, do zrzutów ekranu: numer timera i wygląd.

Trzeci człon, np. 1-ring-trwa, daje sesję, która właśnie biegnie."""
import json
import sys
import time

index, style, *runs = sys.argv[1].split("-")
none = {"minutes": 0, "sound": "none"}
preset = {"minutes": 15, "intervals": [none] * 3, "system": "elapsed", "finishPercent": 0, "finishSound": "wibrafon",
          "endsWithAlarm": False, "endSound": "gong", "endRepeats": 1, "keepScreenOn": False}


def data(value):
    return "<" + json.dumps(value, separators=(",", ":")).encode().hex() + ">"


session = {"index": int(index), "preset": preset, "elapsed": 360, "alarmScheduled": False}
if runs:
    # Data liczona jak w Swifcie, od początku 2001 roku.
    session["resumed"] = time.time() - 978307200
presets = [preset | ({"style": style} if number == int(index) else {}) for number in range(10)]
print("-runningSession", data(session), "-presets", data(presets))
