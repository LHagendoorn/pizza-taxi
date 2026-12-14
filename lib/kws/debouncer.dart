import 'keyword_event.dart';

/// Drops repeats of the same keyword that arrive close together.
///
/// Teammates often shout together, and the spotter can fire twice on one
/// long shout; both should count as one point.
class KeywordDebouncer {
  KeywordDebouncer({this.window = const Duration(milliseconds: 1500)});

  /// Repeats of the same keyword within this window are dropped.
  final Duration window;

  final Map<String, DateTime> _lastAccepted = {};

  /// Returns true if [event] should count.
  bool accept(KeywordEvent event) {
    final last = _lastAccepted[event.keyword];
    if (last != null && event.time.difference(last) < window) {
      return false;
    }
    _lastAccepted[event.keyword] = event.time;
    return true;
  }

  /// Forgets all earlier keywords.
  void reset() => _lastAccepted.clear();
}
