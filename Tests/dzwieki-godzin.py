"""Tworzy uderzenia zegara na pięć i dziesięć godzin z uderzenia na jedną godzinę (numpy).

Pięć to dwie szybkie nuty w dół, dziesięć to trzy w górę. Pliki z literą k mają pełne wybrzmienie, bo kończą wybijanie.
"""
import wave
import numpy as np

FOLDER = "App/Sounds/zegar-"
NOTES = {"5": [2, 1.5], "10": [1.5, 2, 2.5]}
GAPS = {"kominkowy": 0.2, "kuranty": 0.26, "kukulka": 0.44, "kalimba": 0.18, "elektroniczny": 0.15}


def read(name):
    with wave.open(f"{FOLDER}{name}.wav") as file:
        return np.frombuffer(file.readframes(file.getnframes()), "<i2").astype(float), file.getframerate()


for style, gap in GAPS.items():
    beat, rate = read(style + "-b")
    ring, _ = read(style + "-k")
    for name, notes in NOTES.items():
        mix = np.zeros(int(gap * rate) * (len(notes) - 1) + len(ring))
        for index, ratio in enumerate(notes):
            note = np.interp(np.arange(0, len(ring) - 1, ratio), np.arange(len(ring)), ring)
            start = int(gap * rate) * index
            mix[start:start + len(note)] += note * (1 if index == len(notes) - 1 else 0.8)
        mix *= np.abs(beat).max() / np.abs(mix).max()
        short = int(gap * rate) * (len(notes) - 1) + len(beat)
        for suffix, length in [("", short), ("k", len(mix))]:
            part = mix[:length].copy()
            fade = min(len(part), int(0.03 * rate))
            part[-fade:] *= np.linspace(1, 0, fade)
            with wave.open(f"{FOLDER}{style}-{name}{suffix}.wav", "wb") as file:
                file.setnchannels(1)
                file.setsampwidth(2)
                file.setframerate(rate)
                file.writeframes(part.round().astype("<i2").tobytes())
