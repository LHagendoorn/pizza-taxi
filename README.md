# Pizza Taxi

Keeps score in squash (and other games) by listening: each player shouts their word ("Taxi!" or "Pizza!") to win a point, and the phone reads the score aloud. Everything runs on the phone; no audio leaves it.

Spec and plan: [Voice score keeper: spec and work plan](https://claude.ai/artifact/UnpuoZ3RQUzC7ggwnxmNMV).

## Status: keyword test (task 0.1)

The app is currently a test screen. Pick words, press **Start listening**, and shout. It shows every word it heard, a count per word, and repeats it ignored (the same word within 1.5 seconds counts once). Use the sliders to make it hear more easily (lower threshold, higher boost) or more strictly.

What to try:
1. In a quiet room, say each word 10 times. Count how many the app shows.
2. On the court during a real game, with the phone at the side. Note misses and words it heard that nobody said.

## Install on an Android phone

Every CI run builds an APK. Open the latest run under **Actions**, download `pizza-taxi-apk`, unzip it, copy `app-release.apk` to the phone and open it (allow installing from unknown sources when asked).

## Develop

- Flutter 3.50 (`flutter test`, `flutter run`), Android only for now.
- Keyword spotting: [sherpa-onnx](https://k2-fsa.github.io/sherpa/onnx/kws/index.html) with the English GigaSpeech 3.3M model in `assets/kws` (int8 files, about 5 MB; see `assets/kws/MODEL_README.md`).
- `lib/kws/` holds the detector behind the `KeywordDetector` interface, a `FakeKeywordDetector` for tests, and the debouncer.

### Keyword tools (Python)

```sh
pip install -r tool/requirements.txt
python3 tool/tokenize_keywords.py TAXI PIZZA         # tokens for lib/kws/keywords.dart
python3 tool/eval_kws.py rec.wav labels.csv --keywords TAXI PIZZA UNDO
```

`eval_kws.py` replays a 16-bit WAV through the same model and reports, per threshold, how many labelled words were heard, missed, and falsely heard. Labels are `seconds,KEYWORD` lines. `make_synthetic_clip.py` builds the synthetic sample in `tool/testdata`, which CI uses as a regression check.
