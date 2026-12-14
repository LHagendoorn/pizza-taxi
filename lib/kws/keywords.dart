/// A keyword the spotter listens for.
///
/// [tokens] is the word split into the model's BPE tokens, which the
/// sherpa-onnx keyword spotter needs. Generate it with
/// `python3 tool/tokenize_keywords.py TAXI PIZZA`.
class KeywordSpec {
  const KeywordSpec(this.label, this.tokens);

  /// The label reported when the word is heard, for example `TAXI`.
  final String label;

  /// BPE tokens for the word, for example `▁TA X I`.
  final String tokens;

  /// One line of a sherpa-onnx keywords file.
  String toKeywordsLine() => '$tokens @$label';
}

/// Candidate words for the spike, tokenized for the GigaSpeech 3.3M model.
///
/// Laurens wants random, funny words that work in English and Dutch.
/// The spike compares candidates so we can pick the default pair.
const candidateKeywords = <KeywordSpec>[
  KeywordSpec('TAXI', '▁TA X I'),
  KeywordSpec('PIZZA', '▁PI Z Z A'),
  KeywordSpec('PEER', '▁P E ER'),
  KeywordSpec('UNDO', '▁UN D O'),
  KeywordSpec('BINGO', '▁B ING O'),
  KeywordSpec('YAHOO', '▁ Y A HO O'),
  KeywordSpec('HOPPA', '▁HO PP A'),
  KeywordSpec('JIPPIE', '▁ J I PP I E'),
];

/// Builds the sherpa-onnx keywords text for [keywords].
String keywordsText(Iterable<KeywordSpec> keywords) =>
    keywords.map((k) => k.toKeywordsLine()).join('\n');
