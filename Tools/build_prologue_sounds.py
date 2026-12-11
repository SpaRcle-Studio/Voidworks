"""Synthesizes sounds of the prologue: Resources/Voidworks/Audio/Prologue/*.wav (mono, 16 bit)

    python Tools/build_prologue_sounds.py

Loops are built from a periodic spectrum, so their ends meet without a click."""

import os
import wave

import numpy as np

OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "Voidworks", "Audio", "Prologue")
RATE = 44100


def Time(seconds):
    return np.arange(int(seconds * RATE)) / RATE


def Noise(seconds, low, high, seed, slope=0.0):
    """Periodic noise of the band low..high Hz, slope - dB per octave"""
    count = int(seconds * RATE)
    frequencies = np.fft.rfftfreq(count, 1.0 / RATE)
    rng = np.random.default_rng(seed)
    amplitude = np.where((frequencies >= low) & (frequencies <= high), 1.0, 0.0)
    amplitude *= np.power(np.maximum(frequencies, 1.0) / max(low, 1.0), slope / 6.02)
    signal = np.fft.irfft(amplitude * np.exp(2j * np.pi * rng.random(len(frequencies))), count)
    return signal / np.max(np.abs(signal))


def Wobble(seconds, rate, depth, seed):
    """A slow periodic change of loudness, 1 - depth .. 1"""
    noise = Noise(seconds, 0.5 / seconds, rate, seed)
    return 1.0 - depth * (0.5 + 0.5 * noise)


def Envelope(seconds, points):
    times, values = zip(*points)
    return np.interp(Time(seconds), times, values)


