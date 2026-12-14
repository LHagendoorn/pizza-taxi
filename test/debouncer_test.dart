import 'package:flutter_test/flutter_test.dart';
import 'package:pizza_taxi/kws/debouncer.dart';
import 'package:pizza_taxi/kws/keyword_event.dart';

void main() {
  final t0 = DateTime(2026, 1, 1, 12);
  KeywordEvent at(String k, int ms) =>
      KeywordEvent(k, t0.add(Duration(milliseconds: ms)));

  test('drops the same keyword inside the window', () {
    final d = KeywordDebouncer();
    expect(d.accept(at('TAXI', 0)), isTrue);
    expect(d.accept(at('TAXI', 1499)), isFalse);
    expect(d.accept(at('TAXI', 1500)), isTrue);
  });

  test('a dropped repeat does not extend the window', () {
    final d = KeywordDebouncer();
    expect(d.accept(at('TAXI', 0)), isTrue);
    expect(d.accept(at('TAXI', 1000)), isFalse);
    expect(d.accept(at('TAXI', 1600)), isTrue);
  });

  test('different keywords never block each other', () {
    final d = KeywordDebouncer();
    expect(d.accept(at('TAXI', 0)), isTrue);
    expect(d.accept(at('PIZZA', 100)), isTrue);
  });

  test('reset forgets earlier keywords', () {
    final d = KeywordDebouncer()..accept(at('TAXI', 0));
    d.reset();
    expect(d.accept(at('TAXI', 100)), isTrue);
  });
}
