#!/usr/bin/env bash
# Download NeuroKit2 example tables and the BITalino OpenSignals ECG sample
# into data/csv/. URLs are pinned to commits (checked 29 Nov 2026).
# NeuroKit2 data: MIT (https://github.com/neuropsychology/NeuroKit).
# BITalino revolution-sample-data: published by PLUX for BITalino users; the
# repository has no licence file, so the file is downloaded, never committed.
set -euo pipefail
source "$(dirname "$0")/download_common.sh"

NK="https://raw.githubusercontent.com/neuropsychology/NeuroKit/011fb060c1e3b386c3f15800392a7522f5210d4b/data"
BIT="https://raw.githubusercontent.com/BITalinoWorld/revolution-sample-data/72af512fa7892a44126b2bb05a3cc8e2265ee493"

fetch "$NK/ecg_1000hz.csv" "$ROOT/data/csv/neurokit/ecg_1000hz.csv"
fetch "$NK/bio_eventrelated_100hz.csv" "$ROOT/data/csv/neurokit/bio_eventrelated_100hz.csv"
fetch "$NK/eog_100hz.csv" "$ROOT/data/csv/neurokit/eog_100hz.csv"
fetch "$BIT/ECG/SampleECG.txt" "$ROOT/data/csv/opensignals/SampleECG.txt"
verify_sums "$ROOT/data/csv"
echo "csv samples ok"
