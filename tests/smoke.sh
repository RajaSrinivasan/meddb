#!/usr/bin/env bash
# Build-independent smoke checks. Expects ./bin tools and, when present, data/.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

"$ROOT/bin/test_common"
"$ROOT/bin/test_csv"
"$ROOT/bin/test_xdf"
"$ROOT/bin/test_acq"
"$ROOT/bin/test_fif"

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

# medalg pin: the skeleton has no detector bodies, so meddb-markers must
# read the export and refuse to invent a marker file.
echo "meddb-markers stub (pinned medalg has no detectors yet)"
ver="$("$ROOT/bin/meddb-markers" --version)"
grep -q "0.1.0-dev" <<<"$ver"
tmp="$(mktemp -d)"
"$ROOT/bin/meddb-edf" tests/fixtures/synthetic.bdf --duration 1 --export "$tmp/bdf" >/dev/null
out="$("$ROOT/bin/meddb-markers" "$tmp/bdf" --channel Fp1 --detector r_peaks --output "$tmp/markers.json")"
grep -q "TODO(medalg Phase A)" <<<"$out"
grep -q "TODO(medalg Phase B)" <<<"$out"
grep -q "markers: not-written" <<<"$out"
grep -q "channel: Fp1" <<<"$out"
test ! -e "$tmp/markers.json"
if "$ROOT/bin/meddb-markers" "$tmp/bdf" --channel missing --detector r_peaks >/dev/null 2>&1; then
  echo "meddb-markers accepted an unknown channel" >&2
  exit 1
fi
if "$ROOT/bin/meddb-markers" "$tmp/bdf" --channel Fp1 --detector notch >/dev/null 2>&1; then
  echo "meddb-markers accepted an unknown detector" >&2
  exit 1
fi
rm -rf "$tmp"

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

# CSV / TSV / OpenSignals (#16).
if [[ -f data/csv/neurokit/ecg_1000hz.csv ]]; then
  out="$("$ROOT/bin/meddb-csv" data/csv/neurokit/ecg_1000hz.csv --rate 1000 --duration 1)"
  grep -q "format: csv" <<<"$out"
  grep -q "channels: 1" <<<"$out"
  grep -q "label=ECG units= fs=1000 n=50000" <<<"$out"
  out="$("$ROOT/bin/meddb-csv" data/csv/neurokit/bio_eventrelated_100hz.csv --rate 100 --duration 1)"
  grep -q "channels: 4" <<<"$out"
  grep -q "label=EDA units= fs=100 n=15000" <<<"$out"
  if "$ROOT/bin/meddb-csv" data/csv/neurokit/eog_100hz.csv >/dev/null 2>&1; then
    echo "meddb-csv accepted a bare table without --rate" >&2
    exit 1
  fi
fi

if [[ -f data/csv/opensignals/SampleECG.txt ]]; then
  out="$("$ROOT/bin/meddb-csv" data/csv/opensignals/SampleECG.txt --duration 1)"
  grep -q "format: opensignals" <<<"$out"
  grep -q "label=A2 units=ADC 10-bit fs=1000 n=22350" <<<"$out"
fi

# meddb export -> meddb-csv round trip: same metadata, same sample rows.
if [[ -f data/wfdb/mitdb/100.hea ]]; then
  tmp="$(mktemp -d)"
  a="$("$ROOT/bin/meddb-wfdb" data/wfdb/mitdb/100 --duration 2 --export "$tmp/rt")"
  b="$("$ROOT/bin/meddb-csv" "$tmp/rt.csv" --duration 2)"
  diff <(grep '^sample:' <<<"$a") <(grep '^sample:' <<<"$b")
  grep -q "label=MLII units=mV fs=360" <<<"$b"
  test "$(awk '/^annotations:/{print $2}' <<<"$b")" -gt 0
  rm -rf "$tmp"
fi

