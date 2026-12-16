import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart' show AndroidAudioSource;
import 'package:share_plus/share_plus.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../kws/debouncer.dart';
import '../kws/keyword_detector.dart';
import '../kws/keyword_event.dart';
import '../kws/keywords.dart';
import '../kws/sherpa_keyword_detector.dart';
import '../kws/wav.dart';

/// Everything the test screen lets you tune.
class DetectorSettings {
  const DetectorSettings({
    required this.keywords,
    this.threshold = 0.25,
    this.boost = 1.0,
    this.useVad = true,
    this.vadThreshold = 0.35,
    this.highPass = true,
    this.normalize = true,
    this.mic = const MicSettings(),
  });

  final List<KeywordSpec> keywords;
  final double threshold;
  final double boost;
  final bool useVad;
  final double vadThreshold;
  final bool highPass;
  final bool normalize;
  final MicSettings mic;
}

/// Builds a detector for the chosen settings.
typedef DetectorFactory = KeywordDetector Function(DetectorSettings settings);

KeywordDetector _sherpaFactory(DetectorSettings s) => SherpaKeywordDetector(
      keywords: s.keywords,
      threshold: s.threshold,
      boost: s.boost,
      useVad: s.useVad,
      vadThreshold: s.vadThreshold,
      highPass: s.highPass,
      normalize: s.normalize,
      mic: s.mic,
    );

/// Longest recording kept in memory, about 37 MB of samples.
const _maxRecording = Duration(minutes: 10);
const _sampleRate = 16000;

/// Task 0.1: a bare screen that shows every keyword the phone hears.
///
/// Used to test candidate words in a quiet room and on a real court
/// before the scoring app is built. It can also record what the
/// microphone hears, with the detected words, to share for tuning.
class SpikeScreen extends StatefulWidget {
  const SpikeScreen({
    super.key,
    this.detectorFactory = _sherpaFactory,
    this.shareFiles,
    this.saveDirectory = getTemporaryDirectory,
  });

  final DetectorFactory detectorFactory;

  /// Shares the saved files; defaults to the Android share sheet.
  final Future<void> Function(List<String> paths)? shareFiles;

  /// Where recordings are saved before sharing.
  final Future<Directory> Function() saveDirectory;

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
  double _vadThreshold = 0.35;
  bool _highPass = true;
  bool _normalize = true;
  AndroidAudioSource _source = AndroidAudioSource.voiceRecognition;
  bool _autoGain = true;
  bool _noiseSuppress = false;
  bool _record = true;

  KeywordDetector? _detector;
  final List<StreamSubscription<Object>> _subs = [];
  final _debouncer = KeywordDebouncer();
  final List<_LogEntry> _log = [];
  final Map<String, int> _counts = {};
  bool _listening = false;
  bool _starting = false;
  String? _error;

  double _levelDb = -120;
  bool _speech = false;
  final List<Float32List> _recording = [];
  int _recordedSamples = 0;
  DateTime? _startedAt;
  final List<KeywordEvent> _recordedEvents = [];
  List<String>? _savedFiles;

  List<KeywordSpec> get _keywords =>
      candidateKeywords.where((k) => _selected.contains(k.label)).toList();

  DetectorSettings get _settings => DetectorSettings(
        keywords: _keywords,
        threshold: _threshold,
        boost: _boost,
        useVad: _useVad,
        vadThreshold: _vadThreshold,
        highPass: _highPass,
        normalize: _normalize,
        mic: MicSettings(
          source: _source,
          autoGain: _autoGain,
          noiseSuppress: _noiseSuppress,
        ),
      );

  Future<void> _start() async {
    setState(() {
      _starting = true;
      _error = null;
      _savedFiles = null;
    });
    try {
      final detector = widget.detectorFactory(_settings);
      _subs
        ..add(detector.events.listen(_onKeyword))
        ..add(detector.frames.listen(_onFrame));
      _recording.clear();
      _recordedSamples = 0;
      _recordedEvents.clear();
      _startedAt = DateTime.now();
      await detector.start();
      _detector = detector;
      _debouncer.reset();
      unawaited(WakelockPlus.enable().catchError((_) {}));
      setState(() => _listening = true);
    } catch (e) {
      for (final s in _subs) {
        await s.cancel();
      }
      _subs.clear();
      setState(() => _error = '$e');
    } finally {
      setState(() => _starting = false);
    }
  }

