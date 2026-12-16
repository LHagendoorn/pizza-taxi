import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:pizza_taxi/kws/keyword_detector.dart';
import 'package:pizza_taxi/spike/spike_screen.dart';

void main() {
  late FakeKeywordDetector fake;

  Future<void> pumpScreen(WidgetTester tester,
      {Future<void> Function(List<String>)? share}) async {
    tester.view.physicalSize = const Size(1080, 5000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    fake = FakeKeywordDetector();
    await tester.pumpWidget(MaterialApp(
      home: SpikeScreen(
        detectorFactory: (_) => fake,
        shareFiles: share,
        saveDirectory: () => Directory.systemTemp.createTemp('pizza-taxi'),
      ),
    ));
  }

  testWidgets('shows heard keywords and drops quick repeats', (tester) async {
    await pumpScreen(tester);
    await tester.tap(find.byKey(const Key('listen')));
    await tester.pumpAndSettle();
    expect(fake.listening, isTrue);

    final t0 = DateTime(2026, 1, 1, 12);
    fake.hear('TAXI', time: t0);
    fake.hear('TAXI', time: t0.add(const Duration(milliseconds: 500)));
    fake.hear('PIZZA', time: t0.add(const Duration(seconds: 1)));
    await tester.pumpAndSettle();

    expect(find.text('TAXI: 1'), findsOneWidget);
    expect(find.text('PIZZA: 1'), findsOneWidget);
    expect(find.text('repeat, not counted'), findsOneWidget);
  });

  testWidgets('shows the mic level and shares a recording after stop',
      (tester) async {
    List<String>? shared;
    await pumpScreen(tester, share: (paths) async => shared = paths);
    await tester.tap(find.byKey(const Key('listen')));
    await tester.pumpAndSettle();

    fake.feed(AudioFrame(Float32List(1600), peakDb: -50, speech: false));
    await tester.pumpAndSettle();
    expect(find.text('Mic level -50 dB'), findsOneWidget);
    expect(find.textContaining('Very quiet'), findsOneWidget);
    fake.feed(AudioFrame(Float32List(1600), peakDb: -12, speech: true));
    await tester.pumpAndSettle();
    expect(find.text('Voice heard'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('listen')));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('share')));
    await tester.pumpAndSettle();
    expect(shared, hasLength(2));
    expect(shared!.first, endsWith('.wav'));
  });
}
