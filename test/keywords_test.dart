import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pizza_taxi/kws/keywords.dart';
import 'package:pizza_taxi/kws/pcm.dart';

void main() {
  test('every keyword token exists in the model vocabulary', () {
    final vocab = File('assets/kws/tokens.txt')
        .readAsLinesSync()
        .map((l) => l.split(' ').first)
        .toSet();
    for (final k in candidateKeywords) {
      for (final token in k.tokens.split(' ')) {
        expect(vocab, contains(token), reason: '${k.label}: $token');
      }
    }
  });

  test('keywords file has one line per keyword', () {
    expect(
      keywordsText(const [KeywordSpec('TAXI', '▁TA X I')]),
      '▁TA X I @TAXI',
    );
  });

  test('pcm16ToFloat32 scales and ignores a trailing byte', () {
    final bytes = Uint8List.fromList([0x00, 0x80, 0xff, 0x7f, 0x00, 0x00, 1]);
    final out = pcm16ToFloat32(bytes);
    expect(out.length, 3);
    expect(out[0], -1.0);
    expect(out[1], closeTo(1.0, 1e-4));
    expect(out[2], 0.0);
  });
}
