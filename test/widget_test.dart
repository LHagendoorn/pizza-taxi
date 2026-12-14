import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:pizza_taxi/kws/keyword_detector.dart';
import 'package:pizza_taxi/spike/spike_screen.dart';

void main() {
  testWidgets('shows heard keywords and drops quick repeats', (tester) async {
    final fake = FakeKeywordDetector();
    await tester.pumpWidget(MaterialApp(
      home: SpikeScreen(detectorFactory: (_, _, _) => fake),
    ));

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
    await tester.scrollUntilVisible(
      find.text('repeat, not counted'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('repeat, not counted'), findsOneWidget);
  });
}
