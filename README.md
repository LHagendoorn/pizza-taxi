# Pizza Taxi

Keeps score in squash (and other games) by listening: each player shouts their word ("Taxi!" or "Pizza!") to win a point, and the phone reads the score aloud. Everything runs on the phone; no audio leaves it.

Spec and plan: [Voice score keeper: spec and work plan](https://claude.ai/artifact/UnpuoZ3RQUzC7ggwnxmNMV).

## Status: keyword test (task 0.1)

The app is currently a test screen. Pick words, press **Start listening**, and shout. It shows every word it heard, a count per word, and repeats it ignored (the same word within 1.5 seconds counts once). Use the sliders to make it hear more easily (lower threshold, higher boost) or more strictly. **Listen per phrase** (on by default) checks each shout separately after a short pause; turning it off uses one long stream, which heard fewer keywords in tests.

**Record audio to share** (on by default) keeps what the microphone hears, up to 10 minutes. After **Stop**, tap **Share recording** to send the WAV and a list of the words the app detected. The level meter shows how loud the microphone hears you and whether it hears a voice at all.

**Advanced settings** has the detector knobs: threshold, boost, listen per phrase, voice sensitivity, wind filter (cuts rumble below 150 Hz), level match (boosts quiet shouts up to 30x), and microphone mode (default: voice recognition with the phone's auto gain).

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

`eval_kws.py` replays a 16-bit WAV through the same model and reports, per threshold, how many labelled words were heard, missed, and falsely heard. Labels are `seconds,KEYWORD` lines. `--mode vad` (default) matches the app's "listen per phrase"; `--mode stream` matches it switched off. `make_synthetic_clip.py` builds synthetic clips from Piper voices (many speakers, optional court echo and ball clicks); the one in `tool/testdata` is CI's regression check.

### What the synthetic tests showed (Dec 2026)

- Single words in quiet, 24 per word, 3 voice models with many speakers: Taxi 23/24, Pizza 21/24, Undo 16/24. The only false alarm in 136 other words: "pizzeria" heard as Pizza.
- Background hiss hurts Pizza most (its "zz" is a hiss-like sound). Noise removal and per-word boosting did not help.
- Court-like clip (echo, ball clicks, 72 keywords): listening per phrase heard 65%, one long stream 50%.
- A bigger general speech model (en-20M, 45 MB) was worse at single shouted words.
- Outdoors (Dec 16): a voice 6x quieter (from across a court) was heard 48% with the old settings and 68% with the new defaults (voice sensitivity 0.35, wind filter, level match). Wind alone near the phone was fine (60%). A distant voice plus strong wind fell to 7 to 19% whatever the settings; that needs a real recording to tune.
