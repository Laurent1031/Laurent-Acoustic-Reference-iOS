#!/usr/bin/env python3
"""G6 study part 5 — cosine-fit peak refinement (the candidate named in the
stage-7 acceptance doc: 餘弦擬合). Model near the NSDF peak of a periodic
signal: y(x) = a + b*cos(w*(x-d)), w = 2*pi/tau. From the 3 samples at
t-1, t, t+1:  tan(w*d) = (y1-y3)/(y1-2*y2+y3) * tan(w/2),  d = atan(...)/w.
Same 3 samples as parabolic -> true drop-in candidate. Variant 'cos2' iterates
once with w = 2*pi/refined_tau.
"""
import sys
import numpy as np
sys.path.insert(0, 'tools')
from g6_bench_core import (SR, compute_nsdf, pick_peak, refine_parabolic,
                           harmonic_tone, sine_tone, frames_of, cents)

BOUNDS_HI = (200.0, 3000.0)
N_HI = 4096


def refine_cosine(nsdf, t, min_tau, max_tau, iterate=False):
    if not (min_tau < t < max_tau):
        return float(t)
    y1, y2, y3 = nsdf[t - 1], nsdf[t], nsdf[t + 1]
    denom = y1 - 2 * y2 + y3
    if abs(denom) < 1e-9:
        return refine_parabolic(nsdf, t, min_tau, max_tau)
    tau_est = float(t)
    for _ in range(2 if iterate else 1):
        w = 2 * np.pi / tau_est
        u = np.arctan((y1 - y3) / denom * np.tan(w / 2))
        d = u / w
        if abs(d) > 1.0:
            return refine_parabolic(nsdf, t, min_tau, max_tau)
        tau_est = t + d
    return tau_est


def make_detect(refiner, precision='f32fft'):
    def fn(fr, bounds):
        out = compute_nsdf(fr, SR, bounds[0], bounds[1], 0.009, precision)
        if out is None:
            return None
        nsdf, mn, mx = out
        t, _ = pick_peak(nsdf, mn, mx)
        if t is None:
            return None
        return SR / refiner(nsdf, t, mn, mx)
    return fn


def shipped(fr, bounds):
    from g6_bench_core import detect2
    return detect2(fr, SR, bounds[0], bounds[1], 0.009, precision='f32fft')


COS = make_detect(lambda n, t, a, b: refine_cosine(n, t, a, b, iterate=False))
COS2 = make_detect(lambda n, t, a, b: refine_cosine(n, t, a, b, iterate=True))


def measure_fn(fn, sig, true_f, n, bounds, hop=1024):
    errs = []
    for fr in frames_of(sig, n, hop):
        f = fn(fr, bounds)
        if f is not None:
            errs.append(cents(f, true_f))
    return np.array(errs)


def fmt(e):
    if len(e) == 0:
        return "ALL REJ"
    return f"med={np.median(e):+6.3f} max={np.max(np.abs(e)):5.3f}"


def stretched_tone(freq, dur, B, sr=SR):
    t = np.arange(int(dur * sr)) / sr
    y = np.zeros_like(t)
    for k, a in enumerate((1.0, 0.6, 0.35, 0.2, 0.12, 0.07), start=1):
        fk = k * freq * np.sqrt((1 + B * k * k) / (1 + B))
        y += a * np.sin(2 * np.pi * fk * t)
    return y / np.max(np.abs(y)) * 0.7


