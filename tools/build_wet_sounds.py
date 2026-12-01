#!/usr/bin/env python3
"""Synthesize dry, reverb-free outdoor water-drip and wet shake-off sounds for WorldReactions.

Writes Media/WorldReactions/WetDrip01.mp3 .. WetDrip06.mp3 and WetShake01..02.mp3.
Unlike dungeon/cave drip emitters, outdoor droplets dripping off wet clothes onto ground have
no room reverb tail and no hollow low-mid cavity boom: each droplet combines a brief damped
splash-tap transient, a tiny high-frequency upward Minnaert chirp, and a delicate micro-spray.
"""
from math import cos, exp, pi, sin
from pathlib import Path
import random
import struct
import subprocess
import wave

SAMPLE_RATE = 44100
TARGET_DIR = Path(__file__).resolve().parent.parent / "Media" / "WorldReactions"


def biquad_bandpass(samples, freq, q):
    """Apply a constant-skirt-gain biquad bandpass filter."""
    w0 = 2.0 * pi * freq / SAMPLE_RATE
    alpha = sin(w0) / (2.0 * q)
    cos_w0 = cos(w0)
    b0 = alpha
    b2 = -alpha
    a0 = 1.0 + alpha
    a1 = -2.0 * cos_w0
    a2 = 1.0 - alpha
    b0 /= a0
    b2 /= a0
    a1 /= a0
    a2 /= a0

    out = [0.0] * len(samples)
    x1 = x2 = y1 = y2 = 0.0
    for i, x0 in enumerate(samples):
        y0 = b0 * x0 + b2 * x2 - a1 * y1 - a2 * y2
        out[i] = y0
        x2, x1 = x1, x0
        y2, y1 = y1, y0
    return out


def biquad_highpass(samples, freq, q=0.707):
    """Remove low-frequency mud/rumble so droplets never sound hollow or cavernous."""
    w0 = 2.0 * pi * freq / SAMPLE_RATE
    alpha = sin(w0) / (2.0 * q)
    cos_w0 = cos(w0)
    b0 = (1.0 + cos_w0) * 0.5
    b1 = -(1.0 + cos_w0)
    b2 = (1.0 + cos_w0) * 0.5
    a0 = 1.0 + alpha
    a1 = -2.0 * cos_w0
    a2 = 1.0 - alpha
    b0 /= a0
    b1 /= a0
    b2 /= a0
    a1 /= a0
    a2 /= a0

    out = [0.0] * len(samples)
    x1 = x2 = y1 = y2 = 0.0
    for i, x0 in enumerate(samples):
        y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        out[i] = y0
        x2, x1 = x1, x0
        y2, y1 = y1, y0
    return out


def add_filtered_burst(buf, t_start, duration, freq, q, amp, attack, decay, rng):
    """Add a short shaped bandpass noise burst."""
    start_i = max(0, int(t_start * SAMPLE_RATE))
    n = min(len(buf) - start_i, int(duration * SAMPLE_RATE))
    if n <= 0:
        return
    raw = [rng.uniform(-1.0, 1.0) for _ in range(n)]
    filtered = biquad_bandpass(raw, freq, q)
    inv_sr = 1.0 / SAMPLE_RATE
    inv_decay = 1.0 / max(decay, 1e-4)
    for k in range(n):
        dt = k * inv_sr
        env = exp(-dt * inv_decay)
        if dt < attack:
            env *= dt / max(attack, 1e-5)
        buf[start_i + k] += amp * env * filtered[k]


