"""Generate the workout cue sounds in assets/sounds/ (16-bit mono WAV).

Run with: python3 tool/make_sounds.py. Made from scratch, so there are no third-party
sound licenses to track.
"""

import math
import struct
import wave
from pathlib import Path

RATE = 44100
VOLUME = 0.6
OUT = Path(__file__).parent.parent / "assets" / "sounds"


def tone(freq: float, ms: int, gap_ms: int = 0) -> list[float]:
    n = int(RATE * ms / 1000)
    fade = int(RATE * 0.006)  # 6 ms fades avoid clicks
    samples = []
    for i in range(n):
        envelope = min(1.0, i / fade, (n - i) / fade)
        samples.append(VOLUME * envelope * math.sin(2 * math.pi * freq * i / RATE))
    return samples + [0.0] * int(RATE * gap_ms / 1000)


def write(name: str, samples: list[float]) -> None:
    with wave.open(str(OUT / f"{name}.wav"), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(RATE)
        f.writeframes(b"".join(struct.pack("<h", int(s * 32767)) for s in samples))


SOUNDS = {
    # The last three seconds of any countdown.
    "tick": tone(880, 90),
    # Go: a hold starts, or a rest is over.
    "go": tone(1320, 380),
    # Switch sides: two quick beeps.
    "switch": tone(990, 110, gap_ms=70) + tone(990, 110),
    # Rest: a falling pair.
    "rest": tone(660, 160, gap_ms=40) + tone(440, 260),
    # A round is over: the rest pair, twice.
    "round": tone(660, 120, 30) + tone(440, 160, 90) + tone(660, 120, 30) + tone(440, 220),
    # A block is over: a step up a fifth, held.
    "block": tone(523, 180, 40) + tone(784, 520),
    # Workout complete: a rising major arpeggio.
    "finished": tone(523, 140, 30) + tone(659, 140, 30) + tone(784, 140, 30) + tone(1047, 420),
}

if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    for name, samples in SOUNDS.items():
        write(name, samples)
        print(f"{name}.wav  {len(samples) / RATE * 1000:.0f} ms")
