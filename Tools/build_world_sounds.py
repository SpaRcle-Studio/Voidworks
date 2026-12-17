"""Synthesizes sounds of the world of the Base mod: Resources/Mods/Base/Resources/Voidworks/Audio/World/*.wav (mono, 16 bit)

    python Tools/build_world_sounds.py

Drafts on the right places: a recorded file with the same name replaces any of them. Names with a number are variants of one
sound, WorldSounds.as plays them by turns."""

import os

import numpy as np

import build_prologue_sounds as prologue
from build_prologue_sounds import RATE, Envelope, Noise, Time, Wobble

prologue.OUTPUT = os.path.join(os.path.dirname(prologue.OUTPUT), "World")


def Decay(seconds, rate, attack=0.002):
    t = Time(seconds)
    return np.minimum(t / attack, 1.0) * np.exp(-t * rate)


def Place(target, sound, time, loudness=1.0):
    """Adds sound to target, what goes over the end continues from the beginning: loops stay seamless"""
    positions = (int(time * RATE) + np.arange(len(sound))) % len(target)
    np.add.at(target, positions, sound * loudness)


def Thump(seconds, frequency, drop, rate):
    t = Time(seconds)
    return np.sin(2 * np.pi * (frequency * t - drop * t * t)) * Decay(seconds, rate)


# ------------------------------------------------ loops ------------------------------------------------

def Rain():
    """Drops on the ground: a dense hiss and separate close drops over it"""
    seconds = 8.0
    rng = np.random.default_rng(100)
    result = 0.5 * Noise(seconds, 900, 9000, 101, -2.5) * Wobble(seconds, 1.5, 0.25, 102) + 0.35 * Noise(seconds, 200, 900, 103, -3)
    for _ in range(420):
        length = rng.uniform(0.008, 0.03)
        drop = np.sin(2 * np.pi * rng.uniform(1500, 5200) * Time(length)) * Decay(length, 200.0, 0.001)
        Place(result, drop, rng.uniform(0.0, seconds), rng.uniform(0.05, 0.45))
    return result


def Crickets():
    """Five far singers: everyone sings for a few seconds, falls silent and starts again with an uneven rhythm"""
    seconds = 28.0
    rng = np.random.default_rng(104)
    result = np.zeros(int(seconds * RATE))
    for _ in range(5):
        frequency, period, pulses = rng.uniform(3300, 4400), rng.uniform(0.7, 1.2), int(rng.integers(2, 5))
        loudness = rng.uniform(0.25, 1.0)
        time = rng.uniform(0.0, 6.0)
        while time < seconds - 2.0:
            for i in range(int(rng.integers(3, 9))):
                for j in range(pulses):
                    t = Time(0.036)
                    pulse = np.sin(2 * np.pi * frequency * rng.uniform(0.995, 1.005) * t) * np.sin(np.pi * t / 0.036) ** 2
                    Place(result, pulse, time + j * 0.05, loudness * rng.uniform(0.6, 1.0))
                time += period * rng.uniform(0.9, 1.15)
            time += rng.uniform(3.0, 9.0)
    return Far(result, 1.2, 105, 3800)


def Far(sound, tail, seed, cut):
    """Comes from afar: the air takes the high tones above cut, the trees blur the rest. The end continues from the beginning"""
    rng = np.random.default_rng(seed)
    response = rng.normal(size=int(tail * RATE)) * np.exp(-Time(tail) * 5.0 / tail)
    response = response / np.sqrt(np.sum(response ** 2))
    response[0] += 0.6
    frequencies = np.fft.rfftfreq(len(sound), 1.0 / RATE)
    spectrum = np.fft.rfft(sound) * np.fft.rfft(response, len(sound)) / (1.0 + (frequencies / cut) ** 4)
    return np.fft.irfft(spectrum, len(sound))


