# MeddbPlots

Julia helpers that turn a meddb CSV + JSON export into a self-contained HTML plot.

The page uses Plotly.js (the same library PlotlyJS.jl drives) inlined into the file, so it opens in any browser without a running Julia session. PlotlyJS.jl's precompilation pulls in a display stack that is unnecessary for a static file, so `MeddbPlots` writes the HTML directly and still exercises every interactive behavior the plot needs:

- pan and wheel zoom
- channel checkboxes
- an overview strip plus 5 s / 10 s / 30 s / all window buttons
- annotation diamonds and duration bands
- min/max decimation, with the visible window redrawn from the embedded samples (full resolution once the window is short enough)

## Commands

From the repository root, after `alr build` or `gprbuild -P meddb.gpr`:

```bash
julia --project=julia -e 'using Pkg; Pkg.instantiate()'
julia --project=julia julia/scripts/plot_synthetic.jl out/synthetic.html
julia --project=julia julia/scripts/plot_wfdb.jl data/wfdb/mitdb/100 out/mitdb100.html
julia --project=julia julia/scripts/plot_edf.jl data/edf/sleep-edfx/SC4001E0-PSG.edf out/psg.html
julia --project=julia julia/scripts/plot_mat.jl data/mat/cpsc/A0001.mat out/A0001.html
julia --project=julia julia/scripts/plot_hdf5.jl data/hdf5/but-cgm/124001_2124-04-05_ECG.h5 out/but.html
julia --project=julia julia/scripts/plot_scp.jl data/scp/hannover/PFE105.scp out/pfe105.html
julia --project=julia julia/scripts/plot_aecg.jl data/aecg/Example-aECG.xml out/aecg.html
julia --project=julia julia/scripts/plot_csv.jl data/csv/opensignals/SampleECG.txt out/opensignals.html
julia --project=julia julia/scripts/plot_csv.jl data/csv/neurokit/ecg_1000hz.csv out/ecg_csv.html --rate 1000
julia --project=julia julia/scripts/plot_eeglab.jl data/eeglab/eeglab_data.set out/eeglab.html
julia --project=julia julia/scripts/plot_xdf.jl data/xdf/labstreaminglayer.xdf out/lsl.html
julia --project=julia julia/scripts/plot_acq.jl data/acq/physio-4.4.0-c.acq out/acq.html
julia --project=julia julia/scripts/plot_fif.jl data/fif/test_raw.fif out/fif.html
```

Each format script calls the matching Ada CLI, then `MeddbPlots.plot_recording`. Pass `--start` and `--duration` to choose the exported window. `plot_edf.jl` attaches a sibling `*Hypnogram.edf` when it finds one, and shortens the default window for `.bdf` files. `plot_scp.jl` and `plot_aecg.jl` default to a 10 s window, which covers the Hannover SCP-ECG records and the HL7 aECG example. aECG annotation regions in that window are drawn as overlays. `plot_csv.jl` passes `--rate HZ` through to `meddb-csv` for bare tables. `plot_eeglab.jl` defaults to a 10 s window of the stacked EEG with the dataset's events as markers. `plot_xdf.jl` shows every numeric XDF stream on one time axis. Channels are named `<stream>/<channel>`, and there is one toolbar button per stream that hides or shows all of its channels. Marker streams are drawn as events. `plot_acq.jl` shows AcqKnowledge channels with the names and units from the file header, each at its own rate, with event markers overlaid; pass `--duration` to load channels above 2000 Hz, such as the 4000 Hz NeuroKit2 example. `plot_fif.jl` defaults to a 5 s window of a FIF raw file: the EEG (and EOG/ECG) channels are shown, and MEG and stim channels start switched off when the file has EEG. Stim events and MNE annotations are drawn as markers.

### Views

- **Stacked** (all formats): one trace per channel, each scaled to its own min–max band so a large-range channel (impedance, pressure) does not flatten the rest. Hover shows the real value and units.
- **12-lead ECG paper** (`--layout ecg12`, or automatic with `--layout auto`, the default, whenever leads I, II and V1–V6 are present at one sampling rate): 25 mm/s, 10 mm/mV, 1 mm / 5 mm grid, the standard 3×4 lead layout plus a lead II rhythm strip and 1 mV calibration pulses. III, aVR, aVL and aVF are computed from I and II when the file stores only the 8 independent leads (SCP-ECG) and are labelled "derived". Wave annotations (P / QRS / T) are drawn as coloured bands under the rhythm strip; rhythm statements go in the title. A toolbar button switches between paper and stacked. `--layout stacked` forces the stacked view.
- **Mixed sampling rates**: every channel is drawn on its own native timebase (the export's CSV hold is undone in `load_export`), and the header lists channels the CLI did not load, such as HeartCycle's 44.1 kHz PCG outside `--duration`.
- **Channel types**: when the export gives every channel a `type` (FIF), the toolbar has one button per type (eeg, grad, mag, stim, ...) that shows or hides all of its channels, and channels marked `"hidden": true` start switched off. Shown channels are stacked without gaps, so turning channels on or off restacks the view. The channel list scrolls when there are many channels.
- **Representative beat** (HL7 aECG `derivedSeries`): a 3×4 panel of the median-beat waveforms on ECG paper with the derived P / QRS / T marks overlaid. The marks are on the beat's own timebase, so they are not drawn on the rhythm strip.

### Tests

`julia --project=julia julia/test/runtests.jl` checks `load_export` (per-channel timebase, not-loaded list, representative beat, channel type and hidden flag), the HTML payload and `--layout` parsing without needing the Ada build. CI also plots the committed `tests/fixtures/synthetic.bdf` (24-bit Biosemi BDF, mixed 256 / 32 Hz).

`load_export(prefix)` and `plot_recording(rec; outfile)` are the stable API. A format-specific script should export normalized CSV/JSON and call those two functions rather than parsing the native file in Julia.

## Algorithm overlays

`plot_recording(rec; overlays=load_overlays(path))` draws a medalg marker
file on the same format HTML plots. Every format script accepts
`--markers FILE`. See [`overlays/README.md`](overlays/README.md).

```bash
julia --project=julia julia/scripts/plot_wfdb.jl data/wfdb/mitdb/100 out/mitdb100.html \
  --markers tests/fixtures/overlays/markers.json
```

Marks are drawn on the channel they name (stacked view and 12-lead paper).
A dicrotic notch that is not in `markers` is not drawn. `quality` and
`notes` show in the header and the status line. `meddb-markers` will run a
medalg detector and write this file once Phase A and Phase B exist in the
pinned crate; until then it reads the export and writes nothing.

