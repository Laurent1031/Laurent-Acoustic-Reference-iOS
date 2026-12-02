#!/usr/bin/env python3
"""G6 study part 4 — diagnostics + two refiners that act on the NSDF shape itself:
  * 'frac'  : exact fractional-lag NSDF peak (ternary search; = Part 2 ground truth
              packaged as a refiner). Research-grade cost.
  * 'acfK4' : deployable approximation — FFT-interpolate the autocorrelation x4,
              linearly interpolate the divisor, peak-pick + parabolic on the fine grid.
  * fine tau-table (0.1-sample steps) — retest of candidate 2 with a calibration
              grid that actually samples all fractional phases of tau.
Imports the bench core from g6_bench_core.py (== g6_bias_study.py lines 1-248).
"""
import sys
import numpy as np
sys.path.insert(0, 'tools')
from g6_bench_core import (SR, compute_nsdf, pick_peak, refine_parabolic,
                           true_peak_tau, harmonic_tone, sine_tone, frames_of,
                           cents, _acf_f64, _acf_f32fft)

BOUNDS_HI = (200.0, 3000.0)
N_HI = 4096
M_FRAC = 1 << 17


def shipped(fr, bounds):
    from g6_bench_core import detect2
    return detect2(fr, SR, bounds[0], bounds[1], 0.009, precision='f32fft')


def detect_frac(fr, bounds):
    out = compute_nsdf(fr, SR, bounds[0], bounds[1], 0.009, 'f64')
    if out is None:
        return None
    nsdf, mn, mx = out
    t, _ = pick_peak(nsdf, mn, mx)
    if t is None:
        return None
    x = np.asarray(fr, dtype=np.float64)
    x = x - x.mean()
    return SR / true_peak_tau(x, t, M_FRAC)