# (frequency, its change over the note, length, pause after it, depth and rate of the trill)
BIRDS = [
    [(1750, -350, 0.28, 0.1, 0, 0), (1500, -150, 0.4, 0, 0, 0)],
    [(2600, 250, 0.07, 0.07, 0, 0)] * 4,
    [(2100, 0, 0.75, 0, 260, 17)],
    [(820, -40, 0.22, 0.16, 0, 0), (690, -30, 0.34, 0, 0, 0)],
    [(2300, 500, 0.11, 0.05, 0, 0), (2750, -700, 0.16, 0.22, 0, 0), (2050, 300, 0.2, 0, 120, 28)],
    [(1300, 200, 0.5, 0, 45, 6)],
    [(3000, -900, 0.09, 0.12, 0, 0), (2900, -900, 0.09, 0.3, 0, 0), (3000, -1000, 0.1, 0, 0, 0)],
    [(1900, 120, 0.13, 0.04, 0, 0), (1650, 0, 0.13, 0.04, 0, 0), (2000, -420, 0.36, 0, 60, 21)],
]


def Bird(variant):
    """One call of a distant bird"""
    result = np.zeros(int(3.0 * RATE))
    time = 0.02
    for frequency, bend, length, pause, depth, rate in BIRDS[variant]:
        t = Time(length)
        pitch = frequency + bend * t / length + (depth * np.sin(2 * np.pi * rate * t) if depth else 0.0)
        phase = 2 * np.pi * np.cumsum(pitch) / RATE
        Place(result, (np.sin(phase) + 0.15 * np.sin(2 * phase)) * np.sin(np.pi * t / length) ** 0.8, time)
        time += length + pause
    return Far(result, 1.3, 120 + variant, 2400) * np.minimum((3.0 - Time(3.0)) / 0.5, 1.0)


def Shore():
    """Small waves come and go"""
    seconds = 10.0
    t = Time(seconds)
    result = 0.12 * Noise(seconds, 200, 2500, 105, -4)
    for i, (start, length, seed) in enumerate(((0.0, 3.4, 106), (3.1, 3.0, 107), (6.2, 3.8, 108))):
        wave = Noise(seconds, 250, 5200, seed, -3.5)
        local = np.mod(t - start, seconds) / length
        result += wave * np.where(local < 1.0, np.sin(np.pi * np.clip(local, 0, 1) ** 0.6) ** 2, 0.0) * (1.0, 0.7, 0.85)[i]
    return result


def Fire():
    """The roar of the flame and crackling"""
    seconds = 7.0
    rng = np.random.default_rng(109)
    result = 0.35 * Noise(seconds, 60, 700, 110, -4) * Wobble(seconds, 5.0, 0.5, 111)
    for _ in range(75):
        length = rng.uniform(0.004, 0.02)
        crack = Noise(0.03, 900, 11000, int(rng.integers(1 << 30)), -2)[: int(length * RATE)]
        Place(result, crack * Decay(len(crack) / RATE + 1e-6, 260.0, 0.0005)[: len(crack)], rng.uniform(0.0, seconds), rng.choice((0.15, 0.3, 0.9), p=(0.6, 0.3, 0.1)))
    return result


def Underwater():
    seconds = 8.0
    rng = np.random.default_rng(112)
    result = Noise(seconds, 30, 320, 113, -5) * Wobble(seconds, 0.5, 0.4, 114)
    for _ in range(14):
        length = rng.uniform(0.05, 0.14)
        t = Time(length)
        bubble = np.sin(2 * np.pi * (rng.uniform(250, 600) * t + 1800 * t * t)) * np.sin(np.pi * t / length)
        Place(result, bubble, rng.uniform(0.0, seconds), rng.uniform(0.05, 0.2))
    return result


# ------------------------------------------------ steps ------------------------------------------------

def Crunch(seconds, low, high, seed, grains, slope=-3.0, rate=14.0):
    """Many small contacts in a short time"""
    rng = np.random.default_rng(seed)
    result = np.zeros(int(seconds * RATE))
    for _ in range(grains):
        length = rng.uniform(0.006, 0.03)
        grain = Noise(0.04, low, high, int(rng.integers(1 << 30)), slope)[: int(length * RATE)]
        grain = grain * np.hanning(len(grain))
        start = int(min(rng.exponential(0.045), seconds - 0.045) * RATE)
        result[start:start + len(grain)] += grain[: len(result) - start] * rng.uniform(0.3, 1.0)
    return result * np.exp(-Time(seconds) * rate)


def StepGrass(variant):
    return Crunch(0.32, 900, 7000, 200 + variant, 26, -3.0, 9.0) + 0.5 * Thump(0.32, 85 + 6 * variant, 60, 28.0)


