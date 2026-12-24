"""Создаёт тихие фоновые записи для чтения. Все звуки синтезированы здесь, чужих записей нет.
Нужны numpy и ffmpeg. Запуск: python scripts/make_backdrops.py App/Backdrops [имя ...]"""
import subprocess
import sys
import numpy as np

R = 44100
rng = np.random.default_rng(7)
hz = lambda m: 440 * 2 ** ((m - 69) / 12)


def noise(n, lo, hi, slope=0.0):
    """Стереошум в полосе lo..hi Гц; slope наклоняет спектр (1 = бурый)."""
    f = np.fft.rfftfreq(n, 1 / R)
    g = 1 / (1 + (lo / np.maximum(f, 1e-3)) ** 4) / (1 + (f / hi) ** 4) / np.maximum(f, 20) ** slope
    x = np.fft.irfft(np.fft.rfft(rng.standard_normal((2, n))) * g, n)
    return x / x.std()


def wave(n, low, high, period):
    """Плавные случайные колебания громкости."""
    k = max(4, int(n / R / period))
    pts = rng.uniform(low, high, k + 1)
    pts[-1] = pts[0]
    t = np.linspace(0, k, n, endpoint=False)
    i = t.astype(int)
    f = (1 - np.cos(np.pi * (t - i))) / 2
    return pts[i] * (1 - f) + pts[i + 1] * f


def reverb(x, seconds=3.0, wet=0.4, bright=3500):
    m = int(R * seconds)
    ir = noise(m, 120, bright) * np.exp(-6.5 * np.arange(m) / m)
    ir /= np.sqrt((ir ** 2).sum(1, keepdims=True))
    size = x.shape[1] + m
    y = np.fft.irfft(np.fft.rfft(x, size) * np.fft.rfft(ir, size), size)
    y[:, :m] += y[:, x.shape[1]:]
    return x * (1 - wet) + y[:, :x.shape[1]] * wet


def add(out, at, sig, pan=0.0, gain=1.0):
    i = int(at * R) % out.shape[1]
    idx = (i + np.arange(len(sig))) % out.shape[1]
    out[0, idx] += sig * gain * np.sqrt((1 - pan) / 2)
    out[1, idx] += sig * gain * np.sqrt((1 + pan) / 2)


def piano(m, dur=5.0, soft=0.6):
    t = np.arange(int(R * dur)) / R
    f = hz(m)
    s = sum(soft ** k / (k + 1) * np.sin(2 * np.pi * f * (k + 1) * np.sqrt(1 + 4e-4 * (k + 1) ** 2) * t)
            * np.exp(-t * (0.7 + 0.45 * k) * (f / 260) ** 0.5) for k in range(7))
    return s * np.minimum(1, t / 0.012) * np.minimum(1, (dur - t) / 0.4)


def pluck(m, dur=4.0):
    t = np.arange(int(R * dur)) / R
    f = hz(m)
    s = np.sin(2 * np.pi * f * t) * np.exp(-1.6 * t) + 0.25 * np.sin(2 * np.pi * f * 3.01 * t) * np.exp(-7 * t)
    return s * np.minimum(1, t / 0.006) * np.minimum(1, (dur - t) / 0.3)


def pad(m, dur, dark=0.55):
    t = np.arange(int(R * dur)) / R
    s = np.zeros_like(t)
    for det in (-0.06, 0.0, 0.05):
        f = hz(m + det)
        ph = rng.uniform(0, 6.28)
        s += sum(dark ** k / (k + 1) * np.sin(2 * np.pi * f * (k + 1) * t + ph * (k + 1)) for k in range(6))
    env = np.sin(np.pi * np.minimum(1, t / dur)) ** 0.8
    return s * env * (1 + 0.08 * np.sin(2 * np.pi * 0.23 * t)) / 3


def song(chords, bar, repeat, play, wet=0.45, bright=3500):
    out = np.zeros((2, int(R * bar * len(chords) * repeat)))
    for r in range(repeat):
        for i, c in enumerate(chords):
            play(out, (r * len(chords) + i) * bar, c, r, i)
    return reverb(out, 3.5, wet, bright)


def p_piano(out, t, c, r, i):
    add(out, t, piano(c[0] - 12, 7), -0.2, 0.55)
    order = [0, 2, 1, 3] if (r + i) % 2 else [0, 1, 2, 3]
    for k, o in enumerate(order):
        add(out, t + 0.75 * (k + 1) + rng.uniform(0, 0.03), piano(c[o] + 12, 5), 0.25 * (-1) ** k, rng.uniform(0.28, 0.42))
    if rng.random() < 0.6:
        add(out, t + 4.5, piano(c[rng.integers(1, 4)] + 24, 5), 0.35, 0.2)


def p_strings(out, t, c, r, i):
    for k, m in enumerate(c):
        add(out, t - 1.5, pad(m, 11, 0.6), (k - 1.5) / 3, 0.4)
    add(out, t - 1.5, pad(c[0] - 12, 11, 0.4), 0, 0.5)
    if i % 2 == r % 2:
        add(out, t + 2, pad(c[2] + 12, 7, 0.35), 0.3, 0.2)


