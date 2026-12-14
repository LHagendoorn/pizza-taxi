import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'keyword_detector.dart';
import 'keyword_event.dart';
import 'keywords.dart';
import 'pcm.dart';

const _sampleRate = 16000;
const _assetDir = 'assets/kws';
const _modelFiles = [
  'encoder.int8.onnx',
  'decoder.int8.onnx',
  'joiner.int8.onnx',
  'tokens.txt',
];

/// On-device keyword spotting with sherpa-onnx and the microphone.
class SherpaKeywordDetector implements KeywordDetector {
  SherpaKeywordDetector({
    required this.keywords,
    this.threshold = 0.25,
    this.boost = 1.0,
  });

  /// Words to listen for.
  final List<KeywordSpec> keywords;

  /// Trigger threshold, 0 to 1. Lower fires more easily.
  final double threshold;

  /// Boosting score for keyword paths in the search. Higher fires more easily.
  final double boost;

  final _events = StreamController<KeywordEvent>.broadcast();
  final _recorder = AudioRecorder();
  sherpa.KeywordSpotter? _spotter;
  sherpa.OnlineStream? _stream;
  StreamSubscription<Uint8List>? _audioSub;

  @override
  Stream<KeywordEvent> get events => _events.stream;

  Future<void> _init() async {
    if (_spotter != null) return;
    sherpa.initBindings();
    final dir = await getApplicationSupportDirectory();
    final paths = <String, String>{};
    for (final name in _modelFiles) {
      paths[name] = await _copyAsset('$_assetDir/$name', '${dir.path}/$name');
    }
    final keywordsFile = File('${dir.path}/keywords.txt');
    await keywordsFile.writeAsString(keywordsText(keywords));

    _spotter = sherpa.KeywordSpotter(
      sherpa.KeywordSpotterConfig(
        model: sherpa.OnlineModelConfig(
          transducer: sherpa.OnlineTransducerModelConfig(
            encoder: paths['encoder.int8.onnx']!,
            decoder: paths['decoder.int8.onnx']!,
            joiner: paths['joiner.int8.onnx']!,
          ),
          tokens: paths['tokens.txt']!,
          numThreads: 1,
          debug: false,
        ),
        keywordsFile: keywordsFile.path,
        keywordsThreshold: threshold,
        keywordsScore: boost,
      ),
    );
    _stream = _spotter!.createStream();
  }

  @override
  Future<void> start() async {
    if (_audioSub != null) return;
    await _init();
    if (!await _recorder.hasPermission()) {
      throw StateError('Microphone permission was not granted');
    }
    final audio = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: _sampleRate,
        numChannels: 1,
      ),
    );
    _audioSub = audio.listen(_onAudio);
  }

  void _onAudio(Uint8List bytes) {
    final spotter = _spotter!;
    final stream = _stream!;
    stream.acceptWaveform(
      samples: pcm16ToFloat32(bytes),
      sampleRate: _sampleRate,
    );
    while (spotter.isReady(stream)) {
      spotter.decode(stream);
      final keyword = spotter.getResult(stream).keyword;
      if (keyword.isNotEmpty) {
        spotter.reset(stream);
        _events.add(KeywordEvent(keyword, DateTime.now()));
      }
    }
  }

  @override
  Future<void> stop() async {
    await _audioSub?.cancel();
    _audioSub = null;
    await _recorder.stop();
    if (_spotter != null && _stream != null) {
      _stream!.free();
      _stream = _spotter!.createStream();
    }
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _recorder.dispose();
    _stream?.free();
    _spotter?.free();
    _stream = null;
    _spotter = null;
    await _events.close();
  }
}

Future<String> _copyAsset(String asset, String target) async {
  final data = await rootBundle.load(asset);
  final file = File(target);
  if (!await file.exists() || await file.length() != data.lengthInBytes) {
    await file.writeAsBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      flush: true,
    );
  }
  return target;
}
