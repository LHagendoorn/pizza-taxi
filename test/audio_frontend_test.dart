import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pizza_taxi/kws/audio_frontend.dart';
import 'package:pizza_taxi/kws/wav.dart';

Float32List sine(double hz, {int n = 16000, double amp = 0.5}) =>
    Float32List.fromList(
        [for (var i = 0; i < n; i++) amp * math.sin(2 * math.pi * hz * i / 16000)]);

double rms(Float32List x, {int skip = 4000}) {
  var s = 0.0;
  for (var i = skip; i < x.length; i++) {
    s += x[i] * x[i];
  }
  return math.sqrt(s / (x.length - skip));
}

void main() {
  test('wind filter removes rumble and keeps the voice band', () {
    final low = HighPassFilter().process(sine(40));
    final voice = HighPassFilter().process(sine(1000));
    expect(rms(low) / rms(sine(40)), lessThan(0.1));
    expect(rms(voice) / rms(sine(1000)), greaterThan(0.95));
  });

  test('filter state carries over between chunks', () {
    final whole = HighPassFilter().process(sine(300));
    final f = HighPassFilter();
    final a = f.process(Float32List.sublistView(sine(300), 0, 8000));
    final b = f.process(Float32List.sublistView(sine(300), 8000));
    expect(b[100], closeTo(whole[8100], 1e-6));
    expect(a.length + b.length, whole.length);
  });

  test('normalizePeak boosts quiet audio up to the cap', () {
    final quiet = sine(500, amp: 0.05);
    expect(peakDbfs(normalizePeak(quiet)), closeTo(20 * math.log(0.5) / math.ln10, 0.1));
    final whisper = sine(500, amp: 0.001);
    expect(normalizePeak(whisper, maxGain: 30)[4], closeTo(whisper[4] * 30, 1e-6));
    expect(normalizePeak(Float32List(10)), everyElement(0));
  });

  test('encodeWav writes a 16 kHz mono 16-bit file', () {
    final wav = encodeWav([Float32List.fromList([0, 1, -1])]);
    final d = ByteData.sublistView(wav);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(d.getUint32(24, Endian.little), 16000);
    expect(d.getUint16(34, Endian.little), 16);
    expect(d.getUint32(40, Endian.little), 6);
    expect(d.getInt16(46, Endian.little), 32767);
    expect(d.getInt16(48, Endian.little), -32767);
  });
}