def p_space(out, t, c, r, i):
    for k, m in enumerate(c):
        add(out, t - 3, pad(m, 18, 0.35), (k - 1.5) / 2, 0.45)
    for _ in range(3):
        add(out, t + rng.uniform(0, 11), pluck(c[rng.integers(0, 4)] + 24, 4), rng.uniform(-0.8, 0.8), 0.07)


def p_harp(out, t, c, r, i):
    for k, m in enumerate([c[0], c[1], c[2], c[3], c[1] + 12, c[3], c[2], c[1]]):
        add(out, t + 0.6 * k + rng.uniform(0, 0.02), pluck(m + 12), 0.4 * np.sin(k), rng.uniform(0.3, 0.45))
    add(out, t - 0.5, pad(c[0] - 12, 7, 0.4), 0, 0.3)


def p_mystery(out, t, c, r, i):
    for k, m in enumerate(c):
        add(out, t - 2, pad(m - 12, 14, 0.5), (k - 1.5) / 2, 0.4)
    add(out, t + 3 + rng.uniform(0, 2), piano(c[3] + 12, 7, 0.4), -0.4, 0.2)
    add(out, t + 6 + rng.uniform(0, 2), piano(c[1] + 24, 7, 0.4), 0.4, 0.13)


def rain():
    n = R * 90
    x = noise(n, 500, 9000, 0.5) * wave(n, 0.75, 1, 9) + 0.45 * noise(n, 60, 500, 0.6)
    for _ in range(1500):
        f, d = rng.uniform(900, 3200), rng.uniform(0.01, 0.04)
        t = np.arange(int(R * 0.08)) / R
        add(x, rng.uniform(0, 90), np.sin(2 * np.pi * f * t * (1 + 2 * t)) * np.exp(-t / d), rng.uniform(-1, 1), rng.uniform(0.1, 0.7))
    return x


def sea():
    n = R * 96
    t = np.arange(n) / R
    x = 0.45 * noise(n, 40, 350, 0.8)
    for period, shift, g in ((12, 0, 1.0), (16, 5, 0.7)):
        ph = ((t + shift) % period) / period
        env = np.where(ph < 0.35, (ph / 0.35) ** 2, ((1 - ph) / 0.65) ** 1.7)
        x += g * noise(n, 150, 3800, 0.7) * env
    return x


def fire():
    n = R * 90
    x = 0.5 * noise(n, 40, 600, 0.9) * wave(n, 0.6, 1, 3)
    t0 = 0.0
    while t0 < 90:
        t0 += rng.exponential(0.16)
        d = rng.uniform(0.002, 0.012)
        t = np.arange(int(R * d * 6)) / R
        add(x, t0, rng.standard_normal(len(t)) * np.exp(-t / d), rng.uniform(-0.6, 0.6), 0.3 + rng.pareto(3) * 0.9)
    return reverb(np.clip(x, -5, 5), 0.6, 0.15, 5000)


def night():
    n = R * 90
    t = np.arange(n) / R
    x = 0.5 * noise(n, 80, 900, 0.7) * wave(n, 0.4, 1, 10)
    for f, rate, pan, g in ((4100, 2.1, -0.6, 0.12), (4550, 1.7, 0.6, 0.1), (3700, 0.9, 0.1, 0.07)):
        gate = np.clip(np.sin(2 * np.pi * rate * t) * 4 - 1.5, 0, 1) * (0.5 + 0.5 * np.sin(2 * np.pi * 32 * t))
        s = np.sin(2 * np.pi * f * t) * gate * wave(n, 0.2, 1, 6) * g
        x[0] += s * np.sqrt((1 - pan) / 2)
        x[1] += s * np.sqrt((1 + pan) / 2)
    return reverb(x, 1.5, 0.2, 6000)


A = [[57, 60, 64, 69], [53, 57, 60, 67], [60, 64, 67, 71], [55, 59, 62, 69]]
D = [[50, 57, 62, 66], [47, 54, 62, 66], [55, 59, 62, 69], [52, 59, 64, 67]]
M = [[50, 57, 60, 65], [46, 53, 58, 65], [50, 55, 58, 64], [45, 52, 57, 61]]
ALL = {
    "piano": lambda: song(A + [[62, 65, 69, 72], A[1], A[2], A[3]], 6, 2, p_piano),
    "strings": lambda: song(D, 8, 3, p_strings, 0.5, 2500),
    "space": lambda: song([A[0], A[1], [50, 57, 64, 69], A[1]], 12, 2, p_space, 0.6, 3000),
    "harp": lambda: song(D + [D[0], D[2], D[1], D[3]], 4.8, 2, p_harp),
    "mystery": lambda: song(M, 10, 2, p_mystery, 0.6, 2500),
    "rain": rain, "sea": sea, "fire": fire, "night": night,
}

out = sys.argv[1]
for name in sys.argv[2:] or ALL:
    x = ALL[name]()
    x = x / np.abs(x).max() * 0.8
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "f32le", "-ar", str(R), "-ac", "2", "-i", "-",
                    "-af", "loudnorm=I=-23:TP=-2:LRA=7", "-ar", str(R), "-c:a", "aac", "-b:a", "112k", "-map_metadata", "-1",
                    f"{out}/{name}.m4a"], input=x.T.astype("<f4").tobytes(), check=True)
    print(name, round(x.shape[1] / R), "c")