print("=" * 100)
print("PART 5 — cosine-fit refinement vs shipped parabolic (all f32fft pipeline)")
print("=" * 100)
CASES = [
    ("sine 440",    sine_tone(440.0, 0.5),       440.0,   4096,  (100, 1500)),
    ("sine 442",    sine_tone(442.0, 0.5),       442.0,   4096,  (100, 1500)),
    ("harm 55",     harmonic_tone(55.0, 1.2),    55.0,    16384, (32, 300)),
    ("harm 110",    harmonic_tone(110.0, 0.6),   110.0,   8192,  (80, 600)),
    ("harm 196",    harmonic_tone(196.0, 0.5),   196.0,   4096,  (100, 1500)),
    ("harm 220",    harmonic_tone(220.0, 0.5),   220.0,   4096,  (100, 1500)),
    ("harm 440",    harmonic_tone(440.0, 0.5),   440.0,   4096,  (100, 1500)),
    ("harm 880",    harmonic_tone(880.0, 0.5),   880.0,   4096,  (100, 1500)),
    ("harm 1046.5", harmonic_tone(1046.5, 0.5),  1046.5,  4096,  (100, 1500)),
    ("harm 1191",   harmonic_tone(1191.32, 0.5), 1191.32, N_HI,  BOUNDS_HI),
    ("harm 1318.5", harmonic_tone(1318.51, 0.5), 1318.51, N_HI,  BOUNDS_HI),
    ("harm 1416",   harmonic_tone(1415.89, 0.5), 1415.89, N_HI,  BOUNDS_HI),
    ("harm G6",     harmonic_tone(1567.98, 0.5), 1567.98, N_HI,  BOUNDS_HI),
    ("harm 1589",   harmonic_tone(1588.66, 0.5), 1588.66, N_HI,  BOUNDS_HI),
    ("harm 1760",   harmonic_tone(1760.0, 0.5),  1760.0,  N_HI,  BOUNDS_HI),
    ("harm 1783",   harmonic_tone(1782.50, 0.5), 1782.50, N_HI,  BOUNDS_HI),
    ("harm 1888",   harmonic_tone(1888.12, 0.5), 1888.12, N_HI,  BOUNDS_HI),
    ("harm 1975.5", harmonic_tone(1975.53, 0.5), 1975.53, N_HI,  BOUNDS_HI),
    ("harm 2000",   harmonic_tone(2000.0, 0.5),  2000.0,  N_HI,  BOUNDS_HI),
    ("sine 1046.5", sine_tone(1046.5, 0.5),      1046.5,  N_HI,  BOUNDS_HI),
    ("sine G6",     sine_tone(1567.98, 0.5),     1567.98, N_HI,  BOUNDS_HI),
    ("sine 1760",   sine_tone(1760.0, 0.5),      1760.0,  N_HI,  BOUNDS_HI),
    ("sine 1975.5", sine_tone(1975.53, 0.5),     1975.53, N_HI,  BOUNDS_HI),
    ("clarinet 233", harmonic_tone(233.08, 0.5, harmonics=(1.0, 0.0, 0.55, 0.0, 0.28, 0.0, 0.1)), 233.08, 4096, (100, 1500)),
    ("clarinet G6~", harmonic_tone(1567.98, 0.5, harmonics=(1.0, 0.0, 0.55, 0.0, 0.28, 0.0, 0.1)), 1567.98, N_HI, BOUNDS_HI),
    ("H2>H1 220",   harmonic_tone(220.0, 0.5, harmonics=(0.5, 1.0, 0.3, 0.15)), 220.0, 4096, (100, 1500)),
    ("H2>H1 G6~",   harmonic_tone(1567.98, 0.5, harmonics=(0.5, 1.0, 0.3, 0.15)), 1567.98, N_HI, BOUNDS_HI),
]
for name, sig, f, n_, b_ in CASES:
    e0 = measure_fn(shipped, sig, f, n_, b_)
    e1 = measure_fn(COS, sig, f, n_, b_)
    e2 = measure_fn(COS2, sig, f, n_, b_)
    print(f"{name:14s} shipped {fmt(e0)} | cos {fmt(e1)} | cos2 {fmt(e2)}")

print()
print("--- SNR 20 dB + inharmonicity ---")
rng = np.random.default_rng(42)
for f in (440.0, 1567.98):
    base = harmonic_tone(f, 0.5)
    sp = np.mean(base ** 2)
    noisy = base + rng.normal(0, np.sqrt(sp / 100.0), len(base))
    e0 = measure_fn(shipped, noisy, f, N_HI, BOUNDS_HI)
    e1 = measure_fn(COS, noisy, f, N_HI, BOUNDS_HI)
    print(f"harm {f:8.2f} +20dB shipped {fmt(e0)} | cos {fmt(e1)}")
for B in (1e-4, 3e-4):
    for f in (440.0, 1567.98):
        sig = stretched_tone(f, 0.5, B)
        e0 = measure_fn(shipped, sig, f, N_HI, BOUNDS_HI)
        e1 = measure_fn(COS, sig, f, N_HI, BOUNDS_HI)
        print(f"B={B:g} f={f:8.2f}      shipped {fmt(e0)} | cos {fmt(e1)}")
print()
print("DONE")
