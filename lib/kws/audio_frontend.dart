import 'dart:math' as math;
import 'dart:typed_data';

/// Second-order high-pass filter (Butterworth, RBJ biquad).
///
/// Removes wind rumble and handling noise below the voice band before the
/// voice detector and keyword spotter see the audio. Keeps state between
/// calls, so it can filter a stream chunk by chunk.
class HighPassFilter {
  HighPassFilter({this.cutoffHz = 150, this.sampleRate = 16000}) {
    final w0 = 2 * math.pi * cutoffHz / sampleRate;
    final alpha = math.sin(w0) / (2 * math.sqrt1_2);
    final cosW0 = math.cos(w0);
    final a0 = 1 + alpha;
    _b0 = (1 + cosW0) / 2 / a0;
    _b1 = -(1 + cosW0) / a0;
    _b2 = (1 + cosW0) / 2 / a0;
    _a1 = -2 * cosW0 / a0;
    _a2 = (1 - alpha) / a0;
  }

  final double cutoffHz;
  final int sampleRate;

  late final double _b0, _b1, _b2, _a1, _a2;
  double _x1 = 0, _x2 = 0, _y1 = 0, _y2 = 0;

  /// Filters [input] and returns a new list.
  Float32List process(Float32List input) {
    final out = Float32List(input.length);
    for (var i = 0; i < input.length; i++) {
      final x = input[i];
      final y = _b0 * x + _b1 * _x1 + _b2 * _x2 - _a1 * _y1 - _a2 * _y2;
      _x2 = _x1;
      _x1 = x;
      _y2 = _y1;
      _y1 = y;
      out[i] = y;
    }
    return out;
  }

  void reset() => _x1 = _x2 = _y1 = _y2 = 0;
}

/// Scales [segment] so its loudest sample reaches [targetPeak], boosting by
/// at most [maxGain]. A voice from across the court is often 10 to 20 times
/// quieter than one next to the phone.
Float32List normalizePeak(
  Float32List segment, {
  double targetPeak = 0.5,
  double maxGain = 30,
}) {
  var peak = 0.0;
  for (final s in segment) {
    final a = s.abs();
    if (a > peak) peak = a;
  }
  if (peak == 0) return segment;
  final gain = math.min(targetPeak / peak, maxGain);
  final out = Float32List(segment.length);
  for (var i = 0; i < segment.length; i++) {
    out[i] = segment[i] * gain;
  }
  return out;
}

/// Peak level of [samples] in dB relative to full scale (0 = clipping).
double peakDbfs(Float32List samples) {
  var peak = 0.0;
  for (final s in samples) {
    final a = s.abs();
    if (a > peak) peak = a;
  }
  return peak <= 1e-6 ? -120 : 20 * math.log(peak) / math.ln10;
}
