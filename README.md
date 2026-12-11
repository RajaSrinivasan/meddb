# meddb

Ada toolkit for reading clinical waveform files, plus a shared Julia plotter that writes self-contained HTML.

Phase 0–2 covers the shared model and the formats that have open PhysioNet samples: WFDB, EDF/EDF+/BDF, MATLAB `.mat`, and HDF5. Phase 3 adds SCP-ECG and HL7 aECG through libbiosig.

DICOM Waveform (issue #6) was descoped and is not implemented. There is no `meddb_dicom` crate.

Algorithms live in the sibling library [medalg](https://github.com/RajaSrinivasan/medalg), not in this repository. `scripts/fetch_medalg.sh` checks out the pinned commit into `deps/medalg`. Format plots take `--markers FILE` and draw that file on the matching channels; see [`julia/overlays/README.md`](julia/overlays/README.md). `meddb-markers` is the Ada hook that will run a detector once medalg Phase A and Phase B exist. Remaining work is listed in [`docs/PLAN.md`](docs/PLAN.md).

## Layout

| Path | Role |
| --- | --- |
| `crates/meddb_common` | Recording metadata, channels, samples, annotations, CSV + JSON export |
| `crates/meddb_wfdb` | Binding to `libwfdb` |
| `crates/meddb_edf` | Binding to EDFlib (EDF, EDF+, BDF, BDF+) |
| `crates/meddb_mat` | Binding to `libmatio`, plus a WFDB `.hea` reader for companion headers |
| `crates/meddb_hdf5` | Binding to `libhdf5`, with HeartCycle and BUT CGM loaders |
| `crates/meddb_biosig` | Shared binding to `libbiosig` |
| `crates/meddb_scp` | SCP-ECG reader (OpenECG Hannover and the WFDB `test.scp` fixture) |
| `crates/meddb_aecg` | HL7 aECG reader. Waveforms come from libbiosig; annotation regions are read from the XML with libxml2 |
| `crates/meddb_csv` | CSV / TSV / text tables: meddb export round trip, NeuroKit-style tables, OpenSignals (BITalino) text. Pure Ada |
| `crates/meddb_eeglab` | EEGLAB `.set` (struct read with `libmatio`) and `.fdt` (float32, read in Ada) |
| `crates/meddb_xdf` | XDF (Lab Streaming Layer) reader: chunk layout, stream-header XML, clock-offset correction and de-jittering. Pure Ada |
| `crates/meddb_acq` | BIOPAC AcqKnowledge `.acq` reader (revisions 2.x to 5.x, both byte orders, compressed or not), after bioread's format notes. Pure Ada plus `meddb_zlib` |
| `crates/meddb_fif` | FIF (Neuromag / MNE) continuous raw reader, `.fif` and `.fif.gz`, split files. Pure Ada plus `meddb_zlib` |
| `crates/meddb_zlib` | Thin binding to the system zlib (`uncompress`, gzip file reads) |
| `tools/meddb-*` | CLIs: `meddb-wfdb`, `meddb-edf`, `meddb-mat`, `meddb-hdf5`, `meddb-scp`, `meddb-aecg`, `meddb-csv`, `meddb-eeglab`, `meddb-xdf`, `meddb-acq`, `meddb-fif` |
| `julia/` | `MeddbPlots` HTML plotter. Algorithm overlays: `julia/overlays/` (`--markers FILE`) |
| `tools/meddb-markers` | Reads an export channel and will run a medalg detector. The pinned skeleton has no detectors yet, so it writes no marker file |
| `deps/medalg` | Path pin of [medalg](https://github.com/RajaSrinivasan/medalg), created by `scripts/fetch_medalg.sh` (not vendored) |
| `docs/PLAN.md` | Remaining meddb work: Phase 4, plot gaps, medalg integration, CI |
| `scripts/download_*.sh` | Pinned sample downloads and SHA-256 checks |
| `data/` | Gitignored recordings. Checksums and this README's sibling `data/README.md` are tracked |

Each CLI prints header metadata, channel labels, sampling rates, a short sample window, and annotations. `--export PREFIX` writes `PREFIX.csv` and `PREFIX.json` for the plotter. Without `--duration` or `--full`, the tools load a 30 second window. Channels faster than 2000 Hz are listed but not loaded unless you pass `--duration` or `--full`, so a HeartCycle file that mixes 200 Hz ECG with 44.1 kHz PCG stays interactive by default.

## Build

Ubuntu packages: `gnat`, `gprbuild`, `libhdf5-dev`, `libmatio-dev`, `libbiosig-dev`, `libxml2-dev`, `pkg-config`, `curl`, `make`, `unzip`. Julia 1.10+ is used for plots. `bootstrap_deps.sh` installs `libbiosig-dev` and `libxml2-dev` with `sudo` when they are missing and the current user is not root.

```bash
./scripts/bootstrap_deps.sh    # libwfdb 10.7.0, EDFlib, and libbiosig
./scripts/fetch_medalg.sh      # pinned medalg checkout in deps/medalg
alr toolchain --select gnat_external
alr toolchain --select gprbuild=18.0
alr build                      # or: gprbuild -p -P meddb.gpr
```

Binaries land in `bin/`.

## Samples and plots

```bash
./scripts/download_wfdb.sh
./scripts/download_edf.sh
./scripts/download_mat.sh
./scripts/download_hdf5.sh
./scripts/download_scp.sh
./scripts/download_aecg.sh
./scripts/download_csv.sh
./scripts/download_eeglab.sh
./scripts/download_xdf.sh
./scripts/download_acq.sh
./scripts/download_fif.sh

bin/meddb-wfdb data/wfdb/mitdb/100 --duration 30 --export /tmp/mitdb100
julia --project=julia -e 'using Pkg; Pkg.instantiate()'
julia --project=julia julia/scripts/plot_wfdb.jl data/wfdb/mitdb/100 out/mitdb100.html
julia --project=julia julia/scripts/plot_edf.jl data/edf/sleep-edfx/SC4001E0-PSG.edf out/psg.html
julia --project=julia julia/scripts/plot_mat.jl data/mat/cpsc/A0001.mat out/A0001.html
julia --project=julia julia/scripts/plot_hdf5.jl data/hdf5/but-cgm/124001_2124-04-05_ECG.h5 out/but.html
julia --project=julia julia/scripts/plot_scp.jl data/scp/hannover/PFE105.scp out/pfe105.html
julia --project=julia julia/scripts/plot_aecg.jl data/aecg/Example-aECG.xml out/aecg.html
julia --project=julia julia/scripts/plot_csv.jl data/csv/neurokit/ecg_1000hz.csv out/ecg_csv.html --rate 1000
julia --project=julia julia/scripts/plot_csv.jl data/csv/opensignals/SampleECG.txt out/opensignals.html
julia --project=julia julia/scripts/plot_eeglab.jl data/eeglab/eeglab_data.set out/eeglab.html
julia --project=julia julia/scripts/plot_xdf.jl data/xdf/labstreaminglayer.xdf out/lsl.html
julia --project=julia julia/scripts/plot_acq.jl data/acq/physio-4.4.0-c.acq out/acq.html
julia --project=julia julia/scripts/plot_fif.jl data/fif/test_raw.fif out/fif.html
julia --project=julia julia/scripts/plot_synthetic.jl out/synthetic.html
```

`meddb-scp` reads SCP-ECG. The OpenECG archive contains 12 Hannover clinical records in two encodings. `data/scp/hannover/` is the redundancy-reduced set. libbiosig 3.0.2 (Ubuntu 24.04 `libbiosig-dev`) decodes those waveforms and the section 8 diagnostic text. `data/scp/hannover-high/` keeps the high-compression copies: the header and diagnostic text open, but the rhythm samples from that encoding are not usable. `data/scp/test.scp` is the WFDB 10.7.0 fixture. PTB-XL is not an SCP-ECG waveform corpus: its SCP codes live in CSV metadata.

`meddb-aecg` reads HL7 aECG XML. No public real clinical aECG corpus was available as of 26 Nov 2026. `data/aecg/Example-aECG.xml` is the official HL7 2003-12 schema fixture, used to test the parser. The CLI prints that limitation. Waveform samples come from libbiosig. Annotation regions (rhythm, P/QRS/T intervals, and lead-specific regions) are read from the XML so the plot can draw them. The representative beat (derived series) is exported as `representative_beat` and drawn by the plot as a 3×4 panel with its P / QRS / T marks.

`meddb-csv` reads three kinds of text table. A meddb export (`PREFIX.csv` with its `PREFIX.json` sidecar) is reloaded with its labels, units, native per-channel rates and annotations, so any format can be exported and read back. An OpenSignals text file (BITalino / PLUX) is read from its JSON header: channel labels, resolution, and, for BITalino ECG/EMG/EEG/EOG/EDA sensors, the documented transfer function to physical units; other sensors stay in ADC units. Any other CSV/TSV/semicolon table is read column by column with labels from the header row and units from `name (unit)` or `name [unit]`; the sampling rate comes from a leading time column or `--rate HZ`, and the tool refuses to guess otherwise.

`meddb-eeglab` reads EEGLAB datasets saved as MATLAB v5/v7 files, in either the `EEG` struct layout or the flat layout of newer EEGLAB. Samples come from the inline `data` array or from the `.fdt` beside the `.set` (little-endian float32, channels × points); the `.fdt` size is checked against `nbchan × pnts × trials × 4`. Events become annotations (onset `(latency − 1) / srate`, label = event type). Epoched datasets are read with their trials concatenated in time and an `epoch N` annotation at each boundary. MATLAB v7.3 (HDF5) `.set` files are rejected with a message.

`meddb-xdf` reads XDF files from Lab Streaming Layer. Time stamps are handled the same way as pyxdf's defaults. Missing stamps are deduced from the nominal rate. ClockOffset chunks are fitted per clock segment, with clock resets detected and a robust fit, and the fit is applied. Regular streams are then de-jittered. Every regularly sampled numeric stream becomes channels named `<stream>/<channel>` at its nominal rate. All of them share one time axis that starts at the earliest stamp in the file; each stream is resampled onto it by linear interpolation, and points outside the stream or inside a gap are NaN. The stream's own sample count, effective rate and time range are printed as `stream:` comments. String streams and irregular numeric streams become annotations. `--list-only` prints the stream table.

`meddb-acq` reads BIOPAC AcqKnowledge files. There is no public specification; the reader follows the header tables of [bioread](https://github.com/uwmadison-chm/bioread) (MIT) and gives the same values as bioread on its whole physio test set (AcqKnowledge 3.8.1 to 5.0.1, plain and compressed) and on the NeuroKit2 example. It handles little- and big-endian (old Mac) files, interleaved uncompressed data and zlib-compressed per-channel data. Each channel keeps its own rate (base rate / divider), so one file can mix 2000, 1000 and 3.9 Hz channels; a window starts on a sample that all loaded channels share, at or just before `--start`, and still reaches the requested end. int16 channels are scaled with the header's scale and offset; float channels are used as stored. Event markers become annotations (sample index / base rate), with the marker's channel and type code when the file has them. Markers whose index lies outside the recording are counted in a comment instead of drawn (the bioread `physio-5.0.1-c.acq` file stores its marker indices shifted by −34304 samples). libbiosig was tried first, as #12 asks: libbiosig 3.9.0 (Debian package) rejects every bioread test file ("invalid channel type" for 3.8.1, "format not supported" for 4.x and 5.x), so the reader does not use it.

`meddb-fif` reads FIF continuous raw files (Neuromag / Elekta / MEGIN acquisitions and files saved by MNE-Python), plain or gzip-compressed, without Python. It walks the FIFF tag chain and block structure as MNE-Python's `mne/_fiff` does. Data buffers may be stored as short, int, float, double or dau_pack16; each value is calibrated as raw × cal × range, as in MNE, and shown in display units: volts as µV, tesla as fT and T/m as fT/cm (stim channels as stored). A `FIFF_DATA_SKIP` before the first buffer moves the first sample; a later one leaves a gap that is NaN here (MNE fills it with zeros) and is marked with MNE's `BAD_ACQ_SKIP` annotation. Files that MNE split at 2 GB are followed through their `FIFFB_REF` next-file blocks (the next file name stored in the block, else MNE's `name-1.fif`, `name-2.fif` numbering); a missing part is reported and the parts present are read. Channel names come from the extended channel info when they are longer than 15 characters. Each channel carries its type (eeg, grad, mag, stim, eog, ecg, ...), bad channels are listed, MNE annotations are read, and events are found on the stim channel (`STI101`, else `STI 014`) with `mne.find_events` defaults and shown as annotations labelled with the trigger value. Times count from the first sample, and the start time is the measurement date plus `first_samp`. SSP projectors stored in the file are counted, not applied, as `mne.io.read_raw_fif` does by default. Evoked, epochs and other processed FIF files are rejected with a message. When a file has EEG channels, MEG and stim channels are exported with `"hidden": true`, so the plot starts with the EEG and they can be switched on.

`plot_edf.jl` pairs `SC4001E0-PSG.edf` with `SC4001EC-Hypnogram.edf` when that file sits beside it. Open the HTML file in a browser: drag to pan, scroll to zoom, use the channel checkboxes and the overview strip. Long series are min/max decimated until the visible window is short enough to draw every embedded sample.

Issue #2 also mentions one MIMIC-IV-ECG record. That dataset has no single pinned path in the issue, so the WFDB download script stays with MIT-BIH record 100 and PTB-XL `00001_hr`.

## Tests

```bash
./bin/test_common
./tests/smoke.sh
```

`test_common` checks CSV/JSON export, `.hea` parsing, and the default sample window. `test_csv` checks the JSON reader, number parsing and each `meddb-csv` mode, including a mixed-rate export round trip. `test_xdf` checks the XML reader and `meddb-xdf` on the synthetic XDF fixture: values, clock correction, windows, and truncated or damaged files. `test_acq` checks `meddb-acq` on two synthetic AcqKnowledge files (one little-endian uncompressed, one big-endian compressed; all values, rates, markers, windows, damaged copies) and, when downloaded, against bioread's values for five physio files. `test_fif` checks `meddb-fif` on synthetic FIF files (all four buffer types, a skip, annotations with and without `orig_time`, gzip, a split pair, a missing part, truncated and non-FIF files) and, when downloaded, against MNE-Python's values for `test_raw.fif`, `test_raw.fif.gz` and the NeuroKit2 resting EEG. `tests/smoke.sh` runs those checks, the committed BDF, EEGLAB and XDF fixtures, and, when the sample files are present, each CLI, including a Hannover SCP-ECG record, `test.scp`, the HL7 aECG example, the NeuroKit and OpenSignals tables, an MIT-BIH export round trip, the EEGLAB tutorial dataset, the XDF example files, the AcqKnowledge files named in #12, and the FIF files named in #14.
