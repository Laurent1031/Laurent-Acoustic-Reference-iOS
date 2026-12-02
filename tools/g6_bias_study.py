#!/usr/bin/env python3
"""G6 (1567.98 Hz) bias study — offline attribution + fix prototypes.

Extends tools/sim_detector.py (the float64 step-for-step replica of
AcousticReference/Audio/PitchDetector.swift). Adds:

  * precision='f32fft' — faithful emulation of the SHIPPED Swift pipeline:
    Float32 input/centering, vDSP-style Float32 FFT autocorrelation
    (complex64 FFT -> float32 power -> complex64 IFFT -> float32 real,
    scale self-calibrated by r(0) vs sum of squares, exactly as
    PitchDetector.autocorrelation does), Double recursive divisor,
    Double NSDF. precision='f64' is the sim_detector.py replica
    (float64 linear autocorrelation).
  * refinement variants on the same discrete NSDF: 'parabolic' (shipped),
    'cubic' (4-point cubic vertex, optionally gated to tau <= cubic_gate),
    plus an external tau-dependent correction table applied afterwards.
  * fractional-lag NSDF ground truth (band-limited fractional shift,
    float64) to split the total error into interpolation vs residual.

Nothing in the app sources is touched; this is a bench-only study.
"""
import numpy as np

SR = 48000.0
CLARITY = 0.58
RATIO = 0.88


# ---------------------------------------------------------------- NSDF core

def _acf_f64(x, max_tau):
    n = len(x)
    return np.correlate(x, x, mode='full')[n - 1: n + max_tau]


def _acf_f32fft(x32, max_tau):
    """Emulates PitchDetector.autocorrelation (vDSP Float32 FFT path)."""
    n = len(x32)
    m = 1
    while m < 2 * n:
        m <<= 1
    buf = np.zeros(m, dtype=np.complex64)
    buf[:n] = x32.astype(np.complex64)
    spec = np.fft.fft(buf)                                  # complex64
    power = (spec.real ** 2 + spec.imag ** 2).astype(np.float32)
    res = np.fft.ifft(power.astype(np.complex64))
    real = res.real.astype(np.float32)                      # Float result
    ss = np.sum(x32 * x32, dtype=np.float32)                # vDSP_svesq
    factor = float(ss) / float(real[0]) if real[0] != 0 else 1.0
    return real[:max_tau + 1].astype(np.float64) * factor


