# Algorithm marker overlays for MeddbPlots

meddb format plots stay in this repository. Algorithm detections come from
the sibling library [medalg](https://github.com/RajaSrinivasan/medalg)
(`RajaSrinivasan/medalg`). medalg owns the schema (`plots/README.md` there);
this document is the meddb-side hook so `plot_recording` can draw those
markers on existing format plots.

Do not parse native files in Julia. The Ada CLI `--export` still produces
CSV + JSON; a separate marker file is merged afterwards.

`scripts/fetch_medalg.sh` checks out the pinned medalg commit into
`deps/medalg`. That pin is still the skeleton (`Medalg.Tree_Version` only).
`meddb-markers` links it, reads one exported channel, and does **not** write
a marker file until Phase A (the fs gate) and Phase B (the detectors) exist.
See the TODOs in `tools/meddb-markers/src/meddb_markers.adb`.

## API

`MeddbPlots.load_overlays(path)` reads a marker file.
`MeddbPlots.plot_recording(rec; overlays=...)` draws it (default: no
overlays). Every format script accepts optional `--markers FILE`, which is
not forwarded to the Ada CLI:

```bash
julia --project=julia julia/scripts/plot_wfdb.jl data/wfdb/mitdb/100 out/mitdb100.html \
  --markers tests/fixtures/overlays/markers.json
```

The same flag is on `plot_edf.jl` (EDF and BDF), `plot_mat.jl`,
`plot_hdf5.jl`, `plot_scp.jl`, `plot_aecg.jl`, `plot_csv.jl`,
`plot_eeglab.jl`, `plot_xdf.jl`, `plot_acq.jl`, `plot_fif.jl`, and
`plot_synthetic.jl`.

### Marker file (JSON)

```json
{
  "source": "Medalg.Hemodynamics.ABP",
  "sampling_rate_hz": 125,
  "quality": "degraded",
  "notes": ["dicrotic notch not available: fs=125 Hz, low confidence"],
  "markers": [
    {"t_s": 1.20, "kind": "r_peak", "channel": "ECG"},
    {"t_s": 1.23, "kind": "onset", "channel": "ABP", "y": 72.0},
    {"t_s": 1.31, "kind": "systolic", "channel": "ABP", "y": 128.0},
    {"t_s": 1.55, "kind": "diastolic", "channel": "ABP", "y": 70.0}
  ],
  "series": [
    {"name": "HR", "units": "bpm", "t_s": [1.23], "y": [72.0]}
  ],
  "bands": [
    {"start_s": 10.0, "end_s": 25.0, "kind": "af", "label": "AF"}
  ]
}
```

`source`, `sampling_rate_hz`, `quality`, `notes`, `series`, and `bands` may
be omitted. A marker needs `t_s`. `kind` and `channel` default to empty.
`y` is optional: when it is present the mark is drawn at that physical
value on the matched channel; when it is absent the plot samples the
channel at `t_s`.

First-wave kinds: `r_peak`, `onset`, `systolic`, `diastolic`. Later:
`dicrotic` (only when medalg actually returned a notch), `qrs`, `t_end`,
`j_point`. Markers omitted by medalg's sampling-rate or jSQI gate stay out
of `markers`. The plot does not invent them. `notes` and `quality` are
shown in the page header and in the status line, including a note that a
dicrotic notch was not returned.

### Which channel a marker lands on

`match_channels` picks the recording channels for a marker `channel` string:

1. exact label
2. case-insensitive label
3. the part of an XDF name after the last `/` (`TP9` matches `Muse EEG/TP9`)
4. the label before `@` when the export renamed a duplicate (`ECG` matches
   `ECG@500Hz` and `ECG@200Hz`)
5. the same ECG lead key (`I`, `II`, `III`, `aVR`, `aVL`, `aVF`, `V1`–`V6`),
   so `MDC_ECG_LEAD_V1` matches `V1`

A marker whose channel is not in this recording is left undrawn (it is
listed in an `overlay-unmatched` comment). It is not placed on a different
channel. An empty `channel` on a **band** shades the full plot height; a
band with a channel shades only that channel. Series (`HR`, and so on) are
dashed traces above the stack, on their own scale.

Stacked view and the 12-lead paper view both draw the marks that matched a
visible channel or lead. Hidden channels (FIF MEG and stim, until toggled
on) do not show their marks.

`tests/fixtures/overlays/markers.json` is the CI fixture. It is not a
medalg detector run. It carries the schema example (including the 125 Hz
"notch not available" note and no `dicrotic` marker) plus one mark on a
channel name from each format's CI recording.
