/// A keyword heard by a [KeywordDetector].
class KeywordEvent {
  const KeywordEvent(this.keyword, this.time);

  /// The keyword label, for example `TAXI`.
  final String keyword;

  /// When the keyword was heard.
  final DateTime time;

  @override
  String toString() => 'KeywordEvent($keyword, $time)';
}
