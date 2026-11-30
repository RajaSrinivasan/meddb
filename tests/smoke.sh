#!/usr/bin/env bash
# Build-independent smoke checks. Expects ./bin tools and, when present, data/.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

"$ROOT/bin/test_common"

run_wfdb() {
  local out
  out="$("$ROOT/bin/meddb-wfdb" "$1" --duration 1)"
  grep -q "fs=$2" <<<"$out"
  grep -q "channels: $3" <<<"$out"
  printf '%s\n' "$out"
}

if [[ -f data/wfdb/mitdb/100.hea ]]; then
  echo "$ROOT/bin/meddb-wfdb data/wfdb/mitdb/100"
  summary="$(run_wfdb data/wfdb/mitdb/100 360 2)"
  ann="$(awk '/^annotations:/{print $2}' <<<"$summary")"
  test "$ann" -gt 0
  grep -q "label=MLII" <<<"$summary"
fi

if [[ -f data/wfdb/ptbxl/00001_hr.hea ]]; then
  run_wfdb data/wfdb/ptbxl/00001_hr 500 12 >/dev/null
fi

if [[ -f data/edf/sleep-edfx/SC4001E0-PSG.edf ]]; then
  out="$("$ROOT/bin/meddb-edf" data/edf/sleep-edfx/SC4001E0-PSG.edf \
    --hypnogram data/edf/sleep-edfx/SC4001EC-Hypnogram.edf --duration 1)"
  grep -q "label=EEG Fpz-Cz" <<<"$out"
fi

if [[ -f data/edf/chbmit/chb01_01.edf ]]; then
  out="$("$ROOT/bin/meddb-edf" data/edf/chbmit/chb01_01.edf --duration 0.05)"
  grep -q "duration_s: 3600" <<<"$out"
fi

if [[ -f data/edf/biosemi/0dfc2c2cf4_eyesclosed.bdf ]]; then
  out="$("$ROOT/bin/meddb-edf" data/edf/biosemi/0dfc2c2cf4_eyesclosed.bdf --duration 0.02)"
  grep -q "format: bdf" <<<"$out"
fi

# Committed synthetic BDF fixture (tests/fixtures/make_bdf.py): always present.
out="$("$ROOT/bin/meddb-edf" tests/fixtures/synthetic.bdf)"
grep -q "format: bdf" <<<"$out"
grep -q "channels: 3" <<<"$out"
grep -q "label=Fp1 units=uV fs=256 n=1024" <<<"$out"
grep -q "label=Resp units=mV fs=32 n=128" <<<"$out"

if [[ -f data/mat/cpsc/A0001.mat ]]; then
  out="$("$ROOT/bin/meddb-mat" data/mat/cpsc/A0001.mat --duration 0.1)"
  grep -q "fs=500" <<<"$out"
fi

if [[ -f data/mat/ptbxl/HR00001.mat ]]; then
  out="$("$ROOT/bin/meddb-mat" data/mat/ptbxl/HR00001.mat --duration 0.1)"
  grep -q "channels: 12" <<<"$out"
fi

if [[ -f data/hdf5/heartcycle/CH07_59146237_s0000029.h5 ]]; then
  out="$("$ROOT/bin/meddb-hdf5" data/hdf5/heartcycle/CH07_59146237_s0000029.h5 --duration 0.2)"
  grep -q "layout: HeartCycle" <<<"$out"
fi

if [[ -f data/hdf5/but-cgm/124001_2124-04-05_ECG.h5 ]]; then
  out="$("$ROOT/bin/meddb-hdf5" data/hdf5/but-cgm/124001_2124-04-05_ECG.h5 --duration 0.02)"
  grep -q "fs=1000" <<<"$out"
fi

if [[ -f data/scp/hannover/PFE105.scp ]]; then
  out="$("$ROOT/bin/meddb-scp" data/scp/hannover/PFE105.scp --duration 0.1)"
  grep -q "format: scp-ecg" <<<"$out"
  grep -q "channels: 8" <<<"$out"
  grep -q "fs=500" <<<"$out"
  grep -q "Sinus-Rhythmus" <<<"$out"
fi

if [[ -f data/scp/test.scp ]]; then
  out="$("$ROOT/bin/meddb-scp" data/scp/test.scp --duration 0.1)"
  grep -q "channels: 8" <<<"$out"
  grep -q "fs=500" <<<"$out"
  grep -q "Ectopic atrial rhythm" <<<"$out"
fi

if [[ -f data/aecg/Example-aECG.xml ]]; then
  out="$("$ROOT/bin/meddb-aecg" data/aecg/Example-aECG.xml --duration 0.2)"
  grep -q "format: hl7-aecg" <<<"$out"
  grep -q "channels: 12" <<<"$out"
  grep -q "fs=500" <<<"$out"
  grep -q "Sinus Rhythm" <<<"$out"
  grep -q "26 Nov 2026" <<<"$out"
  # Samples must match the rhythm <digits> x 2.5 uV, channel by channel
  # (regression check for the libbiosig row/column data-block layout).
  grep -q "^sample: I=-5 II=-17.500000 V1=107.500000 V2=137.500000 " <<<"$out"
  grep -q "^sample: I=-5 II=-17.500000 V1=107.500000 V2=132.500000 " <<<"$out"
  grep -q "representative_beat: leads=12 fs=500 n=599 marks=3" <<<"$out"
  tmp="$(mktemp -d)"
  "$ROOT/bin/meddb-aecg" data/aecg/Example-aECG.xml --duration 0.2 --export "$tmp/aecg" >/dev/null
  grep -q '"representative_beat": {' "$tmp/aecg.json"
  grep -q '"samples": \[10,10,5,7.500000,' "$tmp/aecg.json"
  rm -rf "$tmp"
fi

echo "smoke checks passed"
