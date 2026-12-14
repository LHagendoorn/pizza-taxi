"""Print sherpa-onnx keyword lines for words, using the app's BPE model.

Usage: python3 tool/tokenize_keywords.py TAXI PIZZA "GO HOME"
Paste the token part into lib/kws/keywords.dart.
"""
import pathlib
import sys

import sentencepiece

ROOT = pathlib.Path(__file__).resolve().parent.parent
sp = sentencepiece.SentencePieceProcessor(model_file=str(ROOT / "assets/kws/bpe.model"))

for word in sys.argv[1:]:
    word = word.upper()
    print(" ".join(sp.encode(word, out_type=str)), "@" + word.replace(" ", "_"))