def StepSand(variant):
    return Crunch(0.3, 1800, 9000, 210 + variant, 46, -2.0, 11.0) + 0.35 * Thump(0.3, 75 + 5 * variant, 60, 30.0)


def StepDirt(variant):
    return 0.6 * Crunch(0.28, 300, 3500, 220 + variant, 18, -4.0, 16.0) + Thump(0.28, 92 + 8 * variant, 90, 26.0)


def StepStone(variant):
    click = Noise(0.22, 1200, 8000, 230 + variant, -3) * Decay(0.22, 95.0, 0.0008)
    return click + 0.5 * Thump(0.22, 190 + 15 * variant, 200, 45.0) + 0.25 * Crunch(0.22, 2500, 9000, 235 + variant, 8, -2.0, 18.0)


def StepWood(variant):
    t = Time(0.26)
    body = sum(np.sin(2 * np.pi * frequency * (1 + 0.03 * variant) * t) * np.exp(-t * rate) for frequency, rate in ((165, 24), (312, 38), (540, 60)))
    return body * np.minimum(t / 0.002, 1.0) + 0.35 * Noise(0.26, 800, 5000, 240 + variant, -4) * Decay(0.26, 90.0)


def StepWater(variant):
    rng = np.random.default_rng(250 + variant)
    result = Noise(0.5, 500, 6000, 251 + variant, -3) * Envelope(0.5, [(0, 0), (0.03, 1), (0.16, 0.45), (0.5, 0)])
    for _ in range(9):
        length = rng.uniform(0.02, 0.06)
        t = Time(length)
        Place(result, np.sin(2 * np.pi * (rng.uniform(500, 1400) * t + 6000 * t * t)) * np.sin(np.pi * t / length), rng.uniform(0.03, 0.4), rng.uniform(0.1, 0.3))
    return result


# ------------------------------------------------ actions ------------------------------------------------

def Chop(variant):
    """The blade enters the wood, the trunk answers"""
    t = Time(0.45)
    trunk = sum(np.sin(2 * np.pi * frequency * (1 + 0.04 * variant) * t) * np.exp(-t * rate) for frequency, rate in ((118, 13), (242, 22), (415, 34)))
    return trunk * np.minimum(t / 0.0015, 1.0) + 0.9 * Noise(0.45, 700, 7500, 300 + variant, -3) * Decay(0.45, 60.0, 0.0008)


def Knock(variant):
    t = Time(0.35)
    ring = sum(np.sin(2 * np.pi * frequency * (1 + 0.05 * variant) * t) * np.exp(-t * rate) for frequency, rate in ((840, 42), (1390, 60), (2260, 85)))
    return 0.6 * ring * np.minimum(t / 0.0006, 1.0) + Noise(0.35, 900, 9000, 310 + variant, -3) * Decay(0.35, 75.0, 0.0005) + 0.5 * Thump(0.35, 150, 130, 32.0)


def Rustle(variant):
    return Crunch(0.45, 1500, 9500, 320 + variant, 70, -2.0, 5.5) + 0.3 * Crunch(0.45, 3000, 10000, 325 + variant, 12, -1.0, 4.0)


def TreeFall():
    """Fibers crack one after another, then the crown hits the ground"""
    seconds = 2.8
    rng = np.random.default_rng(330)
    result = np.zeros(int(seconds * RATE))
    for i in range(26):
        Place(result, Noise(0.09, 400, 6000, 331 + i, -4) * Decay(0.09, 65.0, 0.0008), 1.15 * (i / 26.0) ** 0.6 + rng.uniform(0, 0.02), rng.uniform(0.2, 0.7))
    t = Time(1.2)
    Place(result, np.sin(2 * np.pi * (58 * t - 10 * t * t)) * np.exp(-t * 4.5) * 1.3, 1.35)
    result += 0.8 * Noise(seconds, 800, 8000, 360, -3) * Envelope(seconds, [(0, 0), (0.7, 0.05), (1.3, 0.35), (1.42, 1.0), (1.8, 0.35), (2.8, 0.0)])
    return result


def Dig(variant):
    scrape = Noise(0.5, 350, 4200, 370 + variant, -3.5) * Envelope(0.5, [(0, 0), (0.03, 0.9), (0.14, 0.45), (0.3, 0.2), (0.5, 0)])
    return scrape + 0.8 * Crunch(0.5, 700, 6000, 375 + variant, 40, -3.0, 6.0) + 0.6 * Thump(0.5, 72 + 6 * variant, 40, 18.0)


