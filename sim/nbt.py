"""Minimal NBT writer (gzip-compressed, root compound named ""), the format OC hands out as a stack's "tag".

Python values: dict -> compound, list -> list (element type from the first element), str -> string,
Byte/Short/Int/Long/Double wrappers pick the exact tag; bool -> byte; int -> int; float -> double.
"""
import gzip
import struct


class Byte(int): pass
class Short(int): pass
class Int(int): pass
class Long(int): pass
class Double(float): pass


def _tag_of(v):
    if isinstance(v, bool) or isinstance(v, Byte): return 1
    if isinstance(v, Short): return 2
    if isinstance(v, Long): return 4
    if isinstance(v, (Int, int)): return 3
    if isinstance(v, (Double, float)): return 6
    if isinstance(v, (str, bytes)): return 8
    if isinstance(v, list): return 9
    if isinstance(v, dict): return 10
    raise TypeError("no NBT tag for %r" % (v,))


def _payload(v, tag):
    if tag == 1: return struct.pack(">b", int(v))
    if tag == 2: return struct.pack(">h", int(v))
    if tag == 3: return struct.pack(">i", int(v))
    if tag == 4: return struct.pack(">q", int(v))
    if tag == 6: return struct.pack(">d", float(v))
    if tag == 8:
        b = v.encode("utf-8") if isinstance(v, str) else v
        return struct.pack(">H", len(b)) + b
    if tag == 9:
        et = _tag_of(v[0]) if v else 1
        return struct.pack(">bi", et, len(v)) + b"".join(_payload(x, et) for x in v)
    if tag == 10:
        out = b""
        for k, x in v.items():
            t = _tag_of(x)
            kb = k.encode("utf-8")
            out += struct.pack(">b", t) + struct.pack(">H", len(kb)) + kb + _payload(x, t)
        return out + b"\x00"
    raise TypeError(tag)


def dumps(root, compress=True):
    raw = struct.pack(">b", 10) + struct.pack(">H", 0) + _payload(root, 10)
    return gzip.compress(raw, mtime=0) if compress else raw
