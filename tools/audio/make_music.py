"""Placeholder chiptune music, synthesized (no samples): writes seamless loops to art/audio/.

    python tools/audio/make_music.py

Tracks:
  music_menu.wav    D minor, 96 bpm, 16 bars: calm, adventurous (home and menus)
  music_battle.wav  A minor, 150 bpm, 16 bars: driving (matches)

Voices: pulse lead, triangle bass, thin pulse arpeggio, noise drums. Notes that ring past
the loop end are wrapped onto the start, so the loop has no click. 22050 Hz mono 16-bit;
Godot compresses it on import (QOA). Client code sets the loop (Sfx.music()).
"""
from __future__ import annotations

import wave
from pathlib import Path

import numpy as np

RATE = 22050
OUT = Path(__file__).resolve().parents[2] / "art" / "audio"
H = "-"  # hold the previous note
R = None  # rest


def midi_hz(n: int) -> float:
    return 440.0 * 2 ** ((n - 69) / 12)


def pulse(f: float, n: int, duty: float) -> np.ndarray:
    ph = (np.arange(n) * f / RATE) % 1.0
    return np.where(ph < duty, 1.0, -1.0)


def tri(f: float, n: int) -> np.ndarray:
    ph = (np.arange(n) * f / RATE) % 1.0
    return 4.0 * np.abs(ph - 0.5) - 1.0


def env(n: int, a: float = 0.005, d: float = 0.08, s: float = 0.6, r: float = 0.06) -> np.ndarray:
    """ADSR over n samples of note-on, plus r seconds of release after it."""
    an, dn, rn = int(a * RATE), int(d * RATE), int(r * RATE)
    e = np.full(n + rn, s)
    e[:an] = np.linspace(0, 1, an, endpoint=False) if an else e[:an]
    e[an:an + dn] = np.linspace(1, s, len(e[an:an + dn]))
    e[n:] = np.linspace(e[n - 1] if n else s, 0, rn)
    return e