def _nsdf_fine(samples, bounds, K=4, precision='f32fft'):
    if precision == 'f32fft':
        xf = np.asarray(samples, dtype=np.float32)
        mean = np.float32(np.mean(xf, dtype=np.float32))
        centered = (xf - mean).astype(np.float32)
        xd = centered.astype(np.float64)
    else:
        xd = np.asarray(samples, dtype=np.float64)
        xd = xd - xd.mean()
        centered = xd
    n = len(xd)
    rms = float(np.sqrt(np.mean(xd * xd)))
    if n < 4 or rms < 0.009:
        return None
    min_tau = max(2, int(np.floor(SR / bounds[1])))
    max_tau = min(n // 2, int(np.ceil(SR / bounds[0])))
    acf = _acf_f32fft(centered, max_tau) if precision == 'f32fft' else _acf_f64(xd, max_tau)
    m = np.zeros(max_tau + 1)
    div = 2.0 * acf[0]
    m[0] = div
    for tau in range(1, max_tau + 1):
        a = xd[tau - 1]
        b = xd[n - tau]
        div -= a * a + b * b
        m[tau] = div
    # FFT-interpolate acf by K (zero-pad the middle of the spectrum); linear-interp divisor.
    L = max_tau + 1
    spec_full = np.fft.fft(acf)
    padded = np.zeros(K * L, dtype=complex)
    half = L // 2
    padded[:half + 1] = spec_full[:half + 1]
    padded[K * L - (L - half - 1):] = spec_full[half + 1:]
    acfK = np.fft.ifft(padded).real * K
    j = np.arange(K * L)
    mK = np.interp(j / K, np.arange(L), m)
    nsdfK = np.where(mK > 0, 2.0 * acfK / np.where(mK > 0, mK, 1.0), 0.0)
    return nsdfK, min_tau * K, max_tau * K, K


def detect_acfK4(fr, bounds):
    out = _nsdf_fine(fr, bounds, K=4)
    if out is None:
        return None
    nsdfK, mnK, mxK, K = out
    t, gmax = pick_peak(nsdfK, mnK, mxK)
    if t is None:
        return None
    ref = refine_parabolic(nsdfK, t, mnK, mxK)
    return SR / (ref / K)


def measure_fn(fn, sig, true_f, n, bounds, hop=1024, max_frames=None):
    errs = []
    frs = frames_of(sig, n, hop)
    if max_frames:
        frs = frs[:max_frames]
    for fr in frs:
        f = fn(fr, bounds)
        if f is not None:
            errs.append(cents(f, true_f))
    return np.array(errs)


def fmt(e):
    if len(e) == 0:
        return "ALL REJ"
    return f"med={np.median(e):+6.3f} max={np.max(np.abs(e)):5.3f}"


print("=" * 100)
print("PART 4a — diagnostic: raw bias at 0.1-sample tau steps near G6 (harmonic, f32fft+parabolic)")
print("  (was the 0.5-step calibration grid blind to the oscillation?)")
print("=" * 100)
for tau_true in np.arange(29.8, 31.61, 0.2):
    f = SR / tau_true
    e = measure_fn(shipped, harmonic_tone(f, 0.5), f, N_HI, BOUNDS_HI)
    print(f"  tau={tau_true:5.2f} frac={tau_true % 1:.2f} f={f:8.2f}: {fmt(e)}")

print()
print("=" * 100)
print("PART 4b — exact fractional-NSDF refiner ('frac') vs shipped, 10 frames/case")
print("=" * 100)
CASES_B = [
    ("harm 440",    harmonic_tone(440.0, 0.5),   440.0,   4096,  (100, 1500)),
    ("harm 880",    harmonic_tone(880.0, 0.5),   880.0,   4096,  (100, 1500)),
    ("harm 1046.5", harmonic_tone(1046.5, 0.5),  1046.5,  4096,  (100, 1500)),
    ("harm 1318.5", harmonic_tone(1318.51, 0.5), 1318.51, N_HI,  BOUNDS_HI),
    ("harm G6",     harmonic_tone(1567.98, 0.5), 1567.98, N_HI,  BOUNDS_HI),
    ("harm 1760",   harmonic_tone(1760.0, 0.5),  1760.0,  N_HI,  BOUNDS_HI),
    ("harm 1888",   harmonic_tone(1888.12, 0.5), 1888.12, N_HI,  BOUNDS_HI),
    ("harm 1975.5", harmonic_tone(1975.53, 0.5), 1975.53, N_HI,  BOUNDS_HI),
    ("sine G6",     sine_tone(1567.98, 0.5),     1567.98, N_HI,  BOUNDS_HI),
    ("sine 1975.5", sine_tone(1975.53, 0.5),     1975.53, N_HI,  BOUNDS_HI),
]
for name, sig, f, n_, b_ in CASES_B:
    e0 = measure_fn(shipped, sig, f, n_, b_, max_frames=10)
    e1 = measure_fn(detect_frac, sig, f, n_, b_, max_frames=10)
    print(f"{name:14s} shipped {fmt(e0)} | frac {fmt(e1)}")

print()
print("=" * 100)
print("PART 4c — acf-interpolation x4 refiner ('acfK4') vs shipped: regression + sweep worst + extras")
print("=" * 100)
CASES_C = [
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
    ("harm 1416",   harmonic_tone(1415.89, 0.5), 1415.89, N_HI,  BOUNDS_HI),
    ("harm G6",     harmonic_tone(1567.98, 0.5), 1567.98, N_HI,  BOUNDS_HI),
    ("harm 1589",   harmonic_tone(1588.66, 0.5), 1588.66, N_HI,  BOUNDS_HI),
    ("harm 1783",   harmonic_tone(1782.50, 0.5), 1782.50, N_HI,  BOUNDS_HI),
    ("harm 1888",   harmonic_tone(1888.12, 0.5), 1888.12, N_HI,  BOUNDS_HI),
    ("harm 1975.5", harmonic_tone(1975.53, 0.5), 1975.53, N_HI,  BOUNDS_HI),
    ("harm 2000",   harmonic_tone(2000.0, 0.5),  2000.0,  N_HI,  BOUNDS_HI),
    ("sine 1046.5", sine_tone(1046.5, 0.5),      1046.5,  N_HI,  BOUNDS_HI),
    ("sine G6",     sine_tone(1567.98, 0.5),     1567.98, N_HI,  BOUNDS_HI),
    ("sine 1975.5", sine_tone(1975.53, 0.5),     1975.53, N_HI,  BOUNDS_HI),
]
for name, sig, f, n_, b_ in CASES_C:
    e0 = measure_fn(shipped, sig, f, n_, b_)
    e1 = measure_fn(detect_acfK4, sig, f, n_, b_)
    print(f"{name:14s} shipped {fmt(e0)} | acfK4 {fmt(e1)}")

print()
print("--- 4c-ii. SNR 20 dB + inharmonicity ---")
rng = np.random.default_rng(42)
for f in (440.0, 1567.98):
    base = harmonic_tone(f, 0.5)
    sp = np.mean(base ** 2)
    noisy = base + rng.normal(0, np.sqrt(sp / 100.0), len(base))
    e0 = measure_fn(shipped, noisy, f, N_HI, BOUNDS_HI)
    e1 = measure_fn(detect_acfK4, noisy, f, N_HI, BOUNDS_HI)
    print(f"harm {f:8.2f} +20dB shipped {fmt(e0)} | acfK4 {fmt(e1)}")

def stretched_tone(freq, dur, B, sr=SR):
    t = np.arange(int(dur * sr)) / sr
    y = np.zeros_like(t)
    for k, a in enumerate((1.0, 0.6, 0.35, 0.2, 0.12, 0.07), start=1):
        fk = k * freq * np.sqrt((1 + B * k * k) / (1 + B))
        y += a * np.sin(2 * np.pi * fk * t)
    return y / np.max(np.abs(y)) * 0.7

for B in (1e-4, 3e-4):
    for f in (440.0, 1567.98):
        sig = stretched_tone(f, 0.5, B)
        e0 = measure_fn(shipped, sig, f, N_HI, BOUNDS_HI)
        e1 = measure_fn(detect_acfK4, sig, f, N_HI, BOUNDS_HI)
        print(f"B={B:g} f={f:8.2f}      shipped {fmt(e0)} | acfK4 {fmt(e1)}")

print()
print("=" * 100)
print("PART 4d — FINE tau-table (0.1 steps, tau 24-70, harmonic-calibrated on f32fft+parabolic)")
print("=" * 100)
from g6_bench_core import refine_parabolic as _rp

def refined_tau_of(fr):
    out = compute_nsdf(fr, SR, *BOUNDS_HI, 0.009, 'f32fft')
    if out is None:
        return None
    nsdf, mn, mx = out
    t, _ = pick_peak(nsdf, mn, mx)
    if t is None:
        return None
    return _rp(nsdf, t, mn, mx)

ct, cb = [], []
for tau_true in np.arange(24.0, 70.01, 0.1):
    f = SR / tau_true
    sig = harmonic_tone(f, 0.5)
    rts, biases = [], []
    for fr in frames_of(sig, N_HI)[:12]:
        rt = refined_tau_of(fr)
        if rt is not None:
            rts.append(rt)
            biases.append(cents(SR / rt, f))
    if rts:
        ct.append(np.median(rts))
        cb.append(np.median(biases))
ct = np.array(ct)
cb = np.array(cb)
o = np.argsort(ct)
ct, cb = ct[o], cb[o]
print(f"table: {len(ct)} points, bias range [{cb.min():+.3f}, {cb.max():+.3f}]c")

def fine_corr(tau_ref):
    return float(np.interp(tau_ref, ct, cb))

def shipped_finetable(fr, bounds):
    from g6_bench_core import detect2
    out = compute_nsdf(fr, SR, bounds[0], bounds[1], 0.009, 'f32fft')
    if out is None:
        return None
    nsdf, mn, mx = out
    t, _ = pick_peak(nsdf, mn, mx)
    if t is None:
        return None
    rt = _rp(nsdf, t, mn, mx)
    if bounds == BOUNDS_HI and rt <= 72:
        return (SR / rt) / (2.0 ** (fine_corr(rt) / 1200.0))
    return SR / rt

EVAL_D = [
    ("harm G6 (calib recipe)", harmonic_tone(1567.98, 0.5), 1567.98),
    ("harm 1046.5",            harmonic_tone(1046.5, 0.5),  1046.5),
    ("harm 1318.5",            harmonic_tone(1318.51, 0.5), 1318.51),
    ("harm 1760",              harmonic_tone(1760.0, 0.5),  1760.0),
    ("sine G6",                sine_tone(1567.98, 0.5),     1567.98),
    ("sine 1046.5",            sine_tone(1046.5, 0.5),      1046.5),
    ("clarinet odd 1568~",     harmonic_tone(1567.98, 0.5, harmonics=(1.0, 0.0, 0.55, 0.0, 0.28, 0.0, 0.1)), 1567.98),
    ("H2>H1 1568~",            harmonic_tone(1567.98, 0.5, harmonics=(0.5, 1.0, 0.3, 0.15)), 1567.98),
    ("stretched B=1e-4 G6",    stretched_tone(1567.98, 0.5, 1e-4), 1567.98),
]
for name, sig, f in EVAL_D:
    e0 = measure_fn(shipped, sig, f, N_HI, BOUNDS_HI)
    e1 = measure_fn(shipped_finetable, sig, f, N_HI, BOUNDS_HI)
    print(f"{name:24s} shipped {fmt(e0)} | fine-table {fmt(e1)}")
print()
print("DONE")
