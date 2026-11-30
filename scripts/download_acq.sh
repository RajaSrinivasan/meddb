#!/usr/bin/env bash
# Download AcqKnowledge (.acq) samples into data/acq/. URLs are pinned to
# commits (checked 30 Nov 2026). bioread test data: MIT. NeuroKit2 data: MIT.
# BIOPAC's own sample files ship with the paid software and are not used.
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

BR="https://raw.githubusercontent.com/uwmadison-chm/bioread/ab5c16b443d65a8eb464a2a683bd80d926c3d195/test/data/physio"
NK="https://raw.githubusercontent.com/neuropsychology/NeuroKit/011fb060c1e3b386c3f15800392a7522f5210d4b/data"

# The three files named in #12, plus two compressed variants that exercise
# the pre-4 compressed layout and a big-endian 5.x file.
for f in physio-3.8.1.acq physio-4.4.0-c.acq physio-5.0.1.acq physio-3.8.1-c.acq physio-5.0.1-c.acq; do
  fetch "$BR/$f" "$ROOT/data/acq/$f"
done

if [[ "$quick" -eq 0 ]]; then
  fetch "$NK/acqnowledge.acq" "$ROOT/data/acq/acqnowledge.acq"
  verify_sums "$ROOT/data/acq"
else
  (cd "$ROOT/data/acq" && sha256sum -c <(grep -v acqnowledge.acq SHA256SUMS))
fi
echo "acq samples ok"