def Pickup():
    return 0.6 * Crunch(0.2, 1200, 6000, 380, 12, -3.0, 15.0) + 0.7 * Thump(0.2, 240, -260, 26.0)


def Craft():
    """Two taps and a tightened cord"""
    result = np.zeros(int(0.75 * RATE))
    for time, variant, loudness in ((0.0, 0, 0.8), (0.17, 1, 1.0)):
        Place(result, StepWood(variant), time, loudness)
    result += 0.5 * Noise(0.75, 600, 3500, 381, -3) * Envelope(0.75, [(0, 0), (0.34, 0), (0.42, 0.8), (0.56, 0.5), (0.7, 0), (0.75, 0)]) * (0.6 + 0.4 * np.sin(2 * np.pi * 34 * Time(0.75)))
    return result


def Hammer(variant):
    t = Time(0.3)
    body = sum(np.sin(2 * np.pi * frequency * (1 + 0.05 * variant) * t) * np.exp(-t * rate) for frequency, rate in ((205, 26), (470, 44), (880, 70)))
    return body * np.minimum(t / 0.001, 1.0) + 0.4 * Noise(0.3, 1000, 6000, 385 + variant, -4) * Decay(0.3, 110.0, 0.0006)


def Knap(variant):
    """A flake leaves the flint: a glassy ring, then the splinters fall"""
    t = Time(0.5)
    ring = sum(np.sin(2 * np.pi * frequency * (1 + 0.06 * variant) * t) * np.exp(-t * rate) * loudness
               for frequency, rate, loudness in ((2350, 34, 1.0), (3870, 48, 0.7), (6120, 70, 0.45), (8300, 95, 0.25)))
    result = 0.55 * ring * np.minimum(t / 0.0004, 1.0) + Noise(0.5, 2500, 14000, 410 + variant, -1.5) * Decay(0.5, 120.0, 0.0004) + 0.35 * Thump(0.5, 260, 300, 60.0)
    rng = np.random.default_rng(415 + variant)
    for _ in range(5):
        length = rng.uniform(0.02, 0.045)
        splinter = np.sin(2 * np.pi * rng.uniform(4200, 8800) * Time(length)) * Decay(length, 130.0, 0.0004)
        Place(result, splinter, rng.uniform(0.12, 0.4), rng.uniform(0.04, 0.14))
    return result


def KnapDull(variant):
    """A stone hits a stone and nothing comes off"""
    t = Time(0.25)
    body = sum(np.sin(2 * np.pi * frequency * (1 + 0.05 * variant) * t) * np.exp(-t * rate) for frequency, rate in ((720, 70), (1240, 95), (1950, 120)))
    return 0.6 * body * np.minimum(t / 0.0006, 1.0) + 0.7 * Noise(0.25, 700, 5000, 420 + variant, -4) * Decay(0.25, 120.0, 0.0006) + 0.5 * Thump(0.25, 170, 160, 45.0)


def Clay(variant):
    """A wet coil is pressed to the wall: a soft squelch"""
    squelch = Noise(0.26, 180, 2200, 440 + variant, -5) * Envelope(0.26, [(0, 0), (0.05, 1), (0.12, 0.5), (0.26, 0)])
    result = squelch * (0.7 + 0.3 * np.sin(2 * np.pi * (23 + 5 * variant) * Time(0.26)))
    rng = np.random.default_rng(445 + variant)
    for _ in range(4):
        length = rng.uniform(0.015, 0.035)
        t = Time(length)
        bubble = np.sin(2 * np.pi * (rng.uniform(260, 620) * t + 6000 * t * t)) * np.sin(np.pi * t / length)
        Place(result, bubble, rng.uniform(0.02, 0.18), rng.uniform(0.1, 0.25))
    return result


def Eat():
    result = np.zeros(int(0.9 * RATE))
    for i in range(3):
        Place(result, Crunch(0.2, 500, 4500, 390 + i, 16, -4.0, 13.0), 0.05 + i * 0.27, 1.0 - 0.2 * i)
    return result


