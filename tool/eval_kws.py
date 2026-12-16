"""Task 0.3: measure keyword spotting on recorded audio.

Replays a WAV file through the same model the app uses and compares what it
heard with a labels file, for each threshold you ask for.

Usage:
  python3 tool/eval_kws.py recording.wav labels.csv --keywords TAXI PIZZA UNDO \
      --thresholds 0.1 0.15 0.2 0.25 0.3 --boost 1.0

labels.csv has one line per shouted keyword: `seconds,KEYWORD`, for example
`12.4,TAXI`. Lines starting with # are ignored. Times can be rough: a
detection counts as a hit if it is within --tolerance seconds after the label
(default 2.5; the detector fires at the end of the word or phrase).

Output per threshold: hits, misses and false detections per keyword, plus
false detections per 10 minutes of audio.
"""
import argparse
import csv
import pathlib
import sys
import wave

import numpy as np
import sentencepiece
import sherpa_onnx
from scipy.signal import lfilter

ROOT = pathlib.Path(__file__).resolve().parent.parent
KWS = ROOT / "assets/kws"
SR = 16000


def read_wav(path):
    with wave.open(str(path)) as f:
        if f.getsampwidth() != 2:
            sys.exit(f"{path}: only 16-bit PCM WAV is supported")
        sr, ch = f.getframerate(), f.getnchannels()
        x = np.frombuffer(f.readframes(f.getnframes()), dtype=np.int16)
    x = x.astype(np.float32).reshape(-1, ch).mean(axis=1) / 32768.0
    if sr != SR:
        n = int(len(x) * SR / sr)
        x = np.interp(np.linspace(0, len(x) - 1, n), np.arange(len(x)), x)
    return x.astype(np.float32)


def read_labels(path):
    labels = []
    with open(path, newline="") as f:
        for row in csv.reader(f):
            if not row or row[0].strip().startswith("#"):
                continue
            labels.append((float(row[0]), row[1].strip().upper()))
    return sorted(labels)


def keywords_file(words, out):
    sp = sentencepiece.SentencePieceProcessor(model_file=str(KWS / "bpe.model"))
    lines = [" ".join(sp.encode(w, out_type=str)) + " @" + w for w in words]
    out.write_text("\n".join(lines) + "\n")
    return out


def make_spotter(kw_path, threshold, boost):
    return sherpa_onnx.KeywordSpotter(
        tokens=str(KWS / "tokens.txt"),
        encoder=str(KWS / "encoder.int8.onnx"),
        decoder=str(KWS / "decoder.int8.onnx"),
        joiner=str(KWS / "joiner.int8.onnx"),
        keywords_file=str(kw_path),
        keywords_threshold=threshold,
        keywords_score=boost,
        num_threads=2,
    )


def detect(audio, kw_path, threshold, boost):
    """One long stream, like the app with 'listen per phrase' off."""
    spotter = make_spotter(kw_path, threshold, boost)
    stream = spotter.create_stream()
    hits = []
    chunk = SR // 10  # 100 ms, like the app's microphone chunks
    for start in range(0, len(audio), chunk):
        stream.accept_waveform(SR, audio[start:start + chunk])
        while spotter.is_ready(stream):
            spotter.decode_stream(stream)
            kw = spotter.get_result(stream)
            if kw:
                hits.append(((start + chunk) / SR, kw))
                spotter.reset_stream(stream)
    return hits


def high_pass(x, cutoff=150.0):
    """Same 2nd-order Butterworth high-pass as the app's wind filter."""
    w0 = 2 * np.pi * cutoff / SR
    alpha = np.sin(w0) / (2 * np.sqrt(0.5))
    c = np.cos(w0)
    a0 = 1 + alpha
    b = np.array([(1 + c) / 2, -(1 + c), (1 + c) / 2]) / a0
    a = np.array([1.0, -2 * c / a0, (1 - alpha) / a0])
    return lfilter(b, a, x).astype(np.float32)


def normalize_peak(x, target=0.5, max_gain=30.0):
    peak = float(np.abs(x).max()) if len(x) else 0.0
    if peak == 0:
        return x
    return (x * min(target / peak, max_gain)).astype(np.float32)


