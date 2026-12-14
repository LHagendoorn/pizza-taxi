import 'dart:typed_data';

/// Converts little-endian 16-bit PCM bytes to samples in [-1, 1].
///
/// A trailing odd byte is ignored.
Float32List pcm16ToFloat32(Uint8List bytes) {
  final count = bytes.length ~/ 2;
  final view = ByteData.sublistView(bytes);
  final out = Float32List(count);
  for (var i = 0; i < count; i++) {
    out[i] = view.getInt16(i * 2, Endian.little) / 32768.0;
  }
  return out;
}
