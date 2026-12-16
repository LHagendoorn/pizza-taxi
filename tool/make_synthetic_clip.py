"""Make a synthetic test clip with labels, for CI and quick checks.

Speaks keywords and everyday squash words ("out", "let", "sorry", ...) with
Piper voices (many speakers, English and Dutch), with random pauses,
background noise, optional court-like echo and ball-hit clicks, and writes a
WAV plus a labels CSV for tool/eval_kws.py.

A computer voice is not a person shouting in a squash court: use this to
compare settings and catch regressions. Real recordings (task 0.2) decide
the final thresholds.

Needs espeak-ng on PATH and one or more Piper voices from
https://github.com/k2-fsa/sherpa-onnx/releases/tag/tts-models
(for example vits-piper-en_US-libritts_r-medium, 904 speakers).

Usage:
  python3 tool/make_synthetic_clip.py \
      --voice vits-piper-en_US-libritts_r-medium:en-us \
      --voice vits-piper-nl_BE-nathalie-medium:nl \
      --keywords TAXI PIZZA UNDO --count 120 --echo --clicks --out /tmp/clip
"""
import argparse
import json
import os
import subprocess
import wave

import numpy as np
import sherpa_onnx

SR = 16000
DISTRACTORS = ["out", "let", "sorry", "here", "beer", "nice", "yes", "no", "mine",
               "again", "taxes", "peace", "piece of", "nice shot", "come on"]


class Voice:
    def __init__(self, spec):
        path, _, self.lang = spec.partition(":")
        self.lang = self.lang or "en-us"
        d = path.rstrip("/") + "/"
        model = [f for f in os.listdir(d) if f.endswith(".onnx")][0]
        with open(d + model + ".json") as f:
            self.speakers = json.load(f).get("num_speakers", 1)
        self.tts = sherpa_onnx.OfflineTts(sherpa_onnx.OfflineTtsConfig(model=sherpa_onnx.OfflineTtsModelConfig(
            vits=sherpa_onnx.OfflineTtsVitsModelConfig(model=d + model, tokens=d + "tokens.txt",
                                                       data_dir=d + "espeak-ng-data"),
            num_threads=2)))

    def say(self, word, speaker, speed):
        ipa = subprocess.run(["espeak-ng", "-q", "--ipa", "-v", self.lang, word + "!"],
                             capture_output=True, text=True, check=True).stdout.strip() + "!"
        g = sherpa_onnx.GenerationConfig()
        g.sid = speaker
        g.speed = speed
        g.phoneme_codepoints = [[ord(c) for c in ipa]]
        out = self.tts.generate(word, g)
        x = np.array(out.samples, np.float32)
        n = int(len(x) * SR / out.sample_rate)
        return np.interp(np.linspace(0, len(x) - 1, n), np.arange(len(x)), x).astype(np.float32)


def court_echo(x, rng):
    """Rough squash-court reverb: exponentially decaying noise impulse."""
    rt = rng.uniform(0.4, 1.0)  # seconds to decay 60 dB
    n = int(SR * rt)
    ir = rng.normal(0, 1, n) * np.exp(-6.9 * np.arange(n) / n)
    ir *= rng.uniform(0.3, 0.7) / np.sqrt(np.sum(ir ** 2))  # echo energy vs direct sound
    ir[0] = 1.0
    y = np.convolve(x, ir)[: len(x)]
    return (y / (np.abs(y).max() + 1e-9) * np.abs(x).max()).astype(np.float32)


def wind_noise(n, level, rng):
    """Gusty rumble: low-passed noise (mostly below ~300 Hz) with slow gusts."""
    from scipy.signal import butter, lfilter
    b, a = butter(2, 300 / (SR / 2))
    rumble = lfilter(b, a, rng.normal(0, 1, n))
    b, a = butter(1, 0.5 / (SR / 2))  # gusts every few seconds
    gust = np.abs(lfilter(b, a, rng.normal(0, 1, n)))
    gust = 0.3 + gust / (gust.max() + 1e-9)
    w = rumble * gust
    return (w / (np.abs(w).max() + 1e-9) * level * 3).astype(np.float32)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--voice", action="append", required=True, help="DIR[:espeak-lang], repeatable")
    p.add_argument("--keywords", nargs="+", required=True)
    p.add_argument("--count", type=int, default=30)
    p.add_argument("--seed", type=int, default=1)
    p.add_argument("--noise", type=float, default=0.02)
    p.add_argument("--echo", action="store_true", help="add court-like reverb")
    p.add_argument("--clicks", action="store_true", help="add ball-hit and shoe clicks")
    p.add_argument("--wind", type=float, default=0.0,
                   help="gusty low-frequency wind noise level, e.g. 0.05 (outdoors)")
    p.add_argument("--distance", type=float, default=1.0,
                   help="divide speech level by this (voice from across a court: 5 to 15)")
    p.add_argument("--out", required=True, help="path prefix; writes PREFIX.wav and PREFIX.csv")
    a = p.parse_args()

    voices = [Voice(v) for v in a.voice]
    rng = np.random.default_rng(a.seed)
    keywords = [w.lower() for w in a.keywords]
    parts, labels, t = [], [], 0.0
    for _ in range(a.count):
        gap = np.zeros(int(SR * rng.uniform(0.8, 1.6)), np.float32)
        # Half keywords, half everyday words that must not count.
        pool = keywords if rng.random() < 0.5 else DISTRACTORS
        w = pool[rng.integers(len(pool))]
        v = voices[rng.integers(len(voices))]
        speech = v.say(w, int(rng.integers(v.speakers)), float(rng.choice([0.8, 1.0, 1.2])))
        speech *= rng.uniform(0.3, 1.0) / a.distance
        t += len(gap) / SR
        if w in keywords:
            labels.append((round(t, 2), w.upper()))
        parts += [gap, speech]
        t += len(speech) / SR
    parts.append(np.zeros(SR, np.float32))
    x = np.concatenate(parts)
    if a.echo:
        x = court_echo(x, rng)
    if a.clicks:
        for _ in range(int(len(x) / SR * 1.5)):
            i = int(rng.integers(len(x) - 400))
            x[i:i + 400] += rng.normal(0, rng.uniform(0.1, 0.5), 400) * np.exp(-np.arange(400) / 60)
    if a.wind:
        x += wind_noise(len(x), a.wind, rng)
    x += rng.normal(0, a.noise, len(x)).astype(np.float32)
    pcm = (np.clip(x, -1, 1) * 32767).astype(np.int16)

    with wave.open(a.out + ".wav", "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(SR)
        f.writeframes(pcm.tobytes())
    with open(a.out + ".csv", "w") as f:
        f.write("# seconds,keyword (synthetic Piper voices, seed %d)\n" % a.seed)
        for s, w in labels:
            f.write(f"{s},{w}\n")
    print(f"wrote {a.out}.wav ({len(x) / SR:.0f} s) and {a.out}.csv ({len(labels)} keywords)")


if __name__ == "__main__":
    main()
