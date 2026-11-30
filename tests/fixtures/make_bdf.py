#!/usr/bin/env python3
"""Write tests/fixtures/synthetic.bdf: a tiny Biosemi 24-bit BDF for CI.

Synthetic data only (no subject), MIT like the rest of meddb. Four 1-second
records; Fp1/Fp2 at 256 Hz (10 Hz alpha + 1.2 Hz drift), Resp at 32 Hz
(0.25 Hz sine), so the file also exercises mixed sampling rates.
Run: python3 tests/fixtures/make_bdf.py [OUT]
"""
import math
import struct
import sys

RECORDS = 4
SIGNALS = [
    # label, units, rate, phys_min, phys_max, func(t) -> physical
    ("Fp1", "uV", 256, -262144.0, 262143.0,
     lambda t: 40.0 * math.sin(2 * math.pi * 10 * t) + 15.0 * math.sin(2 * math.pi * 1.2 * t)),
    ("Fp2", "uV", 256, -262144.0, 262143.0,
     lambda t: 35.0 * math.sin(2 * math.pi * 10 * t + 0.6) - 10.0 * math.sin(2 * math.pi * 1.2 * t)),
    ("Resp", "mV", 32, -262144.0, 262143.0,
     lambda t: 500.0 * math.sin(2 * math.pi * 0.25 * t)),
]
DMIN, DMAX = -8388608, 8388607


def field(text, width):
    data = text.encode("ascii")
    if len(data) > width:
        raise ValueError(f"{text!r} wider than {width}")
    return data.ljust(width, b" ")


def main(out):
    ns = len(SIGNALS)
    header = bytearray()
    header += b"\xffBIOSEMI"
    header += field("X X X synthetic", 80)
    header += field("Startdate 29-NOV-2026 X meddb synthetic BDF fixture", 80)
    header += field("29.11.26", 8) + field("12.00.00", 8)
    header += field(str(256 * (ns + 1)), 8)
    header += field("24BIT", 44)
    header += field(str(RECORDS), 8) + field("1", 8) + field(str(ns), 4)
    columns = [
        (16, lambda s: s[0]), (80, lambda s: "synthetic"), (8, lambda s: s[1]),
        (8, lambda s: f"{s[3]:g}"), (8, lambda s: f"{s[4]:g}"),
        (8, lambda s: str(DMIN)), (8, lambda s: str(DMAX)),
        (80, lambda s: "none"), (8, lambda s: str(s[2])), (32, lambda s: ""),
    ]
    for width, get in columns:
        for sig in SIGNALS:
            header += field(get(sig), width)
    assert len(header) == 256 * (ns + 1)
    body = bytearray()
    for rec in range(RECORDS):
        for label, units, rate, pmin, pmax, func in SIGNALS:
            gain = (pmax - pmin) / (DMAX - DMIN)
            for k in range(rate):
                t = rec + k / rate
                d = int(round((func(t) - pmin) / gain + DMIN))
                d = max(DMIN, min(DMAX, d))
                body += struct.pack("<i", d)[:3]
    with open(out, "wb") as fh:
        fh.write(header + body)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "tests/fixtures/synthetic.bdf")
