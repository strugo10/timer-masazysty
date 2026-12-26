"""Argumenty uruchomienia z zapisaną, wstrzymaną sesją, do zrzutów ekranu: numer timera i wygląd."""
import json
import sys

index, style = sys.argv[1].split("-")
none = {"minutes": 0, "sound": "none"}
preset = {"minutes": 15, "intervals": [none] * 3, "system": "elapsed", "finishPercent": 0, "finishSound": "wibrafon",
          "endsWithAlarm": False, "endSound": "gong", "endRepeats": 1, "keepScreenOn": False}


def data(value):
    return "<" + json.dumps(value, separators=(",", ":")).encode().hex() + ">"


session = {"index": int(index), "preset": preset, "elapsed": 360, "alarmScheduled": False}
presets = [preset | ({"style": style} if number == int(index) else {}) for number in range(10)]
print("-runningSession", data(session), "-presets", data(presets))