# EEGLAB (#15): committed fixtures (tests/fixtures/make_eeglab.c).
out="$("$ROOT/bin/meddb-eeglab" tests/fixtures/eeglab/tiny_inline.set --full)"
grep -q "format: eeglab" <<<"$out"
grep -q "label=Oz units=uV fs=32 n=128" <<<"$out"
grep -q "label=square" <<<"$out"
grep -q "onset_s=2.500000 duration_s=0.125000 label=7 " <<<"$out"
grep -q "label=epoch 2" <<<"$out"
grep -q "^sample: Cz=100 Pz=200 Oz=300" <<<"$out"
out="$("$ROOT/bin/meddb-eeglab" tests/fixtures/eeglab/tiny_fdt.set --full)"
grep -q "label=C4 units=uV fs=20 n=40" <<<"$out"
grep -q "^sample: C3=101.250000 C4=201.250000" <<<"$out"
grep -q "onset_s=1 duration_s=0 label=rt" <<<"$out"

if [[ -f data/eeglab/eeglab_data.set ]]; then
  out="$("$ROOT/bin/meddb-eeglab" data/eeglab/eeglab_data.set --duration 1)"
  grep -q "channels: 32" <<<"$out"
  grep -q "fs=128 n=30504" <<<"$out"
  grep -q "duration_s: 238.312500" <<<"$out"
  grep -q "3904512 bytes = 32 ch x 30504 points x 4" <<<"$out"
  test "$(awk '/^annotations:/{print $2}' <<<"$out")" -gt 0
  grep -q "^sample: FPz=-35.797485 EOG1=2.307844 F3=-26.776726 " <<<"$out"
fi

# XDF (#13): committed synthetic fixture (tests/fixtures/make_xdf.py).
out="$("$ROOT/bin/meddb-xdf" tests/fixtures/synthetic.xdf --full)"
grep -q "format: xdf" <<<"$out"
grep -q "label=Synth/ch2 units=uV fs=50 n=100" <<<"$out"
grep -q "^sample: Synth/ch1=1 Synth/ch2=-1000 Slow/flow=0.250000" <<<"$out"
grep -q "label=stop & go | B" <<<"$out"

if [[ -f data/xdf/minimal.xdf ]]; then
  out="$("$ROOT/bin/meddb-xdf" data/xdf/minimal.xdf)"
  grep -q "name=SendDataC type=EEG channels=3 format=int16 nominal_srate=10 samples=9 " <<<"$out"
  grep -q "name=SendDataString type=StringMarker channels=1 format=string nominal_srate=10 samples=9 " <<<"$out"
  test "$(awk '/^annotations:/{print $2}' <<<"$out")" -eq 9
  grep -q "^sample: SendDataC/ch1=12 SendDataC/ch2=22 SendDataC/ch3=32" <<<"$out"
  out="$("$ROOT/bin/meddb-xdf" data/xdf/clock_resets.xdf --duration 1)"
  grep -q "name=MyMarkerStream type=Markers channels=1 format=string nominal_srate=0 samples=175 " <<<"$out"
  grep -q "name=BioSemi type=EEG channels=8 format=float32 nominal_srate=100 samples=27815 .*clock_segments=2" <<<"$out"
  test "$(awk '/^annotations:/{print $2}' <<<"$out")" -eq 175
  out="$("$ROOT/bin/meddb-xdf" data/xdf/empty_streams.xdf --duration 1)"
  grep -q "note=empty stream" <<<"$out"
fi

if [[ -f data/xdf/labstreaminglayer.xdf ]]; then
  out="$("$ROOT/bin/meddb-xdf" data/xdf/labstreaminglayer.xdf --duration 1)"
  grep -q "channels: 19" <<<"$out"
  grep -q "name=Muse type=EEG channels=5 format=float32 nominal_srate=256 samples=72456 " <<<"$out"
  grep -q "name=OpenSignals type=98:D3:71:FD:72:BF channels=5 format=float32 nominal_srate=1000 samples=283040 " <<<"$out"
  grep -q "label=Muse EEG/TP9 units=uV fs=256" <<<"$out"
fi

# AcqKnowledge (#12): committed synthetic fixtures (tests/fixtures/make_acq.py).
for f in tests/fixtures/synthetic-v3.acq tests/fixtures/synthetic-v4.acq; do
  out="$("$ROOT/bin/meddb-acq" "$f" --full)"
  grep -q "format: acqknowledge" <<<"$out"
  grep -q "label=Flow units=L/s fs=250 n=250" <<<"$out"
  grep -q "^sample: Pressure=-51 Flow=0 Count=0" <<<"$out"
  grep -q "label=Mid" <<<"$out"
done

