"""Готовит голоса Silero v5_6_ru: добавляет четыре смешанных тембра и вдвое уменьшает файлы (32 бита -> 16).
Нужны onnx и numpy. Запуск: python make_silero.py папка_с_исходными папка_результата"""
import os
import sys
import numpy as np
import onnx
from onnx import helper, numpy_helper

MIX = [(2, 4), (1, 4), (1, 2), (0, 3)]
FILES = {"dur_predictor": "duration", "pitch_predictor": "pitch", "acoustic": "acoustic", "vocoder": "vocoder"}

for source, name in FILES.items():
    m = onnx.load(f"{sys.argv[1]}/{source}.onnx")
    g = m.graph
    del g.value_info[:]
    halves, casts, mixed = [], [], 0
    for i in list(g.initializer):
        w = numpy_helper.to_array(i)
        # Таблицы голосов: первая размерность равна числу дикторов.
        if source != "vocoder" and w.ndim and w.shape[0] == 5:
            w = np.concatenate([w] + [((w[a] + w[b]) / 2)[None] for a, b in MIX]).astype(w.dtype)
            mixed += 1
            i.CopyFrom(numpy_helper.from_array(w, i.name))
        if w.dtype == np.float32 and w.size >= 256 and np.abs(w).max() < 60000:
            g.initializer.remove(i)
            halves.append(numpy_helper.from_array(w.astype(np.float16), i.name + "_half"))
            casts.append(helper.make_node("Cast", [i.name + "_half"], [i.name], to=1, name=i.name + "_cast"))
    assert mixed == {"vocoder": 0, "acoustic": 2}.get(source, 1), (source, mixed)
    g.initializer.extend(halves)
    nodes = casts + list(g.node)
    del g.node[:]
    g.node.extend(nodes)
    onnx.save(m, f"{sys.argv[2]}/{name}.onnx")
    print(name, os.path.getsize(f"{sys.argv[2]}/{name}.onnx"))