def detect_vad(audio, kw_path, threshold, boost, vad_threshold=0.35, normalize=True):
    """A fresh, padded stream per speech segment, like the app's default."""
    spotter = make_spotter(kw_path, threshold, boost)
    cfg = sherpa_onnx.VadModelConfig()
    cfg.silero_vad.model = str(KWS / "silero_vad.onnx")
    cfg.silero_vad.threshold = vad_threshold
    cfg.silero_vad.min_silence_duration = 0.25
    cfg.silero_vad.min_speech_duration = 0.1
    cfg.silero_vad.max_speech_duration = 3.0
    cfg.sample_rate = SR
    vad = sherpa_onnx.VoiceActivityDetector(cfg, buffer_size_in_seconds=30)
    pad_before, pad_after = np.zeros(SR // 2, np.float32), np.zeros(SR, np.float32)
    hits = []

    def spot(seg):
        x = np.asarray(seg.samples, np.float32)
        end = (seg.start + len(x)) / SR
        if normalize:
            x = normalize_peak(x)
        stream = spotter.create_stream()
        stream.accept_waveform(SR, np.concatenate([pad_before, x, pad_after]))
        stream.input_finished()
        while spotter.is_ready(stream):
            spotter.decode_stream(stream)
            kw = spotter.get_result(stream)
            if kw:
                hits.append((end, kw))
                spotter.reset_stream(stream)

    for start in range(0, len(audio) - 511, 512):
        vad.accept_waveform(audio[start:start + 512])
        while not vad.empty():
            spot(vad.front)
            vad.pop()
    vad.flush()
    while not vad.empty():
        spot(vad.front)
        vad.pop()
    return sorted(hits)


def debounce(detections, window):
    last, out = {}, []
    for t, kw in detections:
        if kw in last and t - last[kw] < window:
            continue
        last[kw] = t
        out.append((t, kw))
    return out


def score(labels, detections, tolerance):
    used = [False] * len(detections)
    result = {}
    for t_label, kw in labels:
        r = result.setdefault(kw, {"said": 0, "hit": 0, "false": 0})
        r["said"] += 1
        for i, (t_det, kw_det) in enumerate(detections):
            if not used[i] and kw_det == kw and 0 <= t_det - t_label <= tolerance:
                used[i] = True
                r["hit"] += 1
                break
    for i, (_, kw) in enumerate(detections):
        if not used[i]:
            result.setdefault(kw, {"said": 0, "hit": 0, "false": 0})["false"] += 1
    return result


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("wav")
    p.add_argument("labels")
    p.add_argument("--keywords", nargs="+", required=True)
    p.add_argument("--thresholds", nargs="+", type=float, default=[0.1, 0.15, 0.2, 0.25, 0.3])
    p.add_argument("--boost", type=float, default=1.0)
    p.add_argument("--tolerance", type=float, default=2.5)
    p.add_argument("--debounce", type=float, default=1.5)
    p.add_argument("--mode", choices=["vad", "stream"], default="vad",
                   help="vad: per speech segment (app default); stream: one long stream")
    p.add_argument("--vad-threshold", type=float, default=0.35, help="voice sensitivity (app default 0.35)")
    p.add_argument("--no-high-pass", action="store_true", help="turn off the wind filter")
    p.add_argument("--no-normalize", action="store_true", help="turn off level matching")
    p.add_argument("--max-false-per-10min", type=float, default=None,
                   help="exit with an error if the best threshold has more false detections than this")
    p.add_argument("--min-recall", type=float, default=None,
                   help="exit with an error if the best threshold hears less than this share (0-1)")
    args = p.parse_args(argv)

    words = [w.upper() for w in args.keywords]
    audio = read_wav(args.wav)
    if not args.no_high_pass:
        audio = high_pass(audio)
    labels = [l for l in read_labels(args.labels) if l[1] in words]
    minutes = len(audio) / SR / 60
    kw_path = keywords_file(words, pathlib.Path("/tmp/eval_keywords.txt"))

    print(f"{args.wav}: {minutes:.1f} min, {len(labels)} labelled keywords, "
          f"boost {args.boost}, mode {args.mode}")
    best = None
    for thr in args.thresholds:
        if args.mode == "vad":
            raw = detect_vad(audio, kw_path, thr, args.boost, args.vad_threshold, not args.no_normalize)
        else:
            raw = detect(audio, kw_path, thr, args.boost)
        dets = debounce(raw, args.debounce)
        res = score(labels, dets, args.tolerance)
        said = sum(r["said"] for r in res.values())
        hit = sum(r["hit"] for r in res.values())
        false = sum(r["false"] for r in res.values())
        recall = hit / said if said else 0.0
        false_10 = false / minutes * 10 if minutes else 0.0
        per_kw = "  ".join(f"{k} {r['hit']}/{r['said']} +{r['false']}" for k, r in sorted(res.items()))
        print(f"threshold {thr:.2f}: heard {hit}/{said} ({recall:.0%}), false {false} "
              f"({false_10:.1f} per 10 min)  |  {per_kw}")
        key = (false_10 <= (args.max_false_per_10min or float("inf")), recall, -false)
        if best is None or key > best[0]:
            best = (key, thr, recall, false_10)

    _, thr, recall, false_10 = best
    print(f"best threshold: {thr:.2f} (heard {recall:.0%}, {false_10:.1f} false per 10 min)")
    failed = False
    if args.min_recall is not None and recall < args.min_recall:
        print(f"FAIL: recall {recall:.0%} is below {args.min_recall:.0%}")
        failed = True
    if args.max_false_per_10min is not None and false_10 > args.max_false_per_10min:
        print(f"FAIL: {false_10:.1f} false per 10 min is above {args.max_false_per_10min}")
        failed = True
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