def Save(name, signal, peak):
    os.makedirs(OUTPUT, exist_ok=True)
    data = (np.clip(signal / np.max(np.abs(signal)) * peak, -1.0, 1.0) * 32767.0).astype("<i2")
    with wave.open(os.path.join(OUTPUT, name + ".wav"), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes(data.tobytes())
    print(f"{name}: {len(signal) / RATE:.1f} s")


def Hum():
    """The body of the capsule"""
    t = Time(8.0)
    tones = np.sin(2 * np.pi * 48 * t) + 0.5 * np.sin(2 * np.pi * 96.125 * t) + 0.22 * np.sin(2 * np.pi * 144.25 * t) + 0.1 * np.sin(2 * np.pi * 385.5 * t)
    return tones * Wobble(8.0, 0.6, 0.3, 1) + 0.5 * Noise(8.0, 30, 700, 2, -5)


def Breath():
    inhale = Noise(5.0, 500, 4200, 3, -3) * Envelope(5.0, [(0.0, 0.0), (0.2, 0.1), (1.0, 0.8), (1.5, 0.0), (5.0, 0.0)])
    exhale = Noise(5.0, 250, 2400, 4, -4) * Envelope(5.0, [(0.0, 0.0), (1.9, 0.0), (2.3, 1.0), (3.0, 0.45), (4.2, 0.0), (5.0, 0.0)])
    return inhale + exhale


def Launch():
    """The catapult: the pitch of the coils rises with the speed, then nothing but the body"""
    t = Time(6.0)
    frequency = 45 + 620 * np.clip(t / 3.5, 0, 1) ** 1.6
    phase = 2 * np.pi * np.cumsum(frequency) / RATE
    envelope = Envelope(6.0, [(0.0, 0.0), (0.15, 0.6), (3.4, 1.0), (3.6, 0.12), (6.0, 0.0)])
    coils = np.sign(np.sin(phase * 0.12)) * 0.25 + 1.0
    return (0.5 * np.sin(phase) + 0.25 * np.sin(phase * 2.01) + 1.1 * Noise(6.0, 25, 260, 5, -4)) * coils * envelope


def Entry():
    seconds = 18.0
    roar = Noise(seconds, 30, 900, 6, -4) * Wobble(seconds, 9.0, 0.5, 7) + 0.25 * Noise(seconds, 900, 6000, 8, -4) * Wobble(seconds, 14.0, 0.8, 9)
    return roar * Envelope(seconds, [(0.0, 0.0), (5.0, 0.6), (9.0, 1.0), (13.0, 0.7), (18.0, 0.0)])


def Chute():
    """A jerk, then the cloth flaps until it is tight"""
    t = Time(2.4)
    thump = np.sin(2 * np.pi * (62 * t - 9 * t * t)) * np.exp(-t * 5.0) * 1.4
    flaps = Noise(2.4, 120, 2600, 10, -3) * np.clip(np.sin(2 * np.pi * (9.0 * t - 1.1 * t * t)), 0, 1) ** 2 * np.exp(-t * 1.5)
    return thump + 0.8 * flaps + 0.8 * Noise(2.4, 200, 5000, 11, -3) * np.exp(-t * 18.0)


def Wind():
    return Noise(10.0, 120, 1500, 12, -5) * Wobble(10.0, 0.7, 0.75, 13) + 0.25 * Noise(10.0, 600, 1100, 14, -2) * Wobble(10.0, 0.9, 1.0, 15)


def Impact():
    t = Time(2.2)
    body = np.sin(2 * np.pi * (48 * t - 6 * t * t)) * np.exp(-t * 4.5) * 1.6
    stones = Noise(2.2, 300, 5000, 16, -4) * np.exp(-t * 9.0) + 0.3 * Noise(2.2, 800, 7000, 17, -3) * np.exp(-np.abs(t - 0.5) * 6.0)
    return body + stones


def HatchOpen():
    """The seal hisses, the stone grinds and falls on the ground"""
    t = Time(3.0)
    hiss = Noise(3.0, 2500, 9000, 18, -2) * np.exp(-t * 4.0) * 0.5
    grind = Noise(3.0, 90, 900, 19, -3) * Envelope(3.0, [(0.0, 0.0), (0.5, 0.0), (0.7, 0.7), (1.6, 0.5), (1.75, 0.0), (3.0, 0.0)]) * (0.6 + 0.4 * np.sin(2 * np.pi * 23 * t))
    late = np.maximum(t - 1.75, 0.0)
    fall = np.where(t >= 1.75, np.sin(2 * np.pi * 55 * late) * np.exp(-late * 7.0) * 1.3 + Noise(3.0, 200, 3000, 20, -4) * np.exp(-late * 12.0), 0.0)
    return hiss + grind + fall


def Tick():
    """A character of the journal"""
    t = Time(0.06)
    return np.sin(2 * np.pi * 1250 * t) * np.exp(-t * 90.0) * np.minimum(t * 2000.0, 1.0)


def Signal():
    """Phoenix starts to speak"""
    t = Time(0.5)
    first = np.sin(2 * np.pi * 660 * t) * Envelope(0.5, [(0, 0), (0.01, 1), (0.1, 0.8), (0.13, 0), (0.5, 0)])
    second = np.sin(2 * np.pi * 880 * t) * Envelope(0.5, [(0, 0), (0.15, 0), (0.16, 1), (0.28, 0.7), (0.45, 0), (0.5, 0)])
    return first + second


def Static():
    """The channel breaks"""
    seconds = 1.6
    rng = np.random.default_rng(21)
    gate = np.repeat((rng.random(int(seconds * 40) + 1) > 0.45).astype(float), RATE // 40)[: int(seconds * RATE)]
    return Noise(seconds, 400, 6000, 22, -1) * gate * Envelope(seconds, [(0.0, 0.0), (0.03, 1.0), (1.1, 0.8), (1.15, 0.0), (1.6, 0.0)])


def Nature():
    """A light wind and a few distant birds: (time, notes (frequency, bend, length), loudness)"""
    seconds = 20.0
    wind = Noise(seconds, 150, 1800, 23, -5) * Wobble(seconds, 0.35, 0.7, 24)
    birds = np.zeros(int(seconds * RATE))
    near = ((2250, -260, 0.34), (1900, -120, 0.46))
    far = ((2900, 180, 0.22), (2900, 180, 0.22), (2500, -300, 0.38))
    for time, notes, loudness in ((3.2, near, 1.0), (8.6, far, 0.45), (14.4, near, 0.7)):
        for frequency, bend, length in notes:
            t = Time(length)
            tone = np.sin(2 * np.pi * (frequency * t + bend * t * t / length * 0.5)) + 0.12 * np.sin(4 * np.pi * (frequency * t + bend * t * t / length * 0.5))
            note = tone * np.minimum(t / 0.05, 1.0) * np.minimum((length - t) / 0.12, 1.0)
            start = int(time * RATE)
            birds[start:start + len(note)] += note * loudness
            time += length + 0.12

    """The open air: every call comes back blurred and quieter"""
    echo = np.zeros_like(birds)
    rng = np.random.default_rng(25)
    for i in range(60):
        delay = int((0.03 + 1.4 * (i / 60.0) ** 1.5 + rng.uniform(0.0, 0.02)) * RATE)
        echo[delay:] += birds[: len(birds) - delay] * 0.22 * np.exp(-3.2 * i / 60.0) * rng.choice((-1.0, 1.0))
    return (0.5 * wind + 0.16 * birds + 0.2 * echo) * Envelope(seconds, [(0.0, 0.0), (2.0, 1.0), (15.0, 1.0), (20.0, 0.0)])


if __name__ == "__main__":
    for name, build, peak in (("hum", Hum, 0.5), ("breath", Breath, 0.35), ("launch", Launch, 0.8), ("entry", Entry, 0.9), ("chute", Chute, 0.9),
                              ("wind", Wind, 0.5), ("impact", Impact, 0.95), ("hatch", HatchOpen, 0.8), ("tick", Tick, 0.25), ("signal", Signal, 0.3),
                              ("static", Static, 0.35), ("nature", Nature, 0.45)):
        Save(name, build(), peak)
