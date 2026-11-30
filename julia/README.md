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
```

Each format script calls the matching Ada CLI, then `MeddbPlots.plot_recording`. Pass `--start` and `--duration` to choose the exported window. `plot_edf.jl` attaches a sibling `*Hypnogram.edf` when it finds one, and shortens the default window for `.bdf` files. `plot_scp.jl` and `plot_aecg.jl` default to a 10 s window, which covers the Hannover SCP-ECG records and the HL7 aECG example. aECG annotation regions in that window are drawn as overlays.

`load_export(prefix)` and `plot_recording(rec; outfile)` are the stable API. A format-specific script should export normalized CSV/JSON and call those two functions rather than parsing the native file in Julia.

## Planned algorithm overlays

`plot_recording` will gain an optional `overlays` argument so detections
from [medalg](https://github.com/RajaSrinivasan/medalg) (R-peaks, ABP
onset, systolic and diastolic marks, an optional dicrotic notch, HRV
beats, quality notes) can be drawn on the same format HTML plots. Format
scripts will accept `--markers FILE`. See [`overlays/README.md`](overlays/README.md).
Markers that medalg's sampling-rate gate returned as "not available" are
omitted and can be mentioned in the status line. This hook is not
implemented yet.