def add_outdoor_droplet(buf, t_start, size, amp, rng):
    """Synthesize one natural, dry outdoor water droplet landing on damp ground/gear (zero cave reverb).

    A real outdoor droplet has a smooth, rounded upward-sweeping Minnaert liquid resonance
    (1150-2100 Hz rising ~1.55x over 15-24ms, zero room echo) paired with a very soft,
    warm mid-band liquid splash cushion (no harsh high-frequency static crackle).
    """
    # 1. Rounded liquid Minnaert bubble chirp (carries the unmistakable water character)
    start_i = max(0, int(t_start * SAMPLE_RATE))
    chirp_decay = 0.0085 * size * rng.uniform(0.88, 1.12)
    attack = 0.0022 * (size ** 0.4)
    n = min(len(buf) - start_i, int((attack + chirp_decay * 6.5) * SAMPLE_RATE))
    if n > 0:
        f0 = (1620.0 / (size ** 0.76)) * rng.uniform(0.92, 1.08)
        f_rise = f0 * rng.uniform(0.46, 0.64)
        tau_f = chirp_decay * 1.10
        inv_sr = 1.0 / SAMPLE_RATE
        inv_decay = 1.0 / chirp_decay
        phase = 0.0
        for k in range(n):
            dt = k * inv_sr
            inst_f = f0 + f_rise * (1.0 - exp(-dt / tau_f))
            phase += 2.0 * pi * inst_f * inv_sr
            env = exp(-dt * inv_decay)
            if dt < attack:
                env *= 0.5 - 0.5 * cos(pi * dt / attack)
            # Subtle soft second harmonic only during initial impact for organic warmth
            h2 = 0.12 * exp(-dt * inv_decay * 2.4) * sin(phase * 2.0 + 0.4)
            buf[start_i + k] += amp * 0.88 * env * (sin(phase) + h2)

    # 2. Soft muted liquid contact cushion (warm mid-band, smooth attack, zero harsh static)
    cushion_freq = (1750.0 / (size ** 0.35)) * rng.uniform(0.92, 1.08)
    cushion_decay = 0.011 * size * rng.uniform(0.88, 1.12)
    add_filtered_burst(buf, t_start, 0.055, cushion_freq, 1.60, amp * 0.48, 0.0028, cushion_decay, rng)

    # 2b. Whisper-quiet fine wet splatter sheen for outdoor ground realism
    add_filtered_burst(buf, t_start + 0.001, 0.045, 4100.0 * rng.uniform(0.90, 1.10), 1.40, amp * 0.12, 0.0030, 0.011 * size, rng)

    # 3. Very subtle tiny secondary micro-droplet rebound 10-16ms later (soft watery richness)
    rebound_t = t_start + 0.010 * size * rng.uniform(0.85, 1.15)
    r_start = max(0, int(rebound_t * SAMPLE_RATE))
    r_decay = 0.0058 * size
    r_attack = 0.0018
    rn = min(len(buf) - r_start, int((r_attack + r_decay * 6.0) * SAMPLE_RATE))
    if rn > 0:
        rf0 = (2550.0 / (size ** 0.65)) * rng.uniform(0.92, 1.08)
        rf_rise = rf0 * 0.36
        rtau = r_decay * 1.15
        inv_sr = 1.0 / SAMPLE_RATE
        r_inv = 1.0 / r_decay
        r_phase = 0.0
        r_amp = amp * 0.20
        for k in range(rn):
            dt = k * inv_sr
            inst_f = rf0 + rf_rise * (1.0 - exp(-dt / rtau))
            r_phase += 2.0 * pi * inst_f * inv_sr
            env = exp(-dt * r_inv)
            if dt < r_attack:
                env *= 0.5 - 0.5 * cos(pi * dt / r_attack)
            buf[r_start + k] += r_amp * env * sin(r_phase)


def finalize(buf, target_peak):
    """High-pass filter, apply smooth edge fades, and normalize to a gentle SFX peak."""
    buf = biquad_highpass(buf, 320.0, q=0.707)
    fade_in = min(len(buf), int(0.004 * SAMPLE_RATE))
    for i in range(fade_in):
        buf[i] *= 0.5 - 0.5 * cos(pi * i / max(fade_in, 1))
    fade_out = min(len(buf), int(0.030 * SAMPLE_RATE))
    for i in range(fade_out):
        buf[-1 - i] *= 0.5 - 0.5 * cos(pi * i / max(fade_out, 1))
    peak = max((abs(s) for s in buf), default=0.0)
    if peak > 1e-6:
        gain = target_peak / peak
        buf = [s * gain for s in buf]
    return buf


