#!/usr/bin/env bash
# Download the official EEGLAB tutorial dataset (32 channels, 128 Hz,
# continuous, square / rt events) into data/eeglab/. Pinned to an sccn/eeglab
# commit (checked 29 Nov 2026). EEGLAB is BSD-licensed; the sample ships with it.
set -euo pipefail
source "$(dirname "$0")/download_common.sh"

EEG="https://raw.githubusercontent.com/sccn/eeglab/5e0be87059098662dc9b50fb378f9002b0ef173a/sample_data"
fetch "$EEG/eeglab_data.set" "$ROOT/data/eeglab/eeglab_data.set"
fetch "$EEG/eeglab_data.fdt" "$ROOT/data/eeglab/eeglab_data.fdt"
verify_sums "$ROOT/data/eeglab"
echo "eeglab samples ok"
