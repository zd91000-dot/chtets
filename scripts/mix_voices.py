"""Добавляет к 10 голосам Supertonic ещё 22: 10 средних значений пар
исходных стилей и 12 выразительных, отобранных по размаху интонации.
Аргументы: исходный voice.bin и файл результата."""
import array, struct, sys
data = open(sys.argv[1], "rb").read()
n, a, b, n2, c, d = struct.unpack("<6q", data[:48])
assert (n, a, b, n2, c, d) == (10, 50, 256, 10, 8, 16), "неизвестная структура файла"
v = array.array("f", data[48:]); x, y = a * b, c * d
assert len(v) == n * (x + y)
pairs = [(0, 2), (1, 4), (3, 2), (0, 4), (1, 3), (5, 6), (7, 8), (9, 5), (6, 8), (7, 9)]
# (голос, второй голос) - смесь; (голос, число) - усиление отличий голоса от среднего по его группе.
expressive = [(1, .35), (1, 2), (2, .7), (1, .7), (2, .35), (0, 1), (5, .35), (5, 8), (7, .7), (6, 9), (9, .35), (8, 9)]
def grow(part, size):
    get = lambda i: part[i * size:(i + 1) * size]
    out = array.array("f", part)
    for i, j in pairs + expressive:
        if isinstance(j, int): out.extend((p + q) / 2 for p, q in zip(get(i), get(j)))
        else:
            group = [get(k) for k in (range(5) if i < 5 else range(5, 10))]
            out.extend(v + j * (v - sum(m) / 5) for v, *m in zip(get(i), *group))
    return out
with open(sys.argv[2], "wb") as f:
    f.write(struct.pack("<6q", 32, a, b, 32, c, d)); f.write(grow(v[:n * x], x).tobytes()); f.write(grow(v[n * x:], y).tobytes())
