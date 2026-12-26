#!/usr/bin/env python3
"""Synthesises the paper sounds in Resources/ (crackles, rustle, pencil). No recordings are used."""
import math, os, random, struct, wave
R = 44100; OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources")

def save(name, x, peak):
    m = max(abs(v) for v in x) or 1
    with wave.open(f"{OUT}/{name}.wav", "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(R)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, v / m * peak)) * 32767)) for v in x))

def band(x, lo, hi):
    a, b = 1 - math.exp(-2 * math.pi * hi / R), 1 - math.exp(-2 * math.pi * lo / R)
    l = h = 0; out = []
    for v in x: l += a * (v - l); h += b * (l - h); out.append(l - h)
    return out

def crackle(dur, clicks, env, rustle, seed):
    random.seed(seed); n = int(dur * R); x = [0.0] * n
    for _ in range(clicks):
        for _ in range(50):
            t = random.random()
            if random.random() < env(t): break
        i, d, a, f = int(t * n), random.uniform(.0008, .007), random.paretovariate(1.6) * .1 * env(t), random.uniform(1500, 6500)
        a = min(a, 1.2); p = random.random() * 6
        for k in range(min(int(d * 6 * R), n - i)):
            x[i + k] += a * math.exp(-k / (d * R)) * (random.uniform(-1, 1) * .7 + .4 * math.sin(p + 2 * math.pi * f * k / R))
    g = 0
    for i in range(n):
        if i % 700 == 0: tgt = random.random() ** 2
        g += (tgt - g) * .002; x[i] += random.uniform(-1, 1) * rustle * g * env(i / n)
    return band(x, 500, 7500)

save("crumple", crackle(1.15, 420, lambda t: min(1, t * 6) * (1 - t) ** .7 * (.55 + .45 * math.sin(t * 19) ** 2), .22, 4), .75)
save("uncrumple", crackle(1.25, 260, lambda t: min(1, t * 9) * (1 - t) ** 1.3, .16, 9), .6)
random.seed(2)
n = int(.22 * R); x = [random.uniform(-1, 1) * math.exp(-i / (.018 * R)) + .9 * math.sin(2 * math.pi * (150 - 200 * i / R) * i / R) * math.exp(-i / (.045 * R)) for i in range(n)]
save("bin", [a + b * .5 for a, b in zip(band(x, 60, 1800), crackle(.22, 30, lambda t: (1 - t) ** 2, .1, 5))], .7)
n = int(.34 * R); x = band([random.uniform(-1, 1) for _ in range(n)], 1800, 6000)
m = int(.30 * R)     # one stroke through the words; as long as the line takes to draw
save("pen", [v * min(1, i / 900) * min(1, (m - i) / (.09 * R)) * (.7 + .3 * math.sin(i / R * 160)) for i, v in enumerate(x[:m])], .22)
n = int(.12 * R); x = band([random.uniform(-1, 1) for _ in range(n)], 200, 2600)
save("stick", [v * math.exp(-i / (.02 * R)) * min(1, i / 120) for i, v in enumerate(x)], .4)
n = int(.95 * R); x = band([random.uniform(-1, 1) for _ in range(n)], 900, 4200)
save("smooth", [v * math.sin(math.pi * i / n) ** .8 * (.8 + .2 * math.sin(i / R * 40)) for i, v in enumerate(x)], .3)
