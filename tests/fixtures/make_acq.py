#!/usr/bin/env python3
"""Write two small synthetic AcqKnowledge files (MIT, no subject data):

  synthetic-v3.acq  file revision 45 (AcqKnowledge 3.9 layout), little-endian,
                    uncompressed, interleaved samples, Latin-1 text
  synthetic-v4.acq  file revision 84 (AcqKnowledge 4.1 layout), big-endian
                    (old Mac byte order), zlib-compressed channels, UTF-8 text

Both hold the same recording, base rate 1000 Hz:

  "Pressure" (mmHg)  int16  divider 1   1000 samples  raw r = k mod 200 - 100,
                                                      value = 0.5 r - 1
  "Flow" (L/s)       float  divider 4   250 samples   value = 0.25 k
  "Count" (n)        int16  divider 10  100 samples   value = -k

and four event markers: "Start" at sample 0, "Mid" at sample 500 (on Flow in
the v4 file), "Late <e-acute>" at sample 900, and "Beyond" at sample 5000,
which lies past the end and should be reported, not shown.

The layouts follow bioread's header tables (https://github.com/uwmadison-chm/
bioread, MIT); bioread reads both files with the same values.

Usage: python3 tests/fixtures/make_acq.py tests/fixtures
"""
import os
import struct
import sys
import zlib

BASE_MS = 1.0  # sample time in ms -> 1000 Hz
CHANS = [
    # name, units, divider, points, kind ('h' int16 / 'd' float64), scale, offset, order
    ("Pressure", "mmHg", 1, 1000, "h", 0.5, -1.0, 1),
    ("Flow", "L/s", 4, 250, "d", 1.0, 0.0, 2),
    ("Count", "n", 10, 100, "h", 1.0, 0.0, 5),
]


def raw(ci, k):
    if ci == 0:
        return k % 200 - 100
    if ci == 1:
        return 0.25 * k
    return -k


MARKERS = [(0, -1, "Start"), (500, 2, "Mid"), (900, -1, "Late \u00e9"), (5000, -1, "Beyond")]


def put(buf, off, fmt, *vals):
    struct.pack_into(fmt, buf, off, *vals)


def text(buf, off, size, s, enc):
    b = s.encode(enc)[: size - 1]
    buf[off : off + len(b)] = b


def interleaved(e):
    out = bytearray()
    total = max(c[2] * c[3] for c in CHANS)
    for s in range(total):
        for ci, c in enumerate(CHANS):
            if s % c[2] == 0 and s // c[2] < c[3]:
                out += struct.pack(e + c[4], raw(ci, s // c[2]))
    return bytes(out)


def v3():
    e, enc, rev = "<", "latin-1", 45
    g = bytearray(2000)
    put(g, 0, e + "h", 0)
    put(g, 2, e + "i", rev)
    put(g, 6, e + "i", len(g))
    put(g, 10, e + "h", len(CHANS))
    put(g, 16, e + "d", BASE_MS)
    put(g, 1936, e + "i", 0)  # bCompressed
    out = bytearray(g)
    for name, units, div, n, kind, scale, offset, order in CHANS:
        h = bytearray(252)
        put(h, 0, e + "i", len(h))
        text(h, 6, 40, name, enc)
        text(h, 68, 20, units, enc)
        put(h, 88, e + "i", n)
        put(h, 92, e + "d", scale)
        put(h, 100, e + "d", offset)
        put(h, 108, e + "h", order)
        put(h, 250, e + "h", div)
        out += h
    out += struct.pack(e + "h", 4) + b"\0\0"  # foreign data header
    for c in CHANS:
        out += struct.pack(e + "hh", 8, 0) if c[4] == "d" else struct.pack(e + "hh", 2, 2)
    out += interleaved(e)
    items = bytearray()
    for sample, _ch, label in MARKERS:
        t = label.encode(enc)
        items += struct.pack(e + "ihhhh", sample, 0, 0, 0, len(t)) + t + b"\0"
    out += struct.pack(e + "ii", 8 + len(items), len(MARKERS)) + items
    out += b"\0" * 84  # marker metadata pre-header
    for i in range(len(MARKERS)):
        out += struct.pack(e + "i", i) + b"\0" * 24  # marker metadata items
    journal = "synthetic file".encode(enc)
    out += bytes([0x44, 0x33, 0x22, 0x11]) + struct.pack(e + "hi", 0, len(journal)) + journal
    return bytes(out)


def v4():
    e, enc, rev = ">", "utf-8", 84
    g = bytearray(1000)
    put(g, 0, e + "h", 0)
    put(g, 2, e + "i", rev)
    put(g, 6, e + "i", len(g))
    put(g, 10, e + "h", len(CHANS))
    put(g, 16, e + "d", BASE_MS)
    put(g, 972, e + "i", 1)  # bCompressed
    out = bytearray(g)
    for name, units, div, n, kind, scale, offset, order in CHANS:
        h = bytearray(154)
        put(h, 0, e + "i", len(h))
        text(h, 6, 40, name, enc)
        text(h, 68, 20, units, enc)
        put(h, 88, e + "i", n)
        put(h, 92, e + "d", scale)
        put(h, 100, e + "d", offset)
        put(h, 108, e + "h", order)
        put(h, 152, e + "h", div)
        out += h
    out += struct.pack(e + "i", 8) + b"\0" * 4  # foreign data header
    for c in CHANS:
        out += struct.pack(e + "hh", 8, 0) if c[4] == "d" else struct.pack(e + "hh", 2, 2)
    # no interleaved data in a compressed file; markers follow directly
    items = bytearray()
    for sample, ch, label in MARKERS:
        t = label.encode(enc) + b"\0"
        items += struct.pack(e + "IihI", sample, 0, ch, 0)[:10]
        items += b"flag" + struct.pack(e + "h", len(t)) + t
    hdr = bytearray(25)
    put(hdr, 0, e + "i", len(hdr) + len(items))
    put(hdr, 4, e + "i", len(MARKERS) + 1)
    out += hdr + items
    journal = b"synthetic file\0"
    out += struct.pack(e + "i", 4 + len(journal)) + journal
    ch = bytearray(52)
    out += ch  # main compression header, no strings
    for ci, c in enumerate(CHANS):
        data = b"".join(struct.pack("<" + c[4], raw(ci, k)) for k in range(c[3]))
        z = zlib.compress(data)
        label, units = c[0].encode(enc), c[1].encode(enc)
        h = bytearray(60)
        put(h, 44, e + "i", len(label))
        put(h, 48, e + "i", len(units))
        put(h, 52, e + "i", len(data))
        put(h, 56, e + "i", len(z))
        out += h + label + units + z
    return bytes(out)


if __name__ == "__main__":
    d = sys.argv[1] if len(sys.argv) > 1 else "."
    for name, data in (("synthetic-v3.acq", v3()), ("synthetic-v4.acq", v4())):
        # bioread reads its largest graph header struct before it knows the
        # revision, so it needs files of at least 13104 bytes; pad the tail.
        data += bytes(max(0, 13312 - len(data)))
        with open(os.path.join(d, name), "wb") as f:
            f.write(data)
        print(name, len(data), "bytes")
