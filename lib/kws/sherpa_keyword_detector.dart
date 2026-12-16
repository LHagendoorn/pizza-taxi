import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'audio_frontend.dart';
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
  'silero_vad.onnx',
];

/// Silence added around each speech segment before keyword spotting.
final _padBefore = Float32List(_sampleRate ~/ 2);
final _padAfter = Float32List(_sampleRate);

/// How the phone's microphone is opened.
class MicSettings {
  const MicSettings({
    this.source = AndroidAudioSource.voiceRecognition,
    this.autoGain = true,
    this.noiseSuppress = false,
  });

  /// Android audio source. `voiceRecognition` is tuned for speech at a
  /// distance; `unprocessed` is the raw microphone.
  final AndroidAudioSource source;

  /// Let the phone raise the level of quiet, distant voices.
  final bool autoGain;

  /// The phone's own noise suppression. Can also remove parts of shouts.
  final bool noiseSuppress;
}

/// On-device keyword spotting with sherpa-onnx and the microphone.
class SherpaKeywordDetector implements KeywordDetector {
  SherpaKeywordDetector({
    required this.keywords,
    this.threshold = 0.25,
    this.boost = 1.0,
    this.useVad = true,
    this.vadThreshold = 0.35,
    this.highPass = true,
    this.normalize = true,
    this.mic = const MicSettings(),
  });

  /// Words to listen for.
  final List<KeywordSpec> keywords;

  /// Trigger threshold, 0 to 1. Lower fires more easily.
  final double threshold;

  /// Boosting score for keyword paths in the search. Higher fires more easily.
  final double boost;

  /// Spot keywords per speech segment, found by a voice activity detector,
  /// each in a fresh stream. In tests this heard clearly more keywords than
  /// one long stream, which drifts after many non-keyword words. It also
  /// keeps the keyword model idle during silence.
  final bool useVad;

  /// Voice detector sensitivity, 0 to 1. Lower notices quieter voices.
  final double vadThreshold;

  /// Remove wind rumble below 150 Hz.
  final bool highPass;

  /// Bring each speech segment to the same loudness before spotting.
  final bool normalize;

  /// How the microphone is opened.
  final MicSettings mic;

  final _events = StreamController<KeywordEvent>.broadcast();
  final _frames = StreamController<AudioFrame>.broadcast();
  final _recorder = AudioRecorder();
  final _filter = HighPassFilter();
  sherpa.KeywordSpotter? _spotter;
  sherpa.OnlineStream? _stream;
  sherpa.VoiceActivityDetector? _vad;
  final _vadBuffer = <double>[];
  StreamSubscription<Uint8List>? _audioSub;

  @override
  Stream<KeywordEvent> get events => _events.stream;

  @override
  Stream<AudioFrame> get frames => _frames.stream;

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
    if (useVad) {
      _vad = sherpa.VoiceActivityDetector(
        config: sherpa.VadModelConfig(
          sileroVad: sherpa.SileroVadModelConfig(
            model: paths['silero_vad.onnx']!,
            threshold: vadThreshold,
            minSilenceDuration: 0.25,
            minSpeechDuration: 0.1,
            // Wind can keep the detector "on"; cut long segments so a shout
            // is still spotted within a few seconds.
            maxSpeechDuration: 3.0,
          ),
          sampleRate: _sampleRate,
          debug: false,
        ),
        bufferSizeInSeconds: 30,
      );
    }
  }

  @override
  Future<void> start() async {
    if (_audioSub != null) return;
    await _init();
    if (!await _recorder.hasPermission()) {
      throw StateError('Microphone permission was not granted');
    }
    final audio = await _recorder.startStream(
      RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: _sampleRate,
        numChannels: 1,
        autoGain: mic.autoGain,
        noiseSuppress: mic.noiseSuppress,
        androidConfig: AndroidRecordConfig(audioSource: mic.source),
      ),
    );
    _audioSub = audio.listen(_onAudio);
  }

  void _onAudio(Uint8List bytes) {
    final raw = pcm16ToFloat32(bytes);
    final samples = highPass ? _filter.process(raw) : raw;
    final vad = _vad;
    if (vad == null) {
      _spot(_stream!, samples);
    } else {
      // Silero VAD takes windows of exactly 512 samples.
      _vadBuffer.addAll(samples);
      while (_vadBuffer.length >= 512) {
        vad.acceptWaveform(Float32List.fromList(_vadBuffer.sublist(0, 512)));
        _vadBuffer.removeRange(0, 512);
        while (!vad.isEmpty()) {
          _spotSegment(vad.front().samples);
          vad.pop();
        }
      }
    }
    _frames.add(AudioFrame(
      raw,
      peakDb: peakDbfs(raw),
      speech: vad?.isDetected() ?? false,
    ));
  }

  /// Runs one speech segment through a fresh stream, padded with silence.
  void _spotSegment(Float32List segment) {
    final stream = _spotter!.createStream();
    try {
      final x = normalize ? normalizePeak(segment) : segment;
      stream.acceptWaveform(samples: _padBefore, sampleRate: _sampleRate);
      stream.acceptWaveform(samples: x, sampleRate: _sampleRate);
      stream.acceptWaveform(samples: _padAfter, sampleRate: _sampleRate);
      stream.inputFinished();
      _spot(stream, null);
    } finally {
      stream.free();
    }
  }

  void _spot(sherpa.OnlineStream stream, Float32List? samples) {
    final spotter = _spotter!;
    if (samples != null) {
      stream.acceptWaveform(samples: samples, sampleRate: _sampleRate);
    }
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
    _vad?.reset();
    _vadBuffer.clear();
    _filter.reset();
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _recorder.dispose();
    _stream?.free();
    _spotter?.free();
    _vad?.free();
    _vad = null;
    _stream = null;
    _spotter = null;
    await _events.close();
    await _frames.close();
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
