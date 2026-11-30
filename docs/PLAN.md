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

## Julia plot gaps (existing formats)

These formats already have a working `plot_*.jl` → CLI `--export` →
`MeddbPlots.plot_recording` path, and CI plots WFDB, Sleep-EDF PSG, CPSC
MAT, HeartCycle HDF5, Hannover SCP, the HL7 aECG fixture, and synthetic
data. Remaining gaps:

| Gap | Why it matters | Suggested work |
| --- | --- | --- |
| 12-lead paper-style grid | SCP-ECG, HL7 aECG, and CPSC MAT are 12-lead ECG, but every format currently uses one stacked-trace layout | Optional layout in `MeddbPlots` for 12-lead records; keep the stacked view as the default for other formats |
| Mixed-rate timebase | Export uses one CSV time column; channels faster than 2000 Hz are skipped unless `--duration` / `--full` (HeartCycle 44.1 kHz PCG is omitted from the default plot) | Document the limit; consider a dual-rate or inset view, or a clearly labeled “not loaded” list in the plot header |
| BDF plot in CI | `plot_edf.jl` already shortens the default window for `.bdf`, and `tests/smoke.sh` can exercise the CLI when the Biosemi file is present, but `download_edf.sh --quick` skips BDF so CI never writes a BDF HTML plot | Add a CI (or `--quick` plus a tiny BDF fixture) plot of a BDF file |
| aECG representative-beat overlays | Rhythm-window annotation regions are already drawn; representative-beat annotations from the derived series are printed as comments only | Overlay those derived-beat marks when they fall in the plotted window, or keep the comment-only behavior and state it as accepted |

## medalg integration

1. Pin `medalg` from meddb (Alire path pin until the crate is on the
   index, then a version pin). Do not vendor a second copy under
   `crates/meddb_algorithms`.
2. Implement the marker hook in `MeddbPlots`: `plot_recording(..., overlays=)`
   and `--markers FILE` on the format scripts. The contract is in
   `julia/overlays/README.md` (schema owned by medalg `plots/README.md`).
3. A later CLI or small tool can run a medalg detector on an exported
   channel and write the marker file.
4. Respect medalg's sampling-rate gate: a dicrotic notch that was not
   returned (CHARIS 50 Hz, or a low-confidence 125 Hz beat) must not be
   drawn. Quality `notes` may appear in the plot status line.
5. Integration tests: export a short slpdb / Fantasia / PTT-PPG / CHARIS
   window from a meddb CLI, run the corresponding medalg first-wave
   detector when it exists, and open the HTML with overlays.

Details of algorithms, fs gates, and phases live in medalg's `PLAN.md`,
not here.

## CI items

- Keep the existing Ubuntu 24.04 job: bootstrap native libraries,
  `gprbuild -p -P meddb.gpr`, `./bin/test_common`, synthetic and format
  HTML plot checks, `tests/smoke.sh`.
- Add a BDF HTML plot once a fixture is in the `--quick` or CI path
  (see the gap table).
- When medalg is pinned, a job (or a step) should build the pin and, once
  detectors exist, smoke one overlay plot.
- Phase 4 crates join the aggregate `meddb.gpr` and the CLI smoke script
  the same way SCP and aECG did.

## Out of scope

- DICOM Waveform (issue #6), already descoped
- Myokit / cell models
- Implementing medalg algorithms inside this repository