  Future<void> _stop() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await _detector?.dispose();
    _detector = null;
    unawaited(WakelockPlus.disable().catchError((_) {}));
    setState(() {
      _listening = false;
      _levelDb = -120;
      _speech = false;
    });
    if (_record && _recordedSamples > 0) {
      await _saveRecording();
    }
  }

  void _onFrame(AudioFrame frame) {
    if (_record && _recordedSamples < _maxRecording.inSeconds * _sampleRate) {
      _recording.add(frame.samples);
      _recordedSamples += frame.samples.length;
    }
    setState(() {
      _levelDb = frame.peakDb;
      _speech = frame.speech;
    });
  }

  void _onKeyword(KeywordEvent event) {
    final counted = _debouncer.accept(event);
    _recordedEvents.add(event);
    setState(() {
      _log.insert(0, _LogEntry(event, counted: counted));
      if (counted) {
        _counts[event.keyword] = (_counts[event.keyword] ?? 0) + 1;
      }
    });
  }

  Future<void> _saveRecording() async {
    try {
      final dir = await widget.saveDirectory();
      final t = _startedAt ?? DateTime.now();
      final stamp = '${t.year}${_two(t.month)}${_two(t.day)}-'
          '${_two(t.hour)}${_two(t.minute)}${_two(t.second)}';
      final wav = File('${dir.path}/pizza-taxi-$stamp.wav');
      await wav.writeAsBytes(encodeWav(_recording, sampleRate: _sampleRate));
      final csv = File('${dir.path}/pizza-taxi-$stamp-detected.csv');
      final s = _settings;
      final lines = [
        '# seconds,keyword (detected by the app, not what was said)',
        '# threshold=${s.threshold} boost=${s.boost} perPhrase=${s.useVad} '
            'vad=${s.vadThreshold} windFilter=${s.highPass} '
            'levelMatch=${s.normalize} mic=${s.mic.source.name} '
            'autoGain=${s.mic.autoGain} noiseSuppress=${s.mic.noiseSuppress}',
        for (final e in _recordedEvents)
          '${(e.time.difference(t).inMilliseconds / 1000).toStringAsFixed(2)},'
              '${e.keyword}',
      ];
      await csv.writeAsString('${lines.join('\n')}\n');
      setState(() => _savedFiles = [wav.path, csv.path]);
    } catch (e) {
      setState(() => _error = 'Could not save the recording: $e');
    }
  }

  Future<void> _share() async {
    final files = _savedFiles;
    if (files == null) return;
    final share = widget.shareFiles ??
        (paths) => SharePlus.instance.share(
              ShareParams(files: [for (final p in paths) XFile(p)]),
            );
    await share(files);
  }

  void _clear() => setState(() {
        _log.clear();
        _counts.clear();
      });

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _detector?.dispose();
    WakelockPlus.disable().catchError((_) {});
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final last = _log.isEmpty ? null : _log.first;
    final locked = _listening;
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
                  onSelected: locked
                      ? null
                      : (on) => setState(() {
                            on
                                ? _selected.add(k.label)
                                : _selected.remove(k.label);
                          }),
                ),
            ],
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Record audio to share'),
            subtitle: const Text(
                'Keeps up to 10 minutes on the phone; share it after Stop'),
            value: _record,
            onChanged: locked ? null : (v) => setState(() => _record = v),
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Advanced settings'),
            children: [
              _SliderRow(
                label: 'Threshold',
                help: 'Lower hears more, but also more wrong words',
                value: _threshold,
                min: 0.05,
                max: 0.6,
                onChanged:
                    locked ? null : (v) => setState(() => _threshold = v),
              ),
              _SliderRow(
                label: 'Boost',
                help: 'Higher hears more, but also more wrong words',
                value: _boost,
                min: 0.5,
                max: 3.0,
                onChanged: locked ? null : (v) => setState(() => _boost = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Listen per phrase'),
                subtitle: const Text(
                    'Checks each shout separately; off = one long stream'),
                value: _useVad,
                onChanged: locked ? null : (v) => setState(() => _useVad = v),
              ),
              _SliderRow(
                label: 'Voice sensitivity',
                help: 'Lower notices quieter, farther voices (per phrase only)',
                value: _vadThreshold,
                min: 0.1,
                max: 0.8,
                onChanged: locked || !_useVad
                    ? null
                    : (v) => setState(() => _vadThreshold = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Wind filter'),
                subtitle: const Text('Removes low rumble below 150 Hz'),
                value: _highPass,
                onChanged:
                    locked ? null : (v) => setState(() => _highPass = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Level match'),
                subtitle: const Text(
                    'Makes quiet and loud shouts equally loud (per phrase only)'),
                value: _normalize,
                onChanged: locked || !_useVad
                    ? null
                    : (v) => setState(() => _normalize = v),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Microphone mode'),
                trailing: DropdownButton<AndroidAudioSource>(
                  value: _source,
                  onChanged:
                      locked ? null : (v) => setState(() => _source = v!),
                  items: const [
                    DropdownMenuItem(
                      value: AndroidAudioSource.voiceRecognition,
                      child: Text('Voice recognition'),
                    ),
                    DropdownMenuItem(
                      value: AndroidAudioSource.unprocessed,
                      child: Text('Raw'),
                    ),
                    DropdownMenuItem(
                      value: AndroidAudioSource.mic,
                      child: Text('Standard'),
                    ),
                    DropdownMenuItem(
                      value: AndroidAudioSource.camcorder,
                      child: Text('Video'),
                    ),
                  ],
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Phone auto gain'),
                value: _autoGain,
                onChanged:
                    locked ? null : (v) => setState(() => _autoGain = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Phone noise suppression'),
                value: _noiseSuppress,
                onChanged:
                    locked ? null : (v) => setState(() => _noiseSuppress = v),
              ),
            ],
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const Key('listen'),
            onPressed: _starting || _selected.isEmpty
                ? null
                : (_listening ? _stop : _start),
            icon: Icon(_listening ? Icons.stop : Icons.mic),
            label: Text(_listening ? 'Stop listening' : 'Start listening'),
            style:
                FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
          ),
          if (_savedFiles != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('share'),
              onPressed: _share,
              icon: const Icon(Icons.share),
              label: Text(
                  'Share recording (${(_recordedSamples / _sampleRate).round()} s)'),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          if (_listening) ...[
            const SizedBox(height: 16),
            _LevelMeter(levelDb: _levelDb, speech: _speech, perPhrase: _useVad),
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
              subtitle:
                  entry.counted ? null : const Text('repeat, not counted'),
              trailing: Text(_time(entry.event.time)),
              enabled: entry.counted,
            ),
        ],
      ),
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

String _time(DateTime t) =>
    '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';

/// Shows how loud the microphone hears things and whether it hears a voice.
class _LevelMeter extends StatelessWidget {
  const _LevelMeter({
    required this.levelDb,
    required this.speech,
    required this.perPhrase,
  });

  final double levelDb;
  final bool speech;
  final bool perPhrase;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Show -60 dB (very quiet) to 0 dB (clipping).
    final fill = ((levelDb + 60) / 60).clamp(0.0, 1.0);
    final hint = levelDb < -40
        ? 'Very quiet: shout louder or move the phone closer'
        : levelDb > -3
            ? 'Clipping: too loud'
            : 'Level OK';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('Mic level ${levelDb.round()} dB'),
            const Spacer(),
            if (perPhrase)
              Row(children: [
                Icon(Icons.circle,
                    size: 14,
                    color: speech
                        ? theme.colorScheme.primary
                        : theme.colorScheme.outlineVariant),
                const SizedBox(width: 4),
                Text(speech ? 'Voice heard' : 'No voice'),
              ]),
          ],
        ),
        const SizedBox(height: 4),
        LinearProgressIndicator(value: fill, minHeight: 10),
        const SizedBox(height: 4),
        Text(hint, style: theme.textTheme.bodySmall),
      ],
    );
  }
}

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
