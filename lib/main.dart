import 'package:material_ui/material_ui.dart';

import 'spike/spike_screen.dart';

void main() {
  runApp(const PizzaTaxiApp());
}

class PizzaTaxiApp extends StatelessWidget {
  const PizzaTaxiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Pizza Taxi',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: Brightness.dark,
        ),
      ),
      home: const SpikeScreen(),
    );
  }
}
