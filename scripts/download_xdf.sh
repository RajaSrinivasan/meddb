#!/usr/bin/env bash
# Download XDF (Lab Streaming Layer) examples into data/xdf/. URLs are pinned
# to commits (checked 30 Nov 2026).
# xdf-modules/example-files: MIT. NeuroKit2 data: MIT.
set -euo pipefail
source "$(dirname "$0")/download_common.sh"

EX="https://raw.githubusercontent.com/xdf-modules/example-files/354bfe26c92cfac8d1f0454dbe046721df043153"
NK="https://raw.githubusercontent.com/neuropsychology/NeuroKit/011fb060c1e3b386c3f15800392a7522f5210d4b/data"

fetch "$EX/minimal.xdf" "$ROOT/data/xdf/minimal.xdf"
fetch "$EX/clock_resets.xdf" "$ROOT/data/xdf/clock_resets.xdf"
fetch "$EX/empty_streams.xdf" "$ROOT/data/xdf/empty_streams.xdf"
fetch "$NK/labstreaminglayer.xdf" "$ROOT/data/xdf/labstreaminglayer.xdf"
verify_sums "$ROOT/data/xdf"
echo "xdf samples ok"
