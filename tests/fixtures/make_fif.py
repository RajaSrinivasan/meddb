#!/usr/bin/env python3
"""Write small synthetic FIF (Neuromag / MNE) raw files (MIT, no subject data):

  fif/synthetic_raw.fif         7 channels at 100 Hz, first_samp 50, 100 samples
                                in five 20-sample buffers stored as short, int,
                                (one FIFF_DATA_SKIP buffer), float and double;
                                MNE annotations, a bad channel, a long channel
                                name (FIFFB_CH_INFO / FIFF_CH_DACQ_NAME), and a
                                nested HPI block whose NCHAN / SFREQ must be
                                ignored
  fif/synthetic_raw.fif.gz      the same file gzipped (MNE also marks the skipped
                                buffer with a BAD_ACQ_SKIP annotation)
  fif/synthetic_split_raw.fif   the same recording without the skip, all short,
  fif/synthetic_split_raw-1.fif split into two files linked by FIFFB_REF blocks

Channels (value = raw * cal * range, in SI units):

  EEG 001           EEG  V    cal 0.5e-6           raw = k mod 25 - 12
  EEG Fp1-REF-long  EEG  V    cal 1e-6, range 2    raw = k
  MEG 0111          MEG  T    cal 1e-15 (mag)      raw = 100 - k
  MEG 0112          MEG  T/m  cal 1e-13 (grad)     raw = 3 k
  EOG 061           EOG  V    cal 1e-6             raw = 7 k mod 50
  STI 014           STIM      cal 1                0 with steps to 2, 4, 6, 3, 1
  STI 001           STIM      cal 1                1 for k = 30..34

(k = 0..99 counts samples from the first sample). In synthetic_raw.fif samples
40..59 are a skipped buffer: MNE reads them as zeros; meddb-fif reports NaN.

Tag layout follows the FIFF specification as implemented by MNE-Python
(mne/_fiff, BSD-3-Clause); mne.io.read_raw_fif reads every file here.

Usage: python3 tests/fixtures/make_fif.py tests/fixtures/fif
"""
import gzip
import os
import struct
import sys

FIFF_FILE_ID, FIFF_DIR_POINTER, FIFF_BLOCK_START, FIFF_BLOCK_END = 100, 101, 104, 105
FIFF_NCHAN, FIFF_SFREQ, FIFF_CH_INFO, FIFF_MEAS_DATE = 200, 201, 203, 204
FIFF_COMMENT, FIFF_FIRST_SAMPLE, FIFF_LOWPASS, FIFF_HIGHPASS = 206, 208, 219, 223
FIFF_DATA_BUFFER, FIFF_DATA_SKIP = 300, 301
FIFF_CH_DACQ_NAME = 258
FIFF_REF_ROLE, FIFF_REF_FILE_NUM, FIFF_REF_FILE_NAME = 115, 117, 118
FIFF_MNE_CH_NAME_LIST, FIFF_MNE_BASELINE_MIN, FIFF_MNE_BASELINE_MAX = 3507, 3568, 3569
B_MEAS, B_MEAS_INFO, B_RAW, B_HPI_MEAS, B_CH_INFO, B_REF = 100, 101, 102, 108, 113, 118
B_BADS, B_ANNOT = 359, 3810
T_INT, T_FLOAT, T_DOUBLE, T_SHORT, T_STRING, T_CH_INFO, T_ID = 3, 4, 5, 2, 10, 30, 31

SFREQ, FIRST, N = 100.0, 50, 100
MEAS_DATE = (1038942070, 720100)  # 2002-12-03 19:01:10.7201 UTC
CHANNELS = [
    # name, kind, unit, coil, cal, range
    ("EEG 001", 2, 107, 1, 0.5e-6, 1.0),
    ("EEG Fp1-REF-long", 2, 107, 1, 1e-6, 2.0),
    ("MEG 0111", 1, 112, 3024, 1e-15, 1.0),
    ("MEG 0112", 1, 201, 3012, 1e-13, 1.0),
    ("EOG 061", 202, 107, 0, 1e-6, 1.0),
    ("STI 014", 3, -1, 0, 1.0, 1.0),
    ("STI 001", 3, -1, 0, 1.0, 1.0),
]


def stim014(k):
    for lo, hi, v in ((10, 15, 2), (24, 27, 4), (27, 30, 6), (70, 75, 3), (85, 100, 1)):
        if lo <= k < hi:
            return v
    return 0


def raw(c, k):
    return [k % 25 - 12, k, 100 - k, 3 * k, 7 * k % 50, stim014(k), 1 if 30 <= k < 35 else 0][c]


def tag(kind, typ, data, nxt=0):
    return struct.pack(">iiii", kind, typ, len(data), nxt) + data


def ints(*v):
    return struct.pack(">%di" % len(v), *v)


def block(kind, body):
    return tag(FIFF_BLOCK_START, T_INT, ints(kind)) + body + tag(FIFF_BLOCK_END, T_INT, ints(kind))


def string(kind, s):
    return tag(kind, T_STRING, s.encode("latin-1"))


def ch_info(i, name, kind, unit, coil, cal, rng):
    loc = struct.pack(">12f", *([0.0] * 12))
    short = name.encode("latin-1")[:15].ljust(16, b"\0")
    return tag(FIFF_CH_INFO, T_CH_INFO,
               struct.pack(">iiiffi", i + 1, i + 1, kind, rng, cal, coil) + loc +
               struct.pack(">ii", unit, 0) + short)


def header():
    file_id = struct.pack(">iiiii", 0x00010003, 0x12345678, 0x1ABCDEF0, MEAS_DATE[0], 0)
    return tag(FIFF_FILE_ID, T_ID, file_id) + tag(FIFF_DIR_POINTER, T_INT, ints(-1))


