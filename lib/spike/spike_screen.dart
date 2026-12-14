import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../kws/debouncer.dart';
import '../kws/keyword_detector.dart';
import '../kws/keyword_event.dart';
import '../kws/keywords.dart';
import '../kws/sherpa_keyword_detector.dart';

/// Builds a detector for the chosen words and settings.
typedef DetectorFactory = KeywordDetector Function(
  List<KeywordSpec> keywords,
  double threshold,
  double boost,
  bool useVad,
);

KeywordDetector _sherpaFactory(
  List<KeywordSpec> keywords,
  double threshold,
  double boost,
  bool useVad,
) =>
    SherpaKeywordDetector(
      keywords: keywords,
      threshold: threshold,
      boost: boost,
      useVad: useVad,
    );

/// Task 0.1: a bare screen that shows every keyword the phone hears.
///
/// Used to test candidate words in a quiet room and on a real court
/// before the scoring app is built.
class SpikeScreen extends StatefulWidget {
  const SpikeScreen({super.key, this.detectorFactory = _sherpaFactory});

  final DetectorFactory detectorFactory;

  @override
  State<SpikeScreen> createState() => _SpikeScreenState();
}

class _LogEntry {
  _LogEntry(this.event, {required this.counted});
  final KeywordEvent event;
  final bool counted;
}

class _SpikeScreenState extends State<SpikeScreen> {
  final Set<String> _selected = {'TAXI', 'PIZZA', 'UNDO'};
  double _threshold = 0.25;
  double _boost = 1.0;
  bool _useVad = true;

  KeywordDetector? _detector;
  StreamSubscription<KeywordEvent>? _sub;
  final _debouncer = KeywordDebouncer();
  final List<_LogEntry> _log = [];
  final Map<String, int> _counts = {};
  bool _listening = false;
  bool _starting = false;
  String? _error;

  List<KeywordSpec> get _keywords =>
      candidateKeywords.where((k) => _selected.contains(k.label)).toList();

  Future<void> _start() async {
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      final detector = widget.detectorFactory(_keywords, _threshold, _boost, _useVad);
      _sub = detector.events.listen(_onKeyword);
      await detector.start();
      _detector = detector;
      _debouncer.reset();
      await WakelockPlus.enable().catchError((_) {});
      setState(() => _listening = true);
    } catch (e) {
      await _sub?.cancel();
      setState(() => _error = '$e');
    } finally {
      setState(() => _starting = false);
    }
  }

  Future<void> _stop() async {
    await _sub?.cancel();
    _sub = null;
    await _detector?.dispose();
    _detector = null;
    await WakelockPlus.disable().catchError((_) {});
    setState(() => _listening = false);
  }

  void _onKeyword(KeywordEvent event) {
    final counted = _debouncer.accept(event);
    setState(() {
      _log.insert(0, _LogEntry(event, counted: counted));
      if (counted) {
        _counts[event.keyword] = (_counts[event.keyword] ?? 0) + 1;
      }
    });
  }

  void _clear() => setState(() {
        _log.clear();
        _counts.clear();
      });

  @override
  void dispose() {
    _sub?.cancel();
    _detector?.dispose();
    WakelockPlus.disable().catchError((_) {});
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final last = _log.isEmpty ? null : _log.first;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Keyword test'),
        actions: [
          IconButton(
            tooltip: 'Clear',
            onPressed: _log.isEmpty ? null : _clear,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Words to listen for', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final k in candidateKeywords)
                FilterChip(
                  label: Text(k.label),
                  selected: _selected.contains(k.label),
                  onSelected: _listening
                      ? null
                      : (on) => setState(() {
                            on ? _selected.add(k.label) : _selected.remove(k.label);
                          }),
                ),
            ],
          ),
          const SizedBox(height: 16),
          _SliderRow(
            label: 'Threshold',
            help: 'Lower hears more, but also more wrong words',
            value: _threshold,
            min: 0.05,
            max: 0.6,
            onChanged: _listening ? null : (v) => setState(() => _threshold = v),
          ),
          _SliderRow(
            label: 'Boost',
            help: 'Higher hears more, but also more wrong words',
            value: _boost,
            min: 0.5,
            max: 3.0,
            onChanged: _listening ? null : (v) => setState(() => _boost = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Listen per phrase'),
            subtitle: const Text('Checks each shout separately; off = one long stream'),
            value: _useVad,
            onChanged: _listening ? null : (v) => setState(() => _useVad = v),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const Key('listen'),
            onPressed: _starting || _selected.isEmpty
                ? null
                : (_listening ? _stop : _start),
            icon: Icon(_listening ? Icons.stop : Icons.mic),
            label: Text(_listening ? 'Stop listening' : 'Start listening'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          const SizedBox(height: 24),
          Center(
            child: Text(
              last?.event.keyword ?? (_listening ? 'Listening…' : '—'),
              key: const Key('last'),
              style: theme.textTheme.displayMedium,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 16,
            alignment: WrapAlignment.center,
            children: [
              for (final k in _keywords)
                Text('${k.label}: ${_counts[k.label] ?? 0}',
                    style: theme.textTheme.titleLarge),
            ],
          ),
          const Divider(height: 32),
          for (final entry in _log)
            ListTile(
              dense: true,
              title: Text(entry.event.keyword),
              subtitle: entry.counted ? null : const Text('repeat, not counted'),
              trailing: Text(_time(entry.event.time)),
              enabled: entry.counted,
            ),
        ],
      ),
    );
  }
}

String _time(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:'
    '${t.minute.toString().padLeft(2, '0')}:'
    '${t.second.toString().padLeft(2, '0')}';

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.help,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final String help;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$label: ${value.toStringAsFixed(2)}'),
        Slider(value: value, min: min, max: max, onChanged: onChanged),
        Text(help, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}
