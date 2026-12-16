import 'dart:async';
import 'dart:typed_data';

import 'keyword_event.dart';

/// A chunk of microphone audio as the detector saw it, for level meters and
/// test recordings.
class AudioFrame {
  const AudioFrame(this.samples, {required this.peakDb, required this.speech});

  /// Raw microphone samples in [-1, 1], 16 kHz mono, before any filtering.
  final Float32List samples;

  /// Peak level of [samples] in dBFS (0 = clipping, -120 = silence).
  final double peakDb;

  /// True while the voice detector hears speech.
  final bool speech;
}

/// Turns microphone audio into keyword events.
///
/// The app only talks to this interface, so the engine (sherpa-onnx today)
/// can be swapped, and tests can use [FakeKeywordDetector].
abstract class KeywordDetector {
  /// Keyword events, in the order they were heard.
  Stream<KeywordEvent> get events;

  /// Microphone audio while listening, about every 100 ms.
  Stream<AudioFrame> get frames;

  /// Starts listening to the microphone.
  Future<void> start();

  /// Stops listening. [start] can be called again afterwards.
  Future<void> stop();

  /// Releases native resources. The detector can't be used afterwards.
  Future<void> dispose();
}

/// A detector driven by hand, for tests and UI work without a microphone.
class FakeKeywordDetector implements KeywordDetector {
  final _controller = StreamController<KeywordEvent>.broadcast();
  final _frames = StreamController<AudioFrame>.broadcast();
  bool listening = false;

  @override
  Stream<KeywordEvent> get events => _controller.stream;

  @override
  Stream<AudioFrame> get frames => _frames.stream;

  /// Pretends [keyword] was heard at [time] (default: now).
  void hear(String keyword, {DateTime? time}) {
    if (listening) {
      _controller.add(KeywordEvent(keyword, time ?? DateTime.now()));
    }
  }

  /// Pretends the microphone delivered [frame].
  void feed(AudioFrame frame) {
    if (listening) _frames.add(frame);
  }

  @override
  Future<void> start() async => listening = true;

  @override
  Future<void> stop() async => listening = false;

  @override
  Future<void> dispose() async {
    await _controller.close();
    await _frames.close();
  }
}
