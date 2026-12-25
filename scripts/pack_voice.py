"""Сжимает голос Piper: числа модели хранятся по 8 бит с общим множителем на каждые 32 числа.
Приложение разворачивает их обратно в исходный формат (App/Speech/VoicePack.swift), поэтому скорость не меняется.
Запуск: python3 scripts/pack_voice.py model.onnx model.pack"""
import array, struct, sys
import numpy as np


def varint(b, i):
    r = s = 0
    while True:
        c = b[i]; i += 1
        r |= (c & 127) << s; s += 7
        if c < 128: return r, i


def fields(b, i, end):
    while i < end:
        k, i = varint(b, i)
        n, w = k >> 3, k & 7
        if w == 0: v, i = varint(b, i); yield n, v, 0
        elif w == 2:
            l, i = varint(b, i); yield n, i, l; i += l
        elif w == 5: yield n, i, 4; i += 4
        elif w == 1: yield n, i, 8; i += 8
        else: raise ValueError("protobuf")


def weights(b):
    """Места в файле, где лежат большие массивы float32."""
    for n, at, size in fields(b, 0, len(b)):
        if n != 7: continue
        for m, a, s in fields(b, at, at + size):
            if m != 5: continue
            kind = raw = None
            for f, x, l in fields(b, a, a + s):
                if f == 2: kind = x
                if f == 9: raw = (x, l)
            if kind == 1 and raw and raw[1] >= 4096: yield raw


BLOCK = 32
def squeeze(x):
    n = len(x); p = np.zeros(-(-n // BLOCK) * BLOCK, "<f4"); p[:n] = x; p = p.reshape(-1, BLOCK)
    k = np.abs(p).max(1) / 127; k[k == 0] = 1
    k = k.astype("<f4")
    return k, np.clip(np.rint(p / k[:, None]), -127, 127).astype("i1")


def pack(b):
    out, last = [b"TVP1" + struct.pack("<I", len(b))], 0
    for at, size in sorted(weights(b)):
        k, q = squeeze(np.frombuffer(b, "<f4", size // 4, at))
        out += [struct.pack("<II", at - last, size // 4), b[last:at], k.tobytes(), q.tobytes()]
        last = at + size
    out += [struct.pack("<II", len(b) - last, 0), b[last:]]
    return b"".join(out)


def unpack(p):
    assert p[:4] == b"TVP1"
    total, = struct.unpack_from("<I", p, 4); i, out = 8, []
    while True:
        plain, n = struct.unpack_from("<II", p, i); i += 8
        out.append(p[i:i + plain]); i += plain
        if n == 0: break
        blocks = -(-n // BLOCK)
        k = np.frombuffer(p, "<f4", blocks, i); i += blocks * 4
        q = np.frombuffer(p, "i1", blocks * BLOCK, i).reshape(-1, BLOCK); i += blocks * BLOCK
        out.append((q * k[:, None]).astype("<f4").reshape(-1)[:n].tobytes())
    r = b"".join(out); assert len(r) == total
    return r


if __name__ == "__main__":
    b = open(sys.argv[1], "rb").read(); p = pack(b)
    assert len(unpack(p)) == len(b)
    open(sys.argv[2], "wb").write(p)
    print(sys.argv[1], len(b) // 1000, "->", len(p) // 1000, "КБ")
