import 'dart:typed_data';

/// Encodes mono float samples in [-1, 1] as a 16-bit PCM WAV file.
Uint8List encodeWav(List<Float32List> chunks, {int sampleRate = 16000}) {
  final count = chunks.fold<int>(0, (n, c) => n + c.length);
  final data = ByteData(44 + count * 2);
  void ascii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      data.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  data.setUint32(4, 36 + count * 2, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little); // PCM
  data.setUint16(22, 1, Endian.little); // mono
  data.setUint32(24, sampleRate, Endian.little);
  data.setUint32(28, sampleRate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  data.setUint32(40, count * 2, Endian.little);
  var offset = 44;
  for (final chunk in chunks) {
    for (final s in chunk) {
      final v = (s.clamp(-1.0, 1.0) * 32767).round();
      data.setInt16(offset, v, Endian.little);
      offset += 2;
    }
  }
  return data.buffer.asUint8List();
}
