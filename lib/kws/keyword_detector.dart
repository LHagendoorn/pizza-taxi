import 'dart:async';

import 'keyword_event.dart';

/// Turns microphone audio into keyword events.
///
/// The app only talks to this interface, so the engine (sherpa-onnx today)
/// can be swapped, and tests can use [FakeKeywordDetector].
abstract class KeywordDetector {
  /// Keyword events, in the order they were heard.
  Stream<KeywordEvent> get events;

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
  bool listening = false;

  @override
  Stream<KeywordEvent> get events => _controller.stream;

  /// Pretends [keyword] was heard at [time] (default: now).
  void hear(String keyword, {DateTime? time}) {
    if (listening) {
      _controller.add(KeywordEvent(keyword, time ?? DateTime.now()));
    }
  }

  @override
  Future<void> start() async => listening = true;

  @override
  Future<void> stop() async => listening = false;

  @override
  Future<void> dispose() => _controller.close();
}
