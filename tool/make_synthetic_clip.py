"""Make a synthetic test clip with labels, for CI and quick checks.

Speaks keywords and everyday squash words ("out", "let", "sorry", ...) with
a Piper voice, puts random pauses and background noise between them, and
writes a WAV plus a labels.csv for tool/eval_kws.py.

A computer voice is not a person shouting in a squash court: use this only
to catch regressions. Real recordings (task 0.2) decide the thresholds.

Needs: espeak-ng on PATH, and the Piper voice from
https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/vits-piper-en_US-lessac-medium.tar.bz2

Usage:
  python3 tool/make_synthetic_clip.py --voice-dir vits-piper-en_US-lessac-medium \
      --keywords TAXI PIZZA UNDO --count 30 --out tool/testdata/synthetic
"""
import argparse
import subprocess
import wave

import numpy as np
import sherpa_onnx

SR = 16000
DISTRACTORS = ["out", "let", "sorry", "here", "beer", "nice", "yes", "no", "mine", "again"]


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--voice-dir", required=True)
    p.add_argument("--keywords", nargs="+", required=True)
    p.add_argument("--count", type=int, default=30)
    p.add_argument("--seed", type=int, default=1)
    p.add_argument("--noise", type=float, default=0.02)
    p.add_argument("--out", required=True, help="path prefix; writes PREFIX.wav and PREFIX.csv")
    a = p.parse_args()

    d = a.voice_dir.rstrip("/") + "/"
    model = [f for f in __import__("os").listdir(d) if f.endswith(".onnx")][0]
    tts = sherpa_onnx.OfflineTts(sherpa_onnx.OfflineTtsConfig(model=sherpa_onnx.OfflineTtsModelConfig(
        vits=sherpa_onnx.OfflineTtsVitsModelConfig(model=d + model, tokens=d + "tokens.txt", data_dir=d + "espeak-ng-data"),
        num_threads=1)))

    def say(word, speed):
        ipa = subprocess.run(["espeak-ng", "-q", "--ipa", "-v", "en-us", word + "!"],
                             capture_output=True, text=True, check=True).stdout.strip() + "!"
        g = sherpa_onnx.GenerationConfig()
        g.speed = speed
        g.phoneme_codepoints = [[ord(c) for c in ipa]]
        out = tts.generate(word, g)
        x = np.array(out.samples, np.float32)
        n = int(len(x) * SR / out.sample_rate)
        return np.interp(np.linspace(0, len(x) - 1, n), np.arange(len(x)), x).astype(np.float32)

    rng = np.random.default_rng(a.seed)
    keywords = [w.lower() for w in a.keywords]
    parts, labels, t = [], [], 0.0
    for _ in range(a.count):
        gap = np.zeros(int(SR * rng.uniform(0.8, 1.6)), np.float32)
        # Half keywords, half everyday words that must not count.
        pool = keywords if rng.random() < 0.5 else DISTRACTORS
        w = pool[rng.integers(len(pool))]
        speech = say(w, [0.8, 1.0, 1.2][rng.integers(3)]) * rng.uniform(0.5, 1.0)
        t += len(gap) / SR
        if w.upper() in [k.upper() for k in a.keywords]:
            labels.append((round(t, 2), w.upper()))
        parts += [gap, speech]
        t += len(speech) / SR
    parts.append(np.zeros(SR, np.float32))
    x = np.concatenate(parts)
    x += rng.normal(0, a.noise, len(x)).astype(np.float32)
    pcm = (np.clip(x, -1, 1) * 32767).astype(np.int16)

    with wave.open(a.out + ".wav", "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(SR)
        f.writeframes(pcm.tobytes())
    with open(a.out + ".csv", "w") as f:
        f.write("# seconds,keyword (synthetic Piper voice, seed %d)\n" % a.seed)
        for s, w in labels:
            f.write(f"{s},{w}\n")
    print(f"wrote {a.out}.wav ({len(x) / SR:.0f} s) and {a.out}.csv ({len(labels)} keywords)")


if __name__ == "__main__":
    main()