# Acceptance for #12: channel count, names, rates, sample counts, markers.
for f in physio-3.8.1.acq physio-4.4.0-c.acq physio-5.0.1.acq physio-3.8.1-c.acq; do
  if [[ -f "data/acq/$f" ]]; then
    out="$("$ROOT/bin/meddb-acq" "data/acq/$f")"
    grep -q "channels: 4" <<<"$out"
    grep -q "label=EKG - ERS100C units=mV fs=1000 n=61893 .*loaded=30000" <<<"$out"
    grep -q "label=RESP - RSP100C units=Volts fs=3.906250 n=241" <<<"$out"
    test "$(awk '/^annotations:/{print $2}' <<<"$out")" -eq 10
    grep -q "label=Breathe In" <<<"$out"
    grep -q "^sample: EDA filtered, differentiated=-100.896437 EKG - ERS100C=0.349365 RESP - RSP100C=0.082397 EDA - GSR100C=3.395081" <<<"$out"
  fi
done
if [[ -f data/acq/acqnowledge.acq ]]; then
  out="$("$ROOT/bin/meddb-acq" data/acq/acqnowledge.acq --duration 1)"
  grep -q "channels: 6" <<<"$out"
  grep -q "label=ECG A, X, ECG2-R units=mV fs=4000 n=5864890 .*loaded=4000" <<<"$out"
  grep -q "label=Segment 1" <<<"$out"
fi

# FIF (#14): committed synthetic fixtures (tests/fixtures/make_fif.py): four
# buffer types and a skip, gzip, and a split pair.
for f in synthetic_raw.fif synthetic_raw.fif.gz synthetic_split_raw.fif; do
  out="$("$ROOT/bin/meddb-fif" "tests/fixtures/fif/$f" --full)"
  grep -q "format: fif" <<<"$out"
  grep -q "label=EEG Fp1-REF-long units=uV fs=100 n=100 .*type=eeg" <<<"$out"
  grep -q "label=MEG 0111 units=fT fs=100 .*type=mag hidden" <<<"$out"
  grep -q "label=STI 014 units= fs=100 .*type=stim hidden" <<<"$out"
  grep -q "^sample: EEG 001=-6.000000 EEG Fp1-REF-long=0 MEG 0111=100.000000" <<<"$out"
  grep -q "onset_s=0.700000 duration_s=0 label=3 " <<<"$out"
done
grep -q "split recording read from 2 files" <<<"$out"

# Acceptance for #14: channel count, rate and duration; the .fif.gz gives the
# same header and window; MEG and stim start hidden next to EEG.
if [[ -f data/fif/test_raw.fif ]]; then
  out="$("$ROOT/bin/meddb-fif" data/fif/test_raw.fif --duration 1)"
  grep -q "channels: 376" <<<"$out"
  grep -q "duration_s: 23.975426" <<<"$out"
  grep -q "label=EEG 001 units=uV fs=600.614990 n=14400 .*type=eeg loaded=601" <<<"$out"
  grep -q "label=MEG 0113 units=fT/cm fs=600.614990 .*type=grad hidden" <<<"$out"
  grep -q "^sample: MEG 0113=96.435548 MEG 0112=-48.217774" <<<"$out"
  grep -q "EEG 001=11.398926" <<<"$out"
  test "$(awk '/^annotations:/{print $2}' <<<"$out")" -eq 31
  if [[ -f data/fif/test_raw.fif.gz ]]; then
    gz="$("$ROOT/bin/meddb-fif" data/fif/test_raw.fif.gz --duration 1)"
    diff <(grep -v '^source:\|^record:' <<<"$out") <(grep -v '^source:\|^record:' <<<"$gz")
  fi
fi
if [[ -f data/fif/eeg_resting_8min_300hz.fif ]]; then
  out="$("$ROOT/bin/meddb-fif" data/fif/eeg_resting_8min_300hz.fif --duration 1)"
  grep -q "channels: 127" <<<"$out"
  grep -q "duration_s: 480" <<<"$out"
  grep -q "label=FP1 units=uV fs=300 n=144000 .*type=eeg loaded=300" <<<"$out"
  grep -q "onset_s=0.000667 duration_s=0 label=Sync(1)" <<<"$out"
fi

echo "smoke checks passed"
