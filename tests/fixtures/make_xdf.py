#!/usr/bin/env python3
"""Write tests/fixtures/synthetic.xdf: a small synthetic XDF file (MIT, no
subject data) that exercises the parts of the format the public example
files do not:

  stream 1 "Synth" EEG     2 x int32  at 50 Hz, 100 samples, only the first
                           sample of each chunk carries a time stamp; device
                           clock is 0.5 s behind (three ClockOffset chunks)
  stream 2 "Slow"  Resp    1 x double64 at 10 Hz, 20 samples, every sample
                           stamped, no clock offsets
  stream 3 "Events" Markers 2 x string, irregular, two events
  stream 4 "Counter" misc  1 x int8, irregular, two samples
  stream 5 "Idle"  EEG     1 x int16 at 100 Hz, header and footer only

Chunk lengths use 1-, 4- and 8-byte length fields, and there is a Boundary
chunk. After clock correction every stream starts at LSL time 1000.5, so
meddb-xdf should report exact values on its shared grid:
Synth/ch1 = k, Synth/ch2 = -1000 k (k = 0..99), Slow/flow = 0.25 k.

Usage: python3 tests/fixtures/make_xdf.py tests/fixtures/synthetic.xdf
"""
import struct
import sys


def varlen(n):
    if n < 256:
        return bytes([1, n])
    if n < 2**32:
        return bytes([4]) + struct.pack("<I", n)
    return bytes([8]) + struct.pack("<Q", n)


def chunk(tag, content, width=None):
    body = struct.pack("<H", tag) + content
    n = len(body)
    if width is None:
        width = 1 if n < 256 else 4
    fmt = {1: "<B", 4: "<I", 8: "<Q"}[width]
    return bytes([width]) + struct.pack(fmt, n) + body


def header(sid, name, kind, count, srate, fmt, labels=(), units=()):
    chans = "".join(
        f"<channel><label>{l}</label><unit>{u}</unit></channel>"
        for l, u in zip(labels, units)
    )
    desc = f"<desc><channels>{chans}</channels></desc>" if chans else "<desc/>"
    xml = (
        '<?xml version="1.0"?>\n<info><name>' + name + "</name><type>" + kind +
        "</type><channel_count>" + str(count) + "</channel_count><nominal_srate>" +
        repr(float(srate)) + "</nominal_srate><channel_format>" + fmt +
        "</channel_format><!-- synthetic --><source_id>meddb &amp; tests</source_id>" +
        desc + "</info>"
    )
    return chunk(2, struct.pack("<I", sid) + xml.encode())


def footer(sid, n):
    xml = f'<?xml version="1.0"?><info><sample_count>{n}</sample_count></info>'
    return chunk(6, struct.pack("<I", sid) + xml.encode())


def samples(sid, rows):
    """rows: list of (stamp or None, payload bytes)."""
    body = struct.pack("<I", sid) + varlen(len(rows))
    for stamp, payload in rows:
        if stamp is None:
            body += b"\x00"
        else:
            body += b"\x08" + struct.pack("<d", stamp)
        body += payload
    return chunk(3, body)


def string_value(s):
    raw = s.encode()
    return varlen(len(raw)) + raw


def main(path):
    out = bytearray(b"XDF:")
    out += chunk(1, b'<?xml version="1.0"?><info><version>1.0</version>'
                    b"<datetime>2026-11-30T09:00:00+0000</datetime></info>")
    out += header(1, "Synth", "EEG", 2, 50, "int32", ("ch1", "ch2"), ("microvolts", "microvolts"))
    out += header(2, "Slow", "Resp", 1, 10, "double64", ("flow",), ("L/s",))
    out += header(3, "Events", "Markers", 2, 0, "string")
    out += header(4, "Counter", "misc", 1, 0, "int8")
    out += header(5, "Idle", "EEG", 1, 100, "int16")
    # Synth: device clock = LSL clock - 0.5 s; chunks of 25 samples.
    for c in range(4):
        rows = []
        for k in range(c * 25, c * 25 + 25):
            stamp = 1000.0 + k / 50 if k == c * 25 else None
            rows.append((stamp, struct.pack("<ii", k, -1000 * k)))
        out += samples(1, rows)
        out += chunk(4, struct.pack("<Idd", 1, 1000.0 + c * 0.6, 0.5))
    out += samples(2, [(1000.5 + k / 10, struct.pack("<d", 0.25 * k)) for k in range(20)])
    out += chunk(5, bytes(range(16)))  # Boundary
    out += samples(3, [(1000.7, string_value("start") + string_value("A")),
                       (1001.9, string_value("stop & go") + string_value("B"))])
    out += samples(4, [(1001.0, struct.pack("<b", -5)), (1002.0, struct.pack("<b", 7))])
    # One chunk with an 8-byte length field.
    out += chunk(6, struct.pack("<I", 2) + b"<info><sample_count>20</sample_count></info>", width=8)
    out += footer(1, 100) + footer(3, 2) + footer(4, 2) + footer(5, 0)
    with open(path, "wb") as f:
        f.write(out)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "synthetic.xdf")
