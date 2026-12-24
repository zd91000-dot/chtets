"""Готовит папку Stress из открытой модели Silero Stress (MIT, https://github.com/snakers4/silero-stress).
Нужны torch и silero-stress 1.5. Запуск: python scripts/make_stress.py Stress tests.json"""
import json
import re
import sys
import numpy as np
from silero_stress import load_accentor

out, tests = sys.argv[1:3]
full = load_accentor()
acc, homo = full.accentor, full.homosolver
POSITIONS = 400
blob, index = bytearray(), {}


def put(name, a, kind="f"):
    a = np.ascontiguousarray(a.detach().numpy() if hasattr(a, "detach") else a)
    blob.extend(b"\0" * (-len(blob) % 16))
    index[name] = [len(blob), a.size]
    blob.extend(a.astype("<f4" if kind == "f" else "i1").tobytes())


def quantized(w, holder):
    s, z = float(holder.scale), float(holder.zero_point)
    q = np.rint(w.detach().numpy() / s + z)
    assert q.min() >= -128 and q.max() <= 127 and np.abs((q - z) * s - w.detach().numpy()).max() < 1e-4
    return q, s, z


q, s1, z1 = quantized(acc.model.embedding.weight, acc.model)
put("ngrams", q, "b")
q, s2, z2 = quantized(homo.model.bert.embeddings.word_embeddings.weight, homo.model.bert)
put("words", q, "b")
for part in ("stress_clf", "yo_clf"):
    for n, p in getattr(acc.model, part).named_parameters():
        put(f"{part}.{n}", p)
for n, p in homo.model.named_parameters():
    if "word_embeddings" in n or "pooler" in n:
        continue
    if "position" in n:
        p = p[:POSITIONS]
    if "token_type" in n:
        p = p[0]
    put(n.replace("bert.encoder.layer.", "l").replace("bert.embeddings.", ""), p)
open(f"{out}/model.bin", "wb").write(blob)

grams = [None] * len(acc.model.embedding.ngram_dict)
for g, i in acc.model.embedding.ngram_dict.items():
    grams[i] = g
vocab = [""] * len(homo.tokenizer.vocab)
for g, i in homo.tokenizer.vocab.items():
    vocab[i] = g
assert not any("\n" in x for x in grams + vocab)
open(f"{out}/ngrams.txt", "w", encoding="utf8", newline="\n").write("\n".join(grams))
open(f"{out}/vocab.txt", "w", encoding="utf8", newline="\n").write("\n".join(vocab))
open(f"{out}/exceptions.txt", "w", encoding="utf8", newline="\n").write("\n".join(f"{w} {a} {b}" for w, (a, b) in acc.exceptions.items()))
phrases = {}
# Готовые фразы хранятся внутри скомпилированных выражений: достаём варианты и тексты.
for w, rx in homo.compiled_phrases.items():
    groups = re.findall(r"\(\?P<([^>]+)>\(\?<!\[а-яА-ЯёЁ\\-\]\)\(\?:(.*?)\)\(\?!\[а-яА-ЯёЁ\\-\]\)\)", rx.pattern)
    assert len(groups) == len(rx.groupindex), (w, rx.pattern[:300])
    phrases[w] = [[next(i for i, c in enumerate(g) if c.isupper()), g.lower(),
                   [re.sub(r"\\(.)", r"\1", p) for p in body.split("|")]] for g, body in groups]
json.dump({"tensors": index, "ngramScale": s1, "ngramZero": z1, "wordScale": s2, "wordZero": z2, "positions": POSITIONS,
           "homographs": {w: sorted(v) for w, v in homo.homodict.items()}, "phrases": phrases},
          open(f"{out}/model.json", "w", encoding="utf8"), ensure_ascii=False, separators=(",", ":"))

texts = [t.strip() for t in open("Tests/stress.txt", encoding="utf8") if t.strip()]
# Здесь приложение намеренно поправляет модель (см. Stress.swift).
fixes = {"что всё уж+е": "что все уж+е", "Он+а п+отом": "Он+а пот+ом"}


def expected(t):
    s = full(t, stress_single_vowel=False)
    for a, b in fixes.items():
        s = s.replace(a, b)
    return s


json.dump([[t, expected(t)] for t in texts], open(tests, "w", encoding="utf8"), ensure_ascii=False, indent=0)
print("MB", len(blob) / 1e6, "phrases", len(phrases), "tests", len(texts))