def compute_nsdf(samples, sr, min_freq, max_freq, rms_gate, precision):
    """Returns (nsdf, min_tau, max_tau) or None if gated/rejected early."""
    if precision == 'f32fft':
        xf = np.asarray(samples, dtype=np.float32)
        mean = np.float32(np.mean(xf, dtype=np.float32))    # vDSP_meanv
        centered = (xf - mean).astype(np.float32)
        xd = centered.astype(np.float64)                    # Double(centered[i])
        rms = float(np.sqrt(np.mean(xd * xd)))
    else:
        xd = np.asarray(samples, dtype=np.float64)
        xd = xd - xd.mean()
        centered = xd
        rms = float(np.sqrt(np.mean(xd * xd)))
    n = len(xd)
    if n < 4 or rms < rms_gate:
        return None
    min_tau = max(2, int(np.floor(sr / max_freq)))
    max_tau = min(n // 2, int(np.ceil(sr / min_freq)))
    if max_tau <= min_tau:
        return None
    acf = _acf_f32fft(centered, max_tau) if precision == 'f32fft' \
        else _acf_f64(xd, max_tau)
    nsdf = np.zeros(max_tau + 1)
    divisor = 2.0 * acf[0]
    for tau in range(1, max_tau + 1):
        a = xd[tau - 1]
        b = xd[n - tau]
        divisor -= a * a + b * b
        if tau >= min_tau:
            nsdf[tau] = (2.0 * acf[tau]) / divisor if divisor > 0 else 0.0
    return nsdf, min_tau, max_tau


def pick_peak(nsdf, min_tau, max_tau):
    """Identical peak-picking loops to PitchDetector.swift / sim_detector.py."""
    peaks = []
    global_max = 0.0
    tau = min_tau
    while tau <= max_tau and nsdf[tau] > 0:
        tau += 1
    while tau <= max_tau and nsdf[tau] <= 0:
        tau += 1
    cur_tau, cur_val = -1, -1.0
    while tau <= max_tau:
        if nsdf[tau] > 0:
            if nsdf[tau] > cur_val:
                cur_val = nsdf[tau]
                cur_tau = tau
        elif cur_tau != -1:
            peaks.append((cur_tau, cur_val))
            global_max = max(global_max, cur_val)
            cur_tau, cur_val = -1, -1.0
        tau += 1
    if cur_tau != -1:
        peaks.append((cur_tau, cur_val))
        global_max = max(global_max, cur_val)
    if not peaks or global_max < CLARITY:
        return None, global_max
    threshold = RATIO * global_max
    chosen = next((p for p in peaks if p[1] >= threshold), peaks[0])
    return chosen[0], global_max


# ---------------------------------------------------------------- refinements

def refine_parabolic(nsdf, t, min_tau, max_tau):
    if min_tau < t < max_tau:
        y1, y2, y3 = nsdf[t - 1], nsdf[t], nsdf[t + 1]
        denom = y1 - 2 * y2 + y3
        if abs(denom) > 1e-6:
            return t + 0.5 * (y1 - y3) / denom
    return float(t)


def refine_cubic(nsdf, t, min_tau, max_tau):
    """Vertex of the cubic through NSDF[t-1..t+2]; falls back to parabolic."""
    if not (min_tau < t and t + 2 <= max_tau):
        return refine_parabolic(nsdf, t, min_tau, max_tau)
    u = np.array([-1.0, 0.0, 1.0, 2.0])
    y = np.array([nsdf[t - 1], nsdf[t], nsdf[t + 1], nsdf[t + 2]])
    c = np.polyfit(u, y, 3)                    # c0 u^3 + c1 u^2 + c2 u + c3
    a, b, cc = 3 * c[0], 2 * c[1], c[2]        # derivative a u^2 + b u + cc
    if abs(a) < 1e-12:
        return refine_parabolic(nsdf, t, min_tau, max_tau)
    disc = b * b - 4 * a * cc
    if disc < 0:
        return refine_parabolic(nsdf, t, min_tau, max_tau)
    roots = [(-b + np.sqrt(disc)) / (2 * a), (-b - np.sqrt(disc)) / (2 * a)]
    cand = [r for r in roots if -1.0 <= r <= 1.0 and (6 * c[0] * r + 2 * c[1]) < 0]
    if not cand:
        return refine_parabolic(nsdf, t, min_tau, max_tau)
    return t + min(cand, key=abs)


REFINERS = {'parabolic': refine_parabolic, 'cubic': refine_cubic}


def detect2(samples, sr, min_freq, max_freq, rms_gate, precision='f64',
            interp='parabolic', cubic_gate=None, correction=None):
    """Full detector with switchable precision / interpolation / correction.
    correction: callable(refined_tau) -> bias in cents to subtract."""
    out = compute_nsdf(samples, sr, min_freq, max_freq, rms_gate, precision)
    if out is None:
        return None
    nsdf, min_tau, max_tau = out
    t, _ = pick_peak(nsdf, min_tau, max_tau)
    if t is None:
        return None
    if interp == 'cubic' and (cubic_gate is None or t <= cubic_gate):
        refined = refine_cubic(nsdf, t, min_tau, max_tau)
    else:
        refined = REFINERS[interp](nsdf, t, min_tau, max_tau)
    f = sr / refined
    if correction is not None:
        f = f / (2.0 ** (correction(refined) / 1200.0))
    return f


# ---------------------------------------------------------------- signals

def cents(est, true):
    return 1200.0 * np.log2(est / true)


def harmonic_tone(freq, dur, sr=SR, harmonics=(1.0, 0.6, 0.35, 0.2, 0.12, 0.07)):
    t = np.arange(int(dur * sr)) / sr
    y = np.zeros_like(t)
    for k, a in enumerate(harmonics, start=1):
        y += a * np.sin(2 * np.pi * freq * k * t)
    return y / np.max(np.abs(y)) * 0.7


def sine_tone(freq, dur, sr=SR):
    t = np.arange(int(dur * sr)) / sr
    return 0.7 * np.sin(2 * np.pi * freq * t)


def frames_of(sig, n, hop=1024):
    return [sig[s:s + n] for s in range(0, len(sig) - n + 1, hop)]


def measure(sig, true_f, n, bounds, hop=1024, **kw):
    errs = []
    for fr in frames_of(sig, n, hop):
        f = detect2(fr, SR, bounds[0], bounds[1], 0.009, **kw)
        if f is not None:
            errs.append(cents(f, true_f))
    return np.array(errs)


def stats(e):
    if len(e) == 0:
        return "ALL REJECTED"
    return (f"med={np.median(e):+7.3f}c p95|e|={np.percentile(np.abs(e), 95):6.3f}c "
            f"max|e|={np.max(np.abs(e)):6.3f}c n={len(e)}")


# ------------------------------------------------- fractional NSDF ground truth

def _frac_shift(x, shift, m):
    """y[j] = x(j + shift), band-limited, on zero-padded length-m grid."""
    spec = np.fft.rfft(x, m)
    k = np.arange(len(spec))
    return np.fft.irfft(spec * np.exp(2j * np.pi * k * shift / m), m)


def nsdf_fractional(x, tau, m):
    """Exact (float64) NSDF at fractional lag tau for one frame x."""
    n = len(x)
    y = _frac_shift(x, tau, m)               # y[i] = x(i + tau)
    k = int(np.floor(tau))
    lim = n - k
    r = float(np.dot(x[:lim], y[:lim]))
    mm = float(np.dot(x[:lim], x[:lim]) + np.dot(y[:lim], y[:lim]))
    return 2.0 * r / mm if mm > 0 else 0.0


def true_peak_tau(x, t_int, m):
    """Golden-section maximisation of fractional NSDF over [t-1, t+1]."""
    a, b = t_int - 1.0, t_int + 1.0
    gr = (np.sqrt(5) - 1) / 2
    c = b - gr * (b - a)
    d = a + gr * (b - a)
    fc, fd = nsdf_fractional(x, c, m), nsdf_fractional(x, d, m)
    for _ in range(48):
        if fc < fd:
            a, c, fc = c, d, fd
            d = a + gr * (b - a)
            fd = nsdf_fractional(x, d, m)
        else:
            b, d, fd = d, c, fc
            c = b - gr * (b - a)
            fc = nsdf_fractional(x, c, m)
    return 0.5 * (a + b)


# ================================================================ experiments

BOUNDS_HI = (200.0, 3000.0)   # recorded G6 test config, N=4096
N_HI = 4096

print("=" * 100)
print("PART 0 — bench sanity: f64 replica must reproduce sim_detector_results.txt")
print("=" * 100)
e = measure(sine_tone(440.0, 0.5), 440.0, 4096, (100, 1500))
print(f"sine 440        f64/parabolic  {stats(e)}   [recorded: med -0.000, max 0.004]")
e = measure(harmonic_tone(1567.98, 0.5), 1567.98, N_HI, BOUNDS_HI)
print(f"harmonic G6     f64/parabolic  {stats(e)}   [recorded: med -0.274, max 0.293]")
e = measure(harmonic_tone(1567.98, 0.5), 1567.98, N_HI, BOUNDS_HI, precision='f32fft')
print(f"harmonic G6     f32fft/parabolic {stats(e)}   [shipped-Swift emulation]")

print()
print("=" * 100)
print("PART 1 — reproduction: bias vs frequency, log sweep 55-2000 Hz")
print("  harmonic tones, N=4096, bounds (200,3000) for f>=200; f<200: N=16384, bounds (32,300)")
print("=" * 100)
print(f"{'freq':>9s} {'tau':>7s} | {'sine f64':^28s} | {'harm f64':^28s} | {'harm f32fft':^28s}")
sweep_rows = []
for f in np.concatenate([np.geomspace(55, 195, 10), np.geomspace(200, 2000, 41)]):
    if f < 200:
        n_, b_ = 16384, (32.0, 300.0)
        sig_s = sine_tone(f, 1.2)
        sig_h = harmonic_tone(f, 1.2)
    else:
        n_, b_ = N_HI, BOUNDS_HI
        sig_s = sine_tone(f, 0.5)
        sig_h = harmonic_tone(f, 0.5)
    es = measure(sig_s, f, n_, b_)
    eh = measure(sig_h, f, n_, b_)
    ef = measure(sig_h, f, n_, b_, precision='f32fft')
    med = lambda a: np.median(a) if len(a) else float('nan')
    mx = lambda a: np.max(np.abs(a)) if len(a) else float('nan')
    sweep_rows.append((f, SR / f, med(es), med(eh), med(ef)))
    print(f"{f:9.2f} {SR / f:7.2f} | med={med(es):+7.3f} max={mx(es):6.3f}      "
          f"| med={med(eh):+7.3f} max={mx(eh):6.3f}      | med={med(ef):+7.3f} max={mx(ef):6.3f}")

print()
print("bias vs tau (harmonic, f64 medians from sweep):")
for f, tau, _, mh, _ in sweep_rows:
    if 20 <= tau <= 900:
        print(f"  tau={tau:8.2f} (f={f:8.2f})  med={mh:+.3f}c")

print()
print("=" * 100)
print("PART 2 — attribution at selected pitches (harmonic, N=4096, bounds (200,3000))")
print("  total(f64) split via fractional-NSDF ground truth: interp part + residual;")
print("  precision part = total(f32fft) - total(f64) on identical frames.")
print("=" * 100)
M_FRAC = 1 << 17
for f in (659.26, 880.0, 1046.50, 1318.51, 1567.98, 1760.0, 1975.53):
    sig = harmonic_tone(f, 0.5)
    frs = frames_of(sig, N_HI)[:10]
    tot64, tot32, interp_part, resid = [], [], [], []
    for fr in frs:
        e64 = detect2(fr, SR, *BOUNDS_HI, 0.009, precision='f64')
        e32 = detect2(fr, SR, *BOUNDS_HI, 0.009, precision='f32fft')
        if e64 is None or e32 is None:
            continue
        tot64.append(cents(e64, f))
        tot32.append(cents(e32, f))
        out = compute_nsdf(fr, SR, *BOUNDS_HI, 0.009, 'f64')
        nsdf, mn, mx = out
        t, _ = pick_peak(nsdf, mn, mx)
        tau_par = refine_parabolic(nsdf, t, mn, mx)
        x = np.asarray(fr, dtype=np.float64)
        x = x - x.mean()
        tau_true = true_peak_tau(x, t, M_FRAC)
        err_par = 1200.0 * np.log2((SR / tau_par) / f)
        err_true = 1200.0 * np.log2((SR / tau_true) / f)
        interp_part.append(err_par - err_true)
        resid.append(err_true)
    m = lambda a: np.median(a)
    print(f"f={f:8.2f} tau={SR / f:6.2f}: total f64={m(tot64):+.3f}c  "
          f"interp={m(interp_part):+.3f}c  residual={m(resid):+.3f}c  "
          f"total f32fft={m(tot32):+.3f}c  precision part={m(tot32) - m(tot64):+.3f}c")


print()
print("=" * 100)
print("PART 3 — fix prototypes (bench only). Primary pipeline = f32fft (shipped emulation).")
print("=" * 100)

# ---- candidate 2: tau-dependent correction table, calibrated on f32fft+parabolic
def refined_tau_of(fr, precision='f32fft'):
    out = compute_nsdf(fr, SR, *BOUNDS_HI, 0.009, precision)
    if out is None:
        return None
    nsdf, mn, mx = out
    t, _ = pick_peak(nsdf, mn, mx)
    if t is None:
        return None
    return refine_parabolic(nsdf, t, mn, mx)

cal_tau, cal_bias = [], []
for tau_true in np.arange(24.0, 160.01, 0.5):
    f = SR / tau_true
    sig = harmonic_tone(f, 0.5)
    rts, biases = [], []
    for fr in frames_of(sig, N_HI):
        rt = refined_tau_of(fr)
        if rt is not None:
            rts.append(rt)
            biases.append(cents(SR / rt, f))
    if rts:
        cal_tau.append(np.median(rts))
        cal_bias.append(np.median(biases))
cal_tau = np.array(cal_tau)
cal_bias = np.array(cal_bias)
order = np.argsort(cal_tau)
cal_tau, cal_bias = cal_tau[order], cal_bias[order]

def correction(tau_ref):
    return float(np.interp(tau_ref, cal_tau, cal_bias))

print("correction table (calibrated on harmonic tones, f32fft+parabolic), sample rows:")
for tq in (26, 30.62, 36, 45.8, 54.9, 80, 109.1, 150):
    print(f"  refined tau={tq:7.2f} (f~{SR / tq:7.1f} Hz): bias {correction(tq):+.3f}c")

VARIANTS = [
    ("shipped f32fft+parabolic", dict(precision='f32fft')),
    ("cubic gated tau<=64",      dict(precision='f32fft', interp='cubic', cubic_gate=64)),
    ("cubic all tau",            dict(precision='f32fft', interp='cubic')),
    ("table-corrected",          dict(precision='f32fft', correction=correction)),
]

print()
print("--- 3a. regression set (original sim cases) ---")
REG = [
    ("sine 440",     sine_tone(440.0, 0.5),     440.0,   4096,  (100, 1500)),
    ("sine 442",     sine_tone(442.0, 0.5),     442.0,   4096,  (100, 1500)),
    ("harm 55",      harmonic_tone(55.0, 1.2),  55.0,    16384, (32, 300)),
    ("harm 110",     harmonic_tone(110.0, 0.6), 110.0,   8192,  (80, 600)),
    ("harm 196",     harmonic_tone(196.0, 0.5), 196.0,   4096,  (100, 1500)),
    ("harm 220",     harmonic_tone(220.0, 0.5), 220.0,   4096,  (100, 1500)),
    ("harm 440",     harmonic_tone(440.0, 0.5), 440.0,   4096,  (100, 1500)),
    ("harm 880",     harmonic_tone(880.0, 0.5), 880.0,   4096,  (100, 1500)),
    ("harm 1046.5",  harmonic_tone(1046.5, 0.5), 1046.5, 4096,  (100, 1500)),
    ("harm G6 1568", harmonic_tone(1567.98, 0.5), 1567.98, N_HI, BOUNDS_HI),
]
for name, sig, f, n_, b_ in REG:
    line = f"{name:15s}"
    for vname, kw in VARIANTS:
        e = measure(sig, f, n_, b_, **kw)
        line += f" | {vname.split()[0]:>7s} med={np.median(e):+6.3f} max={np.max(np.abs(e)):5.3f}"
    print(line)

print()
print("--- 3b. correction table on INDEPENDENT grid (tau offset +0.23 from calibration) ---")
for tau_true in np.arange(26.23, 100.0, 6.7):
    f = SR / tau_true
    sig = harmonic_tone(f, 0.5)
    e0 = measure(sig, f, N_HI, BOUNDS_HI, precision='f32fft')
    e1 = measure(sig, f, N_HI, BOUNDS_HI, precision='f32fft', correction=correction)
    e2 = measure(sig, f, N_HI, BOUNDS_HI, precision='f32fft', interp='cubic', cubic_gate=64)
    print(f"f={f:8.2f} tau={tau_true:6.2f}: shipped med={np.median(e0):+.3f} max={np.max(np.abs(e0)):.3f}"
          f" | table med={np.median(e1):+.3f} max={np.max(np.abs(e1)):.3f}"
          f" | cubic med={np.median(e2):+.3f} max={np.max(np.abs(e2)):.3f}")

print()
print("--- 3c. table robustness on PURE SINES (table was calibrated on harmonic tones) ---")
for f in (880.0, 1046.50, 1318.51, 1567.98, 1760.0, 1975.53):
    sig = sine_tone(f, 0.5)
    e0 = measure(sig, f, N_HI, BOUNDS_HI, precision='f32fft')
    e1 = measure(sig, f, N_HI, BOUNDS_HI, precision='f32fft', correction=correction)
    e2 = measure(sig, f, N_HI, BOUNDS_HI, precision='f32fft', interp='cubic', cubic_gate=64)
    print(f"sine f={f:8.2f}: shipped med={np.median(e0):+.3f} max={np.max(np.abs(e0)):.3f}"
          f" | table med={np.median(e1):+.3f} max={np.max(np.abs(e1)):.3f}"
          f" | cubic med={np.median(e2):+.3f} max={np.max(np.abs(e2)):.3f}")

print()
print("--- 3d. 20 dB SNR (seed 42, same protocol as sim_detector.py) ---")
rng = np.random.default_rng(42)
for f in (440.0, 1567.98):
    base = harmonic_tone(f, 0.5)
    sp = np.mean(base ** 2)
    noisy = base + rng.normal(0, np.sqrt(sp / 10 ** (20 / 10)), len(base))
    line = f"harm {f:8.2f} + 20dB"
    for vname, kw in VARIANTS:
        e = measure(noisy, f, N_HI, BOUNDS_HI, **kw)
        line += f" | {vname.split()[0]:>7s} med={np.median(e):+6.3f} max={np.max(np.abs(e)):5.3f}"
    print(line)

print()
print("--- 3e. inharmonicity boundary: stretched partials (piano-like, B=1e-4 / 3e-4) ---")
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
        e0 = measure(sig, f, N_HI, BOUNDS_HI, precision='f32fft')
        e2 = measure(sig, f, N_HI, BOUNDS_HI, precision='f32fft', interp='cubic', cubic_gate=64)
        e1 = measure(sig, f, N_HI, BOUNDS_HI, precision='f32fft', correction=correction)
        print(f"B={B:g} f={f:8.2f}: shipped med={np.median(e0):+.3f} max={np.max(np.abs(e0)):.3f}"
              f" | cubic med={np.median(e2):+.3f} max={np.max(np.abs(e2)):.3f}"
              f" | table med={np.median(e1):+.3f} max={np.max(np.abs(e1)):.3f}")
print()
print("DONE")