class Track:
    def __init__(self, bpm: float, bars: int):
        self.step = 60.0 / bpm / 2  # one eighth note, seconds
        self.bars = bars
        self.length = int(round(self.step * 8 * bars * RATE))
        self.buf = np.zeros(self.length + RATE * 2)
        self.rng = np.random.default_rng(7)

    def at(self, eighth: float) -> int:
        return int(round(eighth * self.step * RATE))

    def add(self, start: int, wave_: np.ndarray, vol: float) -> None:
        self.buf[start:start + len(wave_)] += wave_ * vol

    def line(self, notes: list, voice: str, vol: float, octave: int = 0, sub: int = 1, **e) -> None:
        """A part as a list of per-step entries (MIDI note, H to hold, R rest); `sub` steps per eighth."""
        i = 0
        while i < len(notes):
            n = notes[i]
            if n is None or n == H:
                i += 1
                continue
            j = i + 1
            while j < len(notes) and notes[j] == H:
                j += 1
            ln = self.at((j - i) / sub)
            f = midi_hz(n + 12 * octave)
            ee = env(ln, **e)
            m = len(ee)
            if voice == "lead":
                # 25% pulse; held notes get a delayed vibrato.
                vib = 1 + 0.004 * np.sin(np.arange(m) / RATE * 2 * np.pi * 5.5) * np.clip(np.arange(m) / RATE - 0.15, 0, 1)
                w = np.where((np.cumsum(f * vib / RATE) % 1.0) < 0.25, 1.0, -1.0)
            elif voice == "arp":
                w = pulse(f, m, 0.125)
            elif voice == "sq":
                w = pulse(f, m, 0.5)
            else:
                w = tri(f, m)
            self.add(self.at(i / sub), w * ee, vol)
            i = j

    def drum(self, pattern: str, vol: float, bars: int) -> None:
        """Per-16th pattern over one bar ('k' kick, 's' snare, 'h' hat, '.' rest), repeated."""
        for b in range(bars):
            for i, c in enumerate(pattern):
                t = self.at(b * 8 + i / 2)
                if c == "k":
                    n = int(0.12 * RATE)
                    f = np.linspace(140, 45, n)
                    w = np.sin(2 * np.pi * np.cumsum(f) / RATE) * np.linspace(1, 0, n) ** 2
                    self.add(t, w, vol * 1.1)
                elif c == "s":
                    n = int(0.14 * RATE)
                    w = self.rng.uniform(-1, 1, n) * np.linspace(1, 0, n) ** 2.5
                    self.add(t, w, vol * 0.7)
                elif c == "h":
                    n = int(0.03 * RATE)
                    w = self.rng.uniform(-1, 1, n) * np.linspace(1, 0, n)
                    self.add(t, np.diff(w, prepend=0), vol * 0.35)

    def save(self, name: str, peak: float = 0.7) -> None:
        out = self.buf[:self.length].copy()
        tail = self.buf[self.length:]
        out[:len(tail)] += tail[:self.length]  # wrap the ring-out onto the start
        out *= peak / max(1e-9, np.abs(out).max())
        OUT.mkdir(parents=True, exist_ok=True)
        with wave.open(str(OUT / name), "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(RATE)
            w.writeframes((out * 32767).astype("<i2").tobytes())
        print(name, "%.1f s" % (self.length / RATE))


def chords_to_parts(chords: list, bass_pattern: list, arp_pattern: list) -> tuple:
    """Bass and arpeggio lines (per 16th) from one chord (root MIDI, third, fifth) per bar."""
    bass, arp = [], []
    for c in chords:
        root = c[0]
        bass += [R if p is None else (H if p == H else root + p) for p in bass_pattern]
        arp += [c[p % 3] + 12 * (p // 3) for p in arp_pattern]
    return bass, arp


def menu() -> None:
    t = Track(96, 16)
    Dm, Bb, F, C, Gm, A = (50, 53, 57), (46, 50, 53), (41, 45, 48), (48, 52, 55), (43, 46, 50), (45, 49, 52)
    chords = [Dm, Bb, F, C, Dm, Bb, F, C, Gm, Bb, F, A, Dm, Bb, F, C]
    p1 = [69, H, H, 74, 72, H, 69, H,  65, H, H, 67, 69, H, 70, 69,  65, H, 69, H, 72, H, H, 69,  67, H, H, H, 64, H, 67, H]
    p2 = p1[:24] + [72, H, 70, H, 69, H, H, H]
    p3 = [74, H, H, 70, 67, H, 70, H,  74, H, 77, H, 74, H, 72, H,  72, H, 69, H, 65, H, 69, 72,  76, H, H, H, 73, H, H, H]
    p4 = p1[:24] + [64, H, H, H, 67, H, H, H]
    t.line(p1 + p2 + p3 + p4, "lead", 0.22, d=0.15, s=0.55, r=0.12)
    bass, arp = chords_to_parts(chords, [0, H, H, H, H, H, 12, H, 0, H, H, H, 7, H, H, H],
                                [3, 4, 5, 4, 3, 4, 5, 4, 3, 4, 5, 4, 3, 4, 5, 4])
    t.line(bass, "bass", 0.35, sub=2, octave=-1, d=0.2, s=0.8, r=0.05)
    t.line(arp, "arp", 0.06, sub=2, d=0.05, s=0.3, r=0.03)
    t.drum("k.......k.......", 0.25, 16)
    t.drum("....h.......h...", 0.25, 16)
    t.save("music_menu.wav")


def battle() -> None:
    t = Track(150, 16)
    Am, F, C, G, E = (45, 48, 52), (41, 45, 48), (48, 52, 55), (43, 47, 50), (40, 44, 47)
    chords = [Am, F, C, G, Am, F, G, E] * 2
    a = [69, H, 72, H, 76, H, 74, 72,  69, H, H, H, 65, 67, 69, H,  67, H, 72, H, 76, H, 79, H,  77, 76, 74, H, 71, H, 67, H]
    b = [69, H, 72, H, 76, H, 81, H,  79, 77, 76, H, 72, H, 69, H,  71, H, 74, H, 79, H, 77, 74,  76, H, H, H, 68, H, 71, H]
    t.line(a + b + a + [n + 12 if isinstance(n, int) else n for n in b[:24]] + [88, H, H, H, H, H, R, R],
           "lead", 0.2, d=0.06, s=0.6, r=0.05)
    bass, arp = chords_to_parts(chords, [0, 0, 12, 0, 0, 0, 12, 0, 0, 0, 12, 0, 0, 7, 12, 7],
                                [0, 1, 2, 3, 2, 1, 0, 1, 2, 3, 4, 3, 2, 1, 2, 3])
    t.line(bass, "sq", 0.16, sub=2, octave=-1, d=0.04, s=0.5, r=0.02)
    t.line(arp, "arp", 0.05, sub=2, octave=1, d=0.03, s=0.25, r=0.02)
    t.drum("k...s..kk.k.s...", 0.45, 16)
    t.drum("h.h.h.h.h.h.h.hh", 0.4, 16)
    t.save("music_battle.wav")


if __name__ == "__main__":
    menu()
    battle()
