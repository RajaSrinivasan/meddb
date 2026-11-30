# Algorithm marker overlays for MeddbPlots

meddb format plots stay in this repository. Algorithm detections come from
the sibling library [medalg](https://github.com/RajaSrinivasan/medalg)
(`RajaSrinivasan/medalg`). medalg owns the schema; this document is the
meddb-side hook so `plot_recording` can draw those markers on existing
format plots.

Do not parse native files in Julia. The Ada CLI `--export` still produces
CSV + JSON; a separate marker file is merged afterwards.

## Planned API

Extend `MeddbPlots.plot_recording` with an `overlays` keyword (default
empty). Format scripts gain an optional `--markers FILE`.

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

First-wave kinds: `r_peak`, `onset`, `systolic`, `diastolic`. Later:
`dicrotic` (only when medalg actually returned a notch), `qrs`, `t_end`,
`j_point`. Markers omitted by medalg's sampling-rate or jSQI gate stay out
of `markers` and can be listed in `notes` or the plot status line.

This hook is not implemented yet. See `docs/PLAN.md`.