def meas_info():
    body = tag(FIFF_NCHAN, T_INT, ints(len(CHANNELS)))
    body += tag(FIFF_SFREQ, T_FLOAT, struct.pack(">f", SFREQ))
    body += tag(FIFF_LOWPASS, T_FLOAT, struct.pack(">f", 40.0))
    body += tag(FIFF_HIGHPASS, T_FLOAT, struct.pack(">f", 0.1))
    body += tag(FIFF_MEAS_DATE, T_INT, ints(*MEAS_DATE))
    body += string(FIFF_COMMENT, "meddb synthetic FIF")
    # nested block: its NCHAN / SFREQ belong to the HPI subsystem, not the data
    body += block(B_HPI_MEAS, tag(FIFF_NCHAN, T_INT, ints(3)) +
                  tag(FIFF_SFREQ, T_FLOAT, struct.pack(">f", 999.0)))
    for i, c in enumerate(CHANNELS):
        body += ch_info(i, *c)
    for c in CHANNELS:  # extended channel info: full names
        body += block(B_CH_INFO, string(FIFF_CH_DACQ_NAME, c[0]))
    body += block(B_BADS, string(FIFF_MNE_CH_NAME_LIST, "EOG 061"))
    return block(B_MEAS_INFO, body)


def annotations_no_orig():
    # no orig_time tag: onsets are seconds from the first sample (MNE convention)
    body = tag(FIFF_MNE_BASELINE_MIN, T_FLOAT, struct.pack(">2f", 0.25, 0.9))
    body += tag(FIFF_MNE_BASELINE_MAX, T_FLOAT, struct.pack(">2f", 0.35, 0.9))
    body += string(FIFF_COMMENT, "BAD_blink:Stim{COLON} on")
    return block(B_ANNOT, body)


def annotations():
    t0 = FIRST / SFREQ  # onsets are seconds from the measurement date
    onset = [t0 + 0.25, t0 + 0.9]
    end = [onset[0] + 0.1, onset[1]]
    body = tag(FIFF_MNE_BASELINE_MIN, T_FLOAT, struct.pack(">2f", *onset))
    body += tag(FIFF_MNE_BASELINE_MAX, T_FLOAT, struct.pack(">2f", *end))
    body += string(FIFF_COMMENT, "BAD_blink:Stim{COLON} on")
    body += tag(FIFF_MEAS_DATE, T_DOUBLE, struct.pack(">2d", float(MEAS_DATE[0]), float(MEAS_DATE[1])))
    return block(B_ANNOT, body)


def buffer(k0, n, typ):
    fmt = {T_SHORT: "h", T_INT: "i", T_FLOAT: "f", T_DOUBLE: "d"}[typ]
    vals = [raw(c, k) for k in range(k0, k0 + n) for c in range(len(CHANNELS))]
    return tag(FIFF_DATA_BUFFER, typ, struct.pack(">%d%s" % (len(vals), fmt), *vals))


def raw_block(first, chunks):
    body = tag(FIFF_FIRST_SAMPLE, T_INT, ints(first))
    for kind, k0, n, typ in chunks:
        body += buffer(k0, n, typ) if kind == "buf" else tag(FIFF_DATA_SKIP, T_INT, ints(n))
    return block(B_RAW, body)


def ref_block(role, num, name):
    body = tag(FIFF_REF_ROLE, T_INT, ints(role)) + tag(FIFF_REF_FILE_NUM, T_INT, ints(num))
    if name:
        body += string(FIFF_REF_FILE_NAME, name)
    return block(B_REF, body)


def finish(data):
    # mark the final BLOCK_END as the last tag (next = -1)
    last = data.rfind(struct.pack(">iii", FIFF_BLOCK_END, T_INT, 4))
    return data[: last + 12] + struct.pack(">i", -1) + data[last + 16:]


def main(d):
    os.makedirs(d, exist_ok=True)
    chunks = [("buf", 0, 20, T_SHORT), ("buf", 20, 20, T_INT), ("skip", 0, 1, None),
              ("buf", 60, 20, T_FLOAT), ("buf", 80, 20, T_DOUBLE)]
    main_file = header() + block(B_MEAS, meas_info() + annotations() + raw_block(FIRST, chunks))
    out = {"synthetic_raw.fif": finish(main_file)}
    part0 = header() + block(B_MEAS, meas_info() + raw_block(FIRST, [
        ("buf", 0, 20, T_SHORT), ("buf", 20, 20, T_INT)])) + \
        ref_block(2, 1, "synthetic_split_raw-1.fif")
    part1 = header() + block(B_MEAS, meas_info() + raw_block(FIRST + 40, [
        ("buf", 40, 20, T_SHORT), ("buf", 60, 20, T_SHORT), ("buf", 80, 20, T_SHORT)])) + \
        ref_block(1, 0, "synthetic_split_raw.fif")
    out["synthetic_noorig_raw.fif"] = finish(header() + block(B_MEAS, meas_info() + annotations_no_orig() + raw_block(FIRST, [
        ("buf", 0, 50, T_SHORT), ("buf", 50, 50, T_SHORT)])))
    out["synthetic_split_raw.fif"] = finish(part0)
    out["synthetic_split_raw-1.fif"] = finish(part1)
    for name, data in out.items():
        with open(os.path.join(d, name), "wb") as f:
            f.write(data)
        print(name, len(data), "bytes")
    with open(os.path.join(d, "synthetic_raw.fif.gz"), "wb") as f:
        f.write(gzip.compress(out["synthetic_raw.fif"], mtime=0))
    print("synthetic_raw.fif.gz")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else ".")