def Drink():
    result = np.zeros(int(1.0 * RATE))
    for i in range(3):
        t = Time(0.13)
        gulp = np.sin(2 * np.pi * (170 * t + (520 - 60 * i) * t * t)) * np.sin(np.pi * t / 0.13) ** 2
        Place(result, gulp, 0.06 + i * 0.28)
    return result + 0.12 * Noise(1.0, 500, 3000, 393, -4) * Envelope(1.0, [(0, 0), (0.1, 1), (0.8, 0.5), (1.0, 0)])


def Break():
    return Chop(2) * 0.7 + Noise(0.45, 1500, 9500, 394, -1.5) * Decay(0.45, 28.0, 0.0006) + 0.8 * Crunch(0.45, 2000, 9500, 395, 22, -1.0, 7.0)


def Door():
    """Dry hinges: the pitch follows the speed of the leaf"""
    t = Time(0.8)
    frequency = 210 + 90 * np.sin(np.pi * t / 0.8) + 25 * np.sin(2 * np.pi * 7 * t)
    creak = np.sign(np.sin(2 * np.pi * np.cumsum(frequency) / RATE)) * 0.25 * (0.5 + 0.5 * np.sin(2 * np.pi * 43 * t))
    spectrum = np.fft.rfft(creak)
    spectrum[np.fft.rfftfreq(len(creak), 1.0 / RATE) > 2600] = 0.0
    result = np.fft.irfft(spectrum, len(creak)) * np.sin(np.pi * t / 0.8) ** 0.7
    knock = StepWood(1)
    result[-len(knock):] += knock[: len(knock)] * 0.6 * np.linspace(1.0, 0.0, len(knock))
    return result


def Splash():
    rng = np.random.default_rng(396)
    result = Noise(1.1, 250, 7000, 397, -3) * Envelope(1.1, [(0, 0), (0.02, 1), (0.2, 0.55), (0.6, 0.15), (1.1, 0)])
    result += 0.8 * np.concatenate([Thump(0.4, 95, 70, 12.0), np.zeros(len(result) - int(0.4 * RATE))])
    for _ in range(22):
        length = rng.uniform(0.02, 0.07)
        t = Time(length)
        Place(result, np.sin(2 * np.pi * (rng.uniform(400, 1500) * t + 5000 * t * t)) * np.sin(np.pi * t / length), rng.uniform(0.1, 0.95), rng.uniform(0.05, 0.25))
    return result


def Recall():
    """A thought: two soft notes one over another"""
    t = Time(1.4)
    first = np.sin(2 * np.pi * 523.25 * t) * np.exp(-t * 4.0) * np.minimum(t / 0.02, 1.0)
    late = np.maximum(t - 0.13, 0.0)
    second = np.where(t > 0.13, np.sin(2 * np.pi * 783.99 * late) * np.exp(-late * 3.5) * np.minimum(late / 0.02, 1.0), 0.0)
    return (first + 0.8 * second) * np.minimum((1.4 - t) / 0.1, 1.0)


def Build():
    for name, build, peak in (("wind", prologue.Wind, 0.5), ("rain", Rain, 0.6), ("crickets", Crickets, 0.3), ("shore", Shore, 0.5), ("fire", Fire, 0.7), ("underwater", Underwater, 0.6),
                              ("tree_fall", TreeFall, 0.9), ("pickup", Pickup, 0.5), ("craft", Craft, 0.7), ("eat", Eat, 0.6), ("drink", Drink, 0.6),
                              ("break", Break, 0.8), ("door", Door, 0.6), ("splash", Splash, 0.8), ("recall", Recall, 0.35)):
        prologue.Save(name, build(), peak)

    for name, build, peak in (("step_grass", StepGrass, 0.45), ("step_sand", StepSand, 0.4), ("step_dirt", StepDirt, 0.5), ("step_stone", StepStone, 0.5),
                              ("step_wood", StepWood, 0.5), ("step_water", StepWater, 0.55), ("chop", Chop, 0.85), ("knock", Knock, 0.75),
                              ("rustle", Rustle, 0.55), ("dig", Dig, 0.7), ("hammer", Hammer, 0.65),
                              ("knap", Knap, 0.75), ("knap_dull", KnapDull, 0.6), ("clay", Clay, 0.45)):
        for variant in range(3):
            prologue.Save(f"{name}_{variant}", build(variant), peak)

    for variant in range(len(BIRDS)):
        prologue.Save(f"bird_{variant}", Bird(variant), 0.4)


if __name__ == "__main__":
    Build()