def build_drip_clip(seed, duration, drops, target_peak=0.26):
    rng = random.Random(seed)
    buf = [0.0] * int(SAMPLE_RATE * duration)
    for t_start, size, amp in drops:
        add_outdoor_droplet(buf, t_start, size, amp, rng)
    return finalize(buf, target_peak)


def build_shake_clip(seed, duration, drops, target_peak=0.32):
    """Soft watery shake-off flutter + scattered gentle outdoor droplets (for jump landing)."""
    rng = random.Random(seed)
    buf = [0.0] * int(SAMPLE_RATE * duration)
    # Soft warm watery swish (smooth envelope, no harsh static hiss)
    add_filtered_burst(buf, 0.008, 0.14, 1100.0, 1.15, 0.42, 0.020, 0.040, rng)
    add_filtered_burst(buf, 0.014, 0.12, 2200.0, 1.35, 0.24, 0.018, 0.034, rng)
    for t_start, size, amp in drops:
        add_outdoor_droplet(buf, t_start, size, amp, rng)
    return finalize(buf, target_peak)


def write_mp3(samples, target_path):
    pcm = struct.pack(f"<{len(samples)}h", *(int(round(max(-1.0, min(1.0, s)) * 32767.0)) for s in samples))
    wav_tmp = target_path.with_suffix(".tmp.wav")
    try:
        with wave.open(str(wav_tmp), "wb") as wf:
            wf.setnchannels(1)
            wf.setsampwidth(2)
            wf.setframerate(SAMPLE_RATE)
            wf.writeframes(pcm)
        subprocess.run(
            [
                "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
                "-i", str(wav_tmp),
                "-c:a", "libmp3lame", "-q:a", "2",
                str(target_path),
            ],
            check=True,
        )
    finally:
        if wav_tmp.exists():
            wav_tmp.unlink()


DRIP_SPECS = (
    ("WetDrip01.mp3", 26001, 0.24, ((0.012, 1.00, 1.00), (0.092, 0.76, 0.58))),
    ("WetDrip02.mp3", 26002, 0.16, ((0.014, 0.88, 1.00),)),
    ("WetDrip03.mp3", 26003, 0.30, ((0.012, 0.94, 0.95), (0.068, 0.72, 0.52), (0.148, 0.82, 0.68))),
    ("WetDrip04.mp3", 26004, 0.26, ((0.012, 0.80, 0.92), (0.122, 0.92, 0.74))),
    ("WetDrip05.mp3", 26005, 0.22, ((0.014, 1.08, 1.00), (0.064, 0.70, 0.45))),
    ("WetDrip06.mp3", 26006, 0.24, ((0.012, 0.74, 0.66), (0.104, 0.98, 1.00))),
)

SHAKE_SPECS = (
    (
        "WetShake01.mp3",
        26101,
        0.30,
        (
            (0.016, 0.95, 0.82),
            (0.044, 0.75, 0.58),
            (0.072, 1.02, 0.92),
            (0.108, 0.72, 0.50),
            (0.146, 0.84, 0.62),
        ),
    ),
    (
        "WetShake02.mp3",
        26102,
        0.28,
        (
            (0.014, 0.84, 0.75),
            (0.038, 1.00, 0.95),
            (0.068, 0.70, 0.48),
            (0.098, 0.90, 0.72),
            (0.132, 0.76, 0.54),
        ),
    ),
)


def main():
    TARGET_DIR.mkdir(parents=True, exist_ok=True)
    for filename, seed, duration, drops in DRIP_SPECS:
        samples = build_drip_clip(seed, duration, drops)
        out = TARGET_DIR / filename
        write_mp3(samples, out)
        print(f"wrote {out.name} ({out.stat().st_size} bytes, {duration:.2f}s)")
    for filename, seed, duration, drops in SHAKE_SPECS:
        samples = build_shake_clip(seed, duration, drops)
        out = TARGET_DIR / filename
        write_mp3(samples, out)
        print(f"wrote {out.name} ({out.stat().st_size} bytes, {duration:.2f}s)")


if __name__ == "__main__":
    main()
