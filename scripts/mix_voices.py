"""Добавляет к 10 голосам Supertonic ещё 10: средние значения пар исходных стилей.
Аргументы: исходный voice.bin и файл результата."""
import array, struct, sys
data = open(sys.argv[1], "rb").read()
n, a, b, n2, c, d = struct.unpack("<6q", data[:48])
assert (n, a, b, n2, c, d) == (10, 50, 256, 10, 8, 16), "неизвестная структура файла"
v = array.array("f", data[48:]); x, y = a * b, c * d
assert len(v) == n * (x + y)
pairs = [(0, 2), (1, 4), (3, 2), (0, 4), (1, 3), (5, 6), (7, 8), (9, 5), (6, 8), (7, 9)]
def grow(part, size):
    out = array.array("f", part)
    for i, j in pairs: out.extend((p + q) / 2 for p, q in zip(part[i * size:(i + 1) * size], part[j * size:(j + 1) * size]))
    return out
with open(sys.argv[2], "wb") as f:
    f.write(struct.pack("<6q", 20, a, b, 20, c, d)); f.write(grow(v[:n * x], x).tobytes()); f.write(grow(v[n * x:], y).tobytes())
