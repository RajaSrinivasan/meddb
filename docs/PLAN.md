# meddb plan (remaining work)

Phases 0–3 are on `main`: the shared recording model and readers for WFDB,
EDF/EDF+/BDF, MATLAB `.mat`, HDF5, SCP-ECG, and HL7 aECG, plus `MeddbPlots`.
DICOM Waveform (issue #6) stays descoped. Myokit is out of scope.

Algorithms do **not** live in this repository. They belong in the sibling
library [medalg](https://github.com/RajaSrinivasan/medalg)
(`RajaSrinivasan/medalg`): sample arrays plus a sampling rate, no
file-format dependencies. This plan covers remaining **meddb** work:
Phase 4 readers, Julia plot gaps, the medalg integration hook, and CI.

## Phase 4 formats (issues #12–#17)

Every new format follows the existing pattern: an Alire crate, a
`scripts/download_*.sh` with verified URLs and SHA-256 checksums, a
`meddb-*` CLI that can `--export` CSV + JSON, and a
`julia/scripts/plot_*.jl` wrapper around `MeddbPlots`. Do not parse the
native file in Julia.

Issues #12–#16 and tracker #17 already include a **format-appropriate
Julia plot** acceptance criterion (updated 29 Nov 2026, America/New_York).

| Issue | Format | Effort | Plot requirement |
| --- | --- | --- | --- |
| [#16](https://github.com/RajaSrinivasan/meddb/issues/16) | CSV / text (export round-trip, NeuroKit tables, OpenSignals) | small | Generic labeled column plot; units when a sidecar or OpenSignals header provides them (A2 on the BITalino example) |
| [#12](https://github.com/RajaSrinivasan/meddb/issues/12) | AcqKnowledge `.acq` | medium | Channel names and units from the ACQ header; event-marker overlays; mixed-rate metadata |
| [#13](https://github.com/RajaSrinivasan/meddb/issues/13) | XDF | medium | Multi-stream view that copes with differing sampling rates; marker overlays |
| [#15](https://github.com/RajaSrinivasan/meddb/issues/15) | EEGLAB `.set` / `.fdt` | medium | Multi-channel EEG stacked view with event overlays |
| [#14](https://github.com/RajaSrinivasan/meddb/issues/14) | FIF / MNE `.fif` / `.fif.gz` | large | Multi-channel EEG stacked view, EEG-first by default (MEG/stim togglable) |
| [#17](https://github.com/RajaSrinivasan/meddb/issues/17) | Phase 4 tracker | — | Close when #12–#16 have landed a working `plot_*.jl` |

Suggested order remains #16, then #12 and #13, then #15, then #14.

Status (29 Nov 2026, America/New_York): #16 CSV and #15 EEGLAB are done in
Phase 4 PR 2 (`meddb-csv`, `meddb-eeglab`, `plot_csv.jl`, `plot_eeglab.jl`).
#13 XDF is done in Phase 4 PR 3 (`meddb-xdf`, `plot_xdf.jl`). #12 AcqKnowledge
is done in Phase 4 PR 4 (`meddb-acq`, `plot_acq.jl`). #14 FIF is done in
Phase 4 PR 5 (`meddb-fif`, `plot_fif.jl`).

## Julia plot gaps (existing formats)

Closed by the "plot gaps" PR (Phase 4 PR 1):

| Gap | Resolution |
| --- | --- |
| 12-lead paper-style grid | `plot_recording(...; layout=:auto/:ecg12/:stacked)` and `--layout` on the format scripts. Auto picks the 25 mm/s, 10 mm/mV paper view when I, II and V1–V6 are present (SCP-ECG, HL7 aECG, CPSC MAT, PTB-XL WFDB). Limb leads are derived from I and II when missing. |
| Mixed-rate timebase | `load_export` gives slower channels their native time vector; the header lists channels the CLI did not load (HeartCycle 44.1 kHz). Stacked traces use a per-channel scale. |
| BDF plot in CI | Committed 7.5 KB synthetic Biosemi BDF (`tests/fixtures/`, generator included) is smoked and plotted in CI. |
| aECG representative-beat overlays | The aECG reader now loads the `REPRESENTATIVE_BEAT` derived series; the export carries it as `representative_beat`; the plot draws a 3×4 beat panel with the P / QRS / T marks. |

Found and fixed on the way: the libbiosig reader (SCP-ECG and aECG) indexed
the sample block as if it were row-major, so channels were interleaved. It
now reads the documented column-major layout; `tests/smoke.sh` checks the
aECG samples against the XML digits.

## medalg integration

1. Pin `medalg` from meddb (Alire path pin until the crate is on the
   index, then a version pin). Do not vendor a second copy under
   `crates/meddb_algorithms`.
   Status: `scripts/fetch_medalg.sh` checks out commit `5746ecb6` into
   `deps/medalg` (gitignored). The root manifest and `tools/meddb-markers`
   path-pin that checkout. The pin is the skeleton (`Medalg.Tree_Version`
   only). Move the pin when Phase A / Phase B land, then to a version pin
   once medalg is published.
2. Implement the marker hook in `MeddbPlots`: `plot_recording(..., overlays=)`
   and `--markers FILE` on the format scripts. The contract is in
   `julia/overlays/README.md` (schema owned by medalg `plots/README.md`).
   Status: done. CI plots one recording of every format with
   `tests/fixtures/overlays/markers.json`.
3. A later CLI or small tool can run a medalg detector on an exported
   channel and write the marker file.
   Status: `meddb-markers` loads an export channel and links the pin.
   It does not write a marker file. Phase A (`Medalg.Common` fs gate) and
   Phase B (`Medalg.ECG`, `Medalg.Hemodynamics.ABP`) are empty specs on
   this pin, so the tool prints `TODO(medalg Phase A)` / `TODO(medalg Phase B)`
   and `markers: not-written`.
4. Respect medalg's sampling-rate gate: a dicrotic notch that was not
   returned (CHARIS 50 Hz, or a low-confidence 125 Hz beat) must not be
   drawn. Quality `notes` may appear in the plot status line.
   Status: the plot draws only markers present in the file and shows
   `notes` in the header and the status line. It does not invent a notch.
5. Integration tests: export a short slpdb / Fantasia / PTT-PPG / CHARIS
   window from a meddb CLI, run the corresponding medalg first-wave
   detector when it exists, and open the HTML with overlays.
   Status: deferred until medalg Phase B detectors exist. The CI overlay
   smoke uses the fixture file, not a detector.

Details of algorithms, fs gates, and phases live in medalg's `PLAN.md`,
not here.

## CI items

- Keep the existing Ubuntu 24.04 job: bootstrap native libraries,
  `gprbuild -p -P meddb.gpr`, `./bin/test_common`, synthetic and format
  HTML plot checks, `tests/smoke.sh`.
- BDF HTML plot from the committed fixture (done).
- When medalg is pinned, a job (or a step) should build the pin and, once
  detectors exist, smoke one overlay plot.
  Status: CI fetches the pin, `gprbuild` builds it through `meddb-markers`,
  and every format plot is smoked with the marker fixture. A detector smoke
  waits on Phase B.
- Phase 4 crates join the aggregate `meddb.gpr` and the CLI smoke script
  the same way SCP and aECG did.

## Out of scope

- DICOM Waveform (issue #6), already descoped
- Myokit / cell models
- Implementing medalg algorithms inside this repository
