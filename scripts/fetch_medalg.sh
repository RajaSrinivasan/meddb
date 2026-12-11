#!/usr/bin/env bash
# Check out the pinned medalg commit into deps/medalg (not vendored).
# The crate is not on the Alire index yet; alire.toml path-pins this checkout.
# Commit 5746ecb6 is medalg main as of 8 Dec 2026: empty Medalg.* specs and
# Medalg.Tree_Version only. Phase A (fs gate and signal helpers) and Phase B
# (R-peak and ABP detectors) are not in this pin. See tools/meddb-markers.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PIN="5746ecb6ad7a749fe425b9d8acfa033f868cf491"
URL="https://github.com/RajaSrinivasan/medalg.git"
DEST="$ROOT/deps/medalg"

if [[ -d "$DEST/.git" ]]; then
  current="$(git -C "$DEST" rev-parse HEAD)"
  if [[ "$current" == "$PIN" ]]; then
    echo "medalg pin $PIN already at $DEST"
    exit 0
  fi
  echo "medalg checkout is $current; resetting to $PIN"
fi

rm -rf "$DEST"
mkdir -p "$(dirname "$DEST")"
git init -q "$DEST"
git -C "$DEST" remote add origin "$URL"
git -C "$DEST" fetch --depth 1 origin "$PIN"
git -C "$DEST" checkout --detach FETCH_HEAD
echo "medalg pin $PIN checked out at $DEST"
