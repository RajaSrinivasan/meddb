#!/usr/bin/env bash
# Download FIF (Neuromag / MNE) raw samples into data/fif/. URLs are pinned to
# commits (checked 30 Nov 2026). MNE-Python test data (mne/io/tests/data):
# BSD-3-Clause. NeuroKit2 data: MIT. The MNE "sample" dataset (1.5 GB, via
# mne.datasets / OSF) is not used; Python is only needed to cross-check.
# --quick skips the 70 MB NeuroKit2 recording.
set -euo pipefail
source "$(dirname "$0")/download_common.sh"

quick=0
for arg in "$@"; do
  case "$arg" in
    --quick) quick=1 ;;
    -h|--help)
      echo "usage: $0 [--quick]"
      exit 0
      ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

MNE="https://raw.githubusercontent.com/mne-tools/mne-python/f4f56b4d92e4e53c8d39e495e9e9707b087764fa/mne/io/tests/data"
NK="https://raw.githubusercontent.com/neuropsychology/NeuroKit/011fb060c1e3b386c3f15800392a7522f5210d4b/data"

# Neuromag VectorView raw (306 MEG + 60 EEG + EOG + 9 stim, 600.615 Hz, 24 s,
# 3 SSP projectors) and the same file gzip-compressed.
for f in test_raw.fif test_raw.fif.gz; do
  fetch "$MNE/$f" "$ROOT/data/fif/$f"
done

if [[ "$quick" -eq 0 ]]; then
  # 126-channel resting-state EEG plus EOG, 300 Hz, 8 min, written by MNE.
  fetch "$NK/eeg_resting_8min_300hz.fif" "$ROOT/data/fif/eeg_resting_8min_300hz.fif"
  verify_sums "$ROOT/data/fif"
else
  (cd "$ROOT/data/fif" && sha256sum -c <(grep -v eeg_resting_8min_300hz.fif SHA256SUMS))
fi
echo "fif samples ok"
