module MeddbPlots

using JSON

export load_export, plot_recording, synthetic_recording, cli_export, parse_plot_args

const ROOT = normpath(joinpath(@__DIR__, "..", ".."))
const PLOTLY_URL = "https://cdn.plot.ly/plotly-2.35.2.min.js"

struct Annotation
    onset::Float64
    duration::Float64
    label::String
    description::String
end

"""
    Channel(name, units, fs, y[, t[, kind, hidden]])

One plotted series. `t` holds the channel's own sample times; leave it empty
when the channel uses the recording-wide `time` vector (single-rate exports).
`kind` is the optional channel type from the export ("eeg", "mag", "stim", ...)
and `hidden` starts the channel switched off in the stacked view.
"""
struct Channel
    name::String
    units::String
    fs::Float64
    y::Vector{Float64}
    t::Vector{Float64}
    kind::String
    hidden::Bool
end

Channel(name, units, fs, y) = Channel(name, units, fs, y, Float64[], "", false)
Channel(name, units, fs, y, t) = Channel(name, units, fs, y, t, "", false)

struct Recording
    name::String
    format::String
    start_time::String
    duration_s::Float64
    window_start::Float64
    time::Vector{Float64}
    channels::Vector{Channel}
    annotations::Vector{Annotation}
    not_loaded::Vector{String}
    beat::Vector{Channel}
    beat_annotations::Vector{Annotation}
end

Recording(name, format, start_time, duration_s, window_start, time, channels, annotations) =
    Recording(name, format, start_time, duration_s, window_start, time, channels,
              annotations, String[], Channel[], Annotation[])

function _csv_rows(path::AbstractString)
    rows = Vector{Vector{String}}()
    for line in eachline(path)
        isempty(strip(line)) && continue
        push!(rows, _split_csv(line))
    end
    return rows
end

function _split_csv(line::AbstractString)
    fields = String[]
    buf = IOBuffer()
    quoted = false
    i = 1
    chars = collect(line)
    while i <= length(chars)
        c = chars[i]
        if quoted
            if c == '"'
                if i < length(chars) && chars[i + 1] == '"'
                    print(buf, '"')
                    i += 1
                else
                    quoted = false
                end
            else
                print(buf, c)
            end
        elseif c == '"'
            quoted = true
        elseif c == ','
            push!(fields, String(take!(buf)))
        else
            print(buf, c)
        end
        i += 1
    end
    push!(fields, String(take!(buf)))
    return fields
end

function _float_or_nan(text::AbstractString)
    t = strip(text)
    isempty(t) && return NaN
    return parse(Float64, t)
end

_num(x) = x === nothing ? NaN : Float64(x)

function _annotations(items)
    anns = Annotation[]
    items === nothing && return anns
    for ann in items
        push!(anns, Annotation(
            _num(ann["onset_s"]),
            _num(get(ann, "duration_s", 0.0)),
            string(get(ann, "label", "")),
            string(get(ann, "description", "")),
        ))
    end
    return anns
end

"""
    native_rows(nrows, fs, ref)

Row indices (1-based) of the first CSV row that carries each native sample of a
channel recorded at `fs` in an export whose CSV timebase is `ref`. The Ada
export fills row `i` (0-based) with sample `floor(i * fs / ref)`, so slower
channels repeat; this undoes that hold. Returns `(rows, sample_index)`.
"""
function native_rows(nrows::Integer, fs::Float64, ref::Float64)
    rows = Int[]
    idx = Int[]
    prev = -1
    for i in 0:(nrows - 1)
        j = floor(Int, i * fs / ref)
        if j != prev
            push!(rows, i + 1)
            push!(idx, j)
            prev = j
        end
    end
    return rows, idx
end

"""
    load_export(prefix)

Load `prefix.csv` and `prefix.json` written by a meddb CLI `--export`.

Channels slower than the CSV timebase (`csv_timebase_hz`) get their own native
time vector, so mixed-rate files plot each channel on its own timebase instead
of a sample-and-hold staircase. Channels the CLI listed but did not export
(for example a 44.1 kHz PCG outside `--duration`) are kept in `not_loaded` so
the plot header can name them. An optional `representative_beat` object
(HL7 aECG derived series) is loaded into `beat` / `beat_annotations`.
"""
function load_export(prefix::AbstractString)
    meta = JSON.parsefile(prefix * ".json")
    rows = _csv_rows(prefix * ".csv")
    isempty(rows) && error("empty export $prefix.csv")
    header = rows[1]
    header[1] == "time_s" || error("export CSV must start with time_s")
    names = header[2:end]
    time = Float64[]
    columns = [Float64[] for _ in names]
    for row in rows[2:end]
        push!(time, _float_or_nan(row[1]))
        for k in eachindex(names)
            value = k + 1 <= length(row) ? row[k + 1] : ""
            push!(columns[k], _float_or_nan(value))
        end
    end
    ref = _num(get(meta, "csv_timebase_hz", 0.0))
    window = meta["window"]
    w0 = _num(window["start_s"])
    channels = Channel[]
    for (k, name) in enumerate(names)
        units = ""
        fs = ref
        kind = ""
        hidden = false
        for ch in meta["channels"]
            if ch["column"] == name || ch["label"] == name
                units = string(get(ch, "units", ""))
                fs = _num(ch["sampling_rate_hz"])
                kind = string(get(ch, "type", ""))
                hidden = get(ch, "hidden", false) === true
                break
            end
        end
        if ref > 0 && fs > 0 && fs < ref * (1 - 1e-9)
            picks, idx = native_rows(length(time), fs, ref)
            t = [w0 + j / fs for j in idx]
            push!(channels, Channel(name, units, fs, columns[k][picks], t, kind, hidden))
        else
            push!(channels, Channel(name, units, fs, columns[k], Float64[], kind, hidden))
        end
    end
    not_loaded = String[]
    for ch in meta["channels"]
        get(ch, "exported", true) && continue
        text = string(ch["label"], " (", _num(ch["sampling_rate_hz"]), " Hz")
        note = string(get(ch, "note", ""))
        text *= isempty(note) ? ")" : "; " * note * ")"
        push!(not_loaded, text)
    end
    beat = Channel[]
    beat_anns = Annotation[]
    rb = get(meta, "representative_beat", nothing)
    if rb !== nothing
        for ch in rb["channels"]
            y = Float64[_num(v) for v in ch["samples"]]
            push!(beat, Channel(string(ch["label"]), string(get(ch, "units", "")),
                                _num(ch["sampling_rate_hz"]), y))
        end
        beat_anns = _annotations(get(rb, "annotations", nothing))
    end
    return Recording(
        string(meta["name"]),
        string(meta["format"]),
        string(get(meta, "start_time", "")),
        _num(meta["duration_s"]),
        w0,
        time,
        channels,
        _annotations(meta["annotations"]),
        not_loaded,
        beat,
        beat_anns,
    )
end

"""
    synthetic_recording(; n=80_000, fs=500.0)

Two-channel sine/square recording with one beat annotation.
`n` is large enough that the HTML plot decimates the overview.
"""
function synthetic_recording(; n::Int=80_000, fs::Float64=500.0)
    t = collect(range(0.0, step=1 / fs, length=n))
    y1 = sin.(2π .* 1.2 .* t) .+ 0.15 .* sin.(2π .* 8 .* t)
    y2 = 0.6 .* sign.(sin.(2π .* 0.5 .* t)) .+ 0.05 .* cos.(2π .* 3 .* t)
    return Recording(
        "synthetic",
        "synthetic",
        "00:00:00",
        t[end],
        0.0,
        t,
        [Channel("I", "mV", fs, y1), Channel("II", "mV", fs, y2)],
        [Annotation(1.25, 0.0, "N", "Normal beat"),
         Annotation(20.0, 5.0, "event", "Five-second mark")],
    )
end

function ensure_plotly()
    path = joinpath(ROOT, "julia", "vendor", "plotly.min.js")
    if !isfile(path)
        mkpath(dirname(path))
        run(`curl -fsSL -o $path $PLOTLY_URL`)
    end
    src = read(path, String)
    return replace(src, "</" => "<\\/")
end

_jsnum(v) = isfinite(v) ? v : nothing

function _payload(rec::Recording, max_points::Int, layout::Symbol)
    return Dict(
        "name" => rec.name,
        "format" => rec.format,
        "startTime" => rec.start_time,
        "duration" => rec.duration_s,
        "time" => [_jsnum(x) for x in rec.time],
        "maxPoints" => max_points,
        "layout" => String(layout),
        "notLoaded" => rec.not_loaded,
        "channels" => [
            Dict(
                "name" => ch.name,
                "units" => ch.units,
                "fs" => ch.fs,
                "y" => [_jsnum(v) for v in ch.y],
                "t" => isempty(ch.t) ? nothing : [_jsnum(x) for x in ch.t],
                "kind" => ch.kind,
                "hidden" => ch.hidden,
            )
            for ch in rec.channels
        ],
        "annotations" => [
            Dict(
                "onset" => a.onset,
                "duration" => a.duration,
                "label" => a.label,
                "description" => a.description,
            ) for a in rec.annotations
        ],
        "beat" => [
            Dict("name" => ch.name, "units" => ch.units, "fs" => ch.fs,
                 "y" => [_jsnum(v) for v in ch.y])
            for ch in rec.beat
        ],
        "beatAnnotations" => [
            Dict("onset" => a.onset, "duration" => a.duration,
                 "label" => a.label, "description" => a.description)
            for a in rec.beat_annotations
        ],
    )
end

"""
    plot_recording(rec; outfile, max_points=2000, layout=:auto)

Write a self-contained HTML file. The page pans and zooms, toggles channels,
shows an overview window, overlays annotations, and min/max-decimates long
series. Zooming in redraws the visible window from the embedded samples, up to
full resolution when the window is short enough.

Each channel is drawn on its own timebase, so mixed-rate exports are not
resampled. Channels the CLI did not load are listed in the header.

`layout` chooses the main view:

- `:stacked` — one stacked trace per channel (every format)
- `:ecg12` — 12-lead ECG paper: 25 mm/s, 10 mm/mV, 1 mm / 5 mm grid, the
  3×4 lead layout plus a lead II rhythm strip, 1 mV calibration pulses.
  III, aVR, aVL and aVF are derived from I and II when the file has only the
  8 independent leads (SCP-ECG), and are labelled as derived.
- `:auto` — `:ecg12` when I, II and V1–V6 are present at one sampling rate,
  else `:stacked`. A toolbar button switches between the two.

A representative beat (HL7 aECG derived series) is drawn as a 3×4 panel of
beat waveforms on ECG paper with its P / QRS / T marks overlaid.
"""
function plot_recording(rec::Recording; outfile::AbstractString, max_points::Int=2000,
                        layout::Symbol=:auto)
    layout in (:auto, :stacked, :ecg12) || error("layout must be :auto, :stacked or :ecg12")
    isempty(rec.channels) && error("recording has no channels to plot")
    isempty(rec.time) && error("recording has no samples to plot")
    plotly = ensure_plotly()
    data = JSON.json(_payload(rec, max_points, layout))
    html = """
    <!DOCTYPE html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <title>$(rec.name) — meddb</title>
    <script>$plotly</script>
    <style>
      :root { color-scheme: dark; }
      body { margin: 0; font-family: "Segoe UI", sans-serif; background: #101418; color: #e8eef4; }
      header { padding: 10px 16px 0; }
      h1 { font-size: 18px; margin: 0 0 4px; }
      p { margin: 0; color: #9aabba; font-size: 13px; }
      p.warn { color: #ffb020; }
      #toolbar { display: flex; flex-wrap: wrap; gap: 10px 16px; align-items: center; padding: 10px 16px; }
      button { background: #243140; color: #e8eef4; border: 1px solid #3d5166; border-radius: 4px; padding: 4px 10px; cursor: pointer; }
      button:hover { background: #31445a; }
      button.on { background: #3d5166; border-color: #8fd0ff; }
      label.ch { display: inline-flex; gap: 6px; align-items: center; font-size: 13px; }
      #channels { display: inline-flex; flex-wrap: wrap; gap: 2px 10px; max-height: 7.5em; overflow-y: auto; }
      #streams { display: inline-flex; flex-wrap: wrap; gap: 6px; }
      #status { margin-left: auto; color: #8fd0ff; font-size: 13px; }
      #main { height: 68vh; }
      #overview { height: 18vh; }
      #paper { height: 78vh; display: none; }
      #beat { height: 62vh; display: none; }
      h2 { font-size: 15px; margin: 14px 16px 2px; display: none; }
    </style>
    </head>
    <body>
    <header>
      <h1 id="title"></h1>
      <p id="subtitle"></p>
      <p id="notloaded" class="warn"></p>
    </header>
    <div id="toolbar">
      <span id="channels"></span>
      <button type="button" data-window="5">5 s</button>
      <button type="button" data-window="10">10 s</button>
      <button type="button" data-window="30">30 s</button>
      <button type="button" data-window="all">all</button>
      <button type="button" id="layoutToggle" hidden>12-lead paper</button>
      <span id="status"></span>
    </div>
    <div id="main"></div>
    <div id="overview"></div>
    <div id="paper"></div>
    <h2 id="beatTitle">Representative beat (derived series) with P / QRS / T marks</h2>
    <div id="beat"></div>
    <script>
    const REC = $data;
    const COLORS = ["#4cc2ff","#ffb020","#3dd68c","#ff6b6b","#c084fc","#f472b6","#a3e635","#38bdf8","#fb7185","#facc15","#22d3ee","#e879f9"];
    const time = REC.time;
    REC.channels.forEach(ch => { ch.x = ch.t || time; });
    let t0 = Infinity, t1 = -Infinity;
    REC.channels.forEach(ch => {
      if (ch.x.length) { t0 = Math.min(t0, ch.x[0]); t1 = Math.max(t1, ch.x[ch.x.length - 1]); }
    });
    if (!isFinite(t0)) { t0 = 0; t1 = 0; }
    const rates = [...new Set(REC.channels.map(ch => ch.fs))].filter(f => f > 0).sort((a, b) => b - a);
    const mixed = rates.length > 1;

    function finite(v) { return v !== null && v !== undefined && !Number.isNaN(v); }

    function decimate(x, y, i0, i1, maxPoints) {
      const xs = [], ys = [];
      const n = Math.max(0, i1 - i0);
      if (n <= maxPoints) {
        for (let i = i0; i < i1; i++) {
          if (!finite(y[i])) continue;
          xs.push(x[i]); ys.push(y[i]);
        }
        return [xs, ys, false];
      }
      const buckets = Math.max(1, Math.floor(maxPoints / 2));
      const size = Math.ceil(n / buckets);
      for (let b = 0; b < buckets; b++) {
        const a = i0 + b * size;
        const c = Math.min(i1, a + size);
        let min = Infinity, max = -Infinity, imin = a, imax = a, seen = false;
        for (let i = a; i < c; i++) {
          const v = y[i];
          if (!finite(v)) continue;
          seen = true;
          if (v < min) { min = v; imin = i; }
          if (v > max) { max = v; imax = i; }
        }
        if (!seen) continue;
        if (imin <= imax) { xs.push(x[imin], x[imax]); ys.push(min, max); }
        else { xs.push(x[imax], x[imin]); ys.push(max, min); }
      }
      return [xs, ys, true];
    }

    function indexAt(x, t) {
      if (!x.length) return 0;
      let lo = 0, hi = x.length - 1;
      while (lo < hi) {
        const mid = (lo + hi) >> 1;
        if (x[mid] < t) lo = mid + 1;
        else hi = mid;
      }
      return lo;
    }

    // Each channel is scaled to its own min–max band before stacking, so a
    // large-range channel (e.g. impedance) does not flatten the others.
    // Hover text still shows the channel's real value and units.
    const bands = REC.channels.map(ch => {
      let min = Infinity, max = -Infinity;
      const step = Math.max(1, Math.floor(ch.y.length / 4000));
      for (let i = 0; i < ch.y.length; i += step) {
        const v = ch.y[i];
        if (!finite(v)) continue;
        if (v < min) min = v;
        if (v > max) max = v;
      }
      if (!finite(min) || !isFinite(min)) return {mid: 0, span: 1};
      return {mid: (min + max) / 2, span: max > min ? max - min : 1};
    });
    // Channels an export marks "hidden" (FIF: MEG and stim next to EEG)
    // start switched off. Visible channels are stacked without gaps, so
    // toggling restacks the view.
    const visible = REC.channels.map(ch => !ch.hidden);
    if (!visible.some(v => v)) visible.fill(true);
    const offsets = [];
    let cursor = 0;
    function restack() {
      cursor = 0;
      for (let i = REC.channels.length - 1; i >= 0; i--) {
        offsets[i] = cursor + 0.5;
        if (visible[i]) cursor += 1.35;
      }
      if (cursor === 0) cursor = 1.35;
    }
    restack();

    const channelBox = document.getElementById("channels");
    const boxes = [];
    let groupButtons = [];
    REC.channels.forEach((ch, i) => {
      const label = document.createElement("label");
      label.className = "ch";
      const box = document.createElement("input");
      box.type = "checkbox";
      box.checked = visible[i];
      box.addEventListener("change", () => {
        visible[i] = box.checked;
        refreshStack();
      });
      label.appendChild(box);
      label.appendChild(document.createTextNode(ch.name + (ch.units ? " (" + ch.units + ")" : "") +
        (mixed ? " " + ch.fs + " Hz" : "")));
      if (ch.kind) label.title = ch.kind;
      label.style.color = COLORS[i % COLORS.length];
      channelBox.appendChild(label);
      boxes.push(box);
    });
    // One toggle per group shows or hides all of its channels: channel types
    // when the export has them (FIF: eeg, grad, mag, stim, ...), else streams
    // of a multi-stream file (XDF labels channels "<stream>/<channel>").
    const byType = REC.channels.every(ch => ch.kind);
    const groupOf = byType ? (ch => ch.kind)
      : (ch => ch.name.includes("/") ? ch.name.slice(0, ch.name.indexOf("/")) : null);
    const groups = [...new Set(REC.channels.map(groupOf))];
    if (groups.length > 1 && !groups.includes(null)) {
      const bar = document.createElement("span");
      bar.id = "streams";
      groups.forEach(g => {
        const members = REC.channels.map((ch, i) => groupOf(ch) === g ? i : -1).filter(i => i >= 0);
        const b = document.createElement("button");
        b.type = "button";
        b.textContent = byType ? g + " (" + members.length + ")" : g;
        b.title = "show or hide every " + (byType ? g + " channel" : "channel of stream " + g);
        b.addEventListener("click", () => {
          const show = !b.classList.contains("on");
          members.forEach(i => { visible[i] = show; boxes[i].checked = show; });
          refreshStack();
        });
        bar.appendChild(b);
        groupButtons.push([b, members]);
      });
      channelBox.parentNode.insertBefore(bar, channelBox.nextSibling);
    }
    function syncGroupButtons() {
      groupButtons.forEach(([b, members]) => b.classList.toggle("on", members.some(i => visible[i])));
    }
    syncGroupButtons();

    document.getElementById("title").textContent = REC.name + " (" + REC.format + ")";
    document.getElementById("subtitle").textContent =
      "start " + (REC.startTime || "0") + " · file " + REC.duration.toFixed(3) +
      " s · " + REC.channels.length + " channel(s) · " + REC.annotations.length + " annotation(s) in this export" +
      (mixed ? " · mixed rates " + rates.join(" / ") + " Hz, each channel on its own timebase" : "");
    if (REC.notLoaded.length) {
      document.getElementById("notloaded").textContent =
        "Not loaded in this export: " + REC.notLoaded.join("; ") +
        ". Re-export with --duration or --full to include them.";
    }

    function shifted(y, i) {
      const b = bands[i];
      return y.map(v => finite(v) ? (v - b.mid) / b.span + offsets[i] : null);
    }

    function tracesFor(a, b) {
      let decimated = false;
      const traces = REC.channels.map((ch, i) => {
        const i0 = indexAt(ch.x, a);
        const i1 = Math.min(ch.x.length, Math.max(i0 + 1, indexAt(ch.x, b) + 1));
        const [xs, ys, was] = decimate(ch.x, ch.y, i0, i1, REC.maxPoints);
        if (was) decimated = true;
        return {
          type: "scatter",
          mode: "lines",
          name: ch.name,
          x: xs,
          y: shifted(ys, i),
          line: {color: COLORS[i % COLORS.length], width: 1},
          visible: visible[i],
          hovertemplate: ch.name + " %{customdata:.4g} " + (ch.units || "") + "<extra></extra>",
          customdata: ys
        };
      });
      const marks = REC.annotations.filter(m => m.duration <= 0 && m.onset >= a && m.onset <= b);
      traces.push({
        type: "scatter",
        mode: marks.length && marks.length <= 40 ? "markers+text" : "markers",
        name: "annotations",
        x: marks.map(m => m.onset),
        y: marks.map(() => cursor),
        text: marks.map(m => m.label),
        customdata: [],
        textposition: "top center",
        marker: {color: "#ffe08a", size: 8, symbol: "diamond"},
        hovertext: marks.map(m => m.label + (m.description ? " — " + m.description : "")),
        hoverinfo: "text",
        showlegend: false
      });
      return [traces, decimated];
    }

    function shapesFor() {
      return REC.annotations.filter(m => m.duration > 0).map(m => ({
        type: "rect", xref: "x", yref: "paper",
        x0: m.onset, x1: m.onset + m.duration, y0: 0, y1: 1,
        fillcolor: "rgba(255, 196, 80, 0.16)", line: {width: 0}, layer: "below"
      }));
    }

    const initialSpan = Math.min(10, t1 - t0);
    let view0 = t0;
    let view1 = t0 + (initialSpan > 0 ? initialSpan : 1);
    let ignoreRelayout = false;
    let built = tracesFor(view0, view1);

    const layout = {
      paper_bgcolor: "#101418",
      plot_bgcolor: "#101418",
      font: {color: "#e8eef4"},
      margin: {l: 50, r: 20, t: 10, b: 40},
      xaxis: {title: "Time (s)", range: [view0, view1], gridcolor: "#243140", zeroline: false},
      yaxis: {title: "stacked (per-channel scale)", gridcolor: "#243140", zeroline: false, showticklabels: false},
      shapes: shapesFor(),
      showlegend: false,
      dragmode: "pan"
    };
    Plotly.newPlot("main", built[0], layout, {responsive: true, scrollZoom: true, displaylogo: false});

    const overviewRaw = REC.channels.map(ch => decimate(ch.x, ch.y, 0, ch.y.length, 800));
    function overviewTracesNow() {
      return REC.channels.map((ch, i) => ({
        type: "scatter", mode: "lines", name: ch.name,
        x: overviewRaw[i][0], y: shifted(overviewRaw[i][1], i),
        line: {color: COLORS[i % COLORS.length], width: 1},
        visible: visible[i],
        hoverinfo: "skip", showlegend: false
      }));
    }
    const overviewTraces = overviewTracesNow();
    function overviewShapes() {
      return [{
        type: "rect", xref: "x", yref: "paper",
        x0: view0, x1: view1, y0: 0, y1: 1,
        fillcolor: "rgba(76, 194, 255, 0.18)",
        line: {color: "#4cc2ff", width: 1}
      }];
    }
    Plotly.newPlot("overview", overviewTraces, {
      paper_bgcolor: "#101418", plot_bgcolor: "#161d24",
      font: {color: "#e8eef4"},
      margin: {l: 50, r: 20, t: 4, b: 30},
      xaxis: {range: [t0, t1], gridcolor: "#243140", title: "overview"},
      yaxis: {visible: false, range: [0, cursor || 1]},
      shapes: overviewShapes(),
      showlegend: false
    }, {responsive: true, displayModeBar: false, displaylogo: false});

    function setStatus(decimated, from, to) {
      let fast = REC.channels[0];
      REC.channels.forEach(ch => { if (ch.fs > fast.fs) fast = ch; });
      const shown = Math.max(0, indexAt(fast.x, to) - indexAt(fast.x, from));
      document.getElementById("status").textContent =
        (paperMode ? "12-lead paper 25 mm/s 10 mm/mV" : (decimated ? "decimated overview" : "full resolution")) +
        " · " + shown + " of " + fast.x.length + " samples" + (mixed ? " at " + fast.fs + " Hz" : "") + " · " +
        from.toFixed(3) + "–" + to.toFixed(3) + " s";
    }

    // ---- 12-lead ECG paper ------------------------------------------------
    const LEADS = ["I","II","III","aVR","aVL","aVF","V1","V2","V3","V4","V5","V6"];
    function leadKey(name) {
      let s = String(name).split("@")[0].trim().toUpperCase().replace(/^MDC_ECG_LEAD_/, "").replace(/^LEAD[ _-]?/, "");
      if (s === "AVR" || s === "AVL" || s === "AVF") s = "a" + s.slice(1);
      return s;
    }
    function toMv(units) {
      const u = String(units || "").trim().toLowerCase().replace("µ", "u").replace("μ", "u");
      if (u === "uv") return 0.001;
      if (u === "nv") return 1e-6;
      if (u === "v") return 1000;
      return 1;
    }
    function resolveLeads(chs) {
      const found = {};
      chs.forEach(ch => { const k = leadKey(ch.name); if (LEADS.includes(k) && !found[k]) found[k] = ch; });
      const need = ["I","II","V1","V2","V3","V4","V5","V6"];
      if (!need.every(k => found[k])) return null;
      const fs = found.I.fs;
      if (!need.every(k => found[k].fs === fs)) return null;
      const out = {}, derived = {};
      LEADS.forEach(k => { if (found[k]) out[k] = {x: found[k].x, y: found[k].y.map(v => finite(v) ? v * toMv(found[k].units) : null)}; });
      const I = out.I.y, II = out.II.y;
      const combo = f => I.map((a, i) => finite(a) && finite(II[i]) ? f(a, II[i]) : null);
      if (!out.III) { out.III = {x: out.I.x, y: combo((a, b) => b - a)}; derived.III = true; }
      if (!out.aVR) { out.aVR = {x: out.I.x, y: combo((a, b) => -(a + b) / 2)}; derived.aVR = true; }
      if (!out.aVL) { out.aVL = {x: out.I.x, y: combo((a, b) => a - b / 2)}; derived.aVL = true; }
      if (!out.aVF) { out.aVF = {x: out.I.x, y: combo((a, b) => b - a / 2)}; derived.aVF = true; }
      return {leads: out, derived, fs};
    }
    const ECG = resolveLeads(REC.channels);
    const ROWS = [["I","aVR","V1","V4"], ["II","aVL","V2","V5"], ["III","aVF","V3","V6"]];
    const ROW_MV = 3.5, PAGE_S = 10, COL_S = 2.5;
    function paperAxes(xr, yr, anchor) {
      const grid = {showgrid: true, gridcolor: "#f2a0a0", gridwidth: 1, zeroline: false,
        minor: {showgrid: true, gridcolor: "#fbdada", gridwidth: 0.5}, showticklabels: false, fixedrange: true};
      return [
        Object.assign({}, grid, {range: xr, dtick: 0.2, tick0: 0, minor: Object.assign({}, grid.minor, {dtick: 0.04})}),
        Object.assign({}, grid, {range: yr, dtick: 0.5, tick0: 0, minor: Object.assign({}, grid.minor, {dtick: 0.1}),
          scaleanchor: anchor, scaleratio: 0.4})
      ];
    }
    function beatTint(label) {
      if (/qrs/i.test(label)) return "rgba(220, 60, 60, 0.45)";
      if (/^p/i.test(label)) return "rgba(40, 120, 220, 0.45)";
      return "rgba(40, 170, 90, 0.45)";
    }
    function calPulse(base, x0) {
      return {x: [x0, x0 + 0.05, x0 + 0.05, x0 + 0.25, x0 + 0.25, x0 + 0.3],
              y: [base, base, base + 1, base + 1, base, base]};
    }
    function drawPaper(start) {
      if (!ECG) return;
      const traces = [], notes = [];
      const segX = [], segY = [];
      const push = (lead, base, a, b) => {
        const L = ECG.leads[lead];
        const i0 = indexAt(L.x, start + a), i1 = indexAt(L.x, start + b);
        for (let i = i0; i < i1 && i < L.x.length; i++) {
          segX.push(L.x[i] - start); segY.push(finite(L.y[i]) ? L.y[i] + base : null);
        }
        segX.push(null); segY.push(null);
      };
      ROWS.forEach((row, r) => {
        const base = -r * ROW_MV;
        row.forEach((lead, c) => {
          push(lead, base, c * COL_S, (c + 1) * COL_S);
          notes.push({x: c * COL_S + 0.05, y: base + 1.3, text: lead + (ECG.derived[lead] ? " (derived)" : ""),
            showarrow: false, xanchor: "left", font: {color: "#202020", size: 12}});
        });
        const cal = calPulse(base, -0.4);
        segX.push(...cal.x, null); segY.push(...cal.y, null);
      });
      const rbase = -3 * ROW_MV;
      push("II", rbase, 0, PAGE_S);
      const cal = calPulse(rbase, -0.4);
      segX.push(...cal.x, null); segY.push(...cal.y, null);
      notes.push({x: 0.05, y: rbase + 1.3, text: "II rhythm", showarrow: false, xanchor: "left", font: {color: "#202020", size: 12}});
      traces.push({type: "scatter", mode: "lines", x: segX, y: segY, line: {color: "#111111", width: 1},
        hoverinfo: "skip", showlegend: false, connectgaps: false});
      const sep = [];
      for (let c = 1; c < 4; c++) {
        for (let r = 0; r < 3; r++) {
          sep.push({type: "line", xref: "x", yref: "y", x0: c * COL_S, x1: c * COL_S,
            y0: -r * ROW_MV - 0.4, y1: -r * ROW_MV + 0.4, line: {color: "#111111", width: 1.5}});
        }
      }
      // Wave / beat annotations: coloured bands under the rhythm strip.
      // Annotations longer than 2 s (rhythm statements) go in the title.
      const inPage = REC.annotations.filter(m => m.onset <= start + PAGE_S && m.onset + Math.max(m.duration, 0) >= start);
      const longNotes = inPage.filter(m => m.duration >= 2).map(m => m.label);
      const lane = rbase - 1.8;
      inPage.filter(m => m.duration < 2).forEach(m => {
        const a = Math.max(0, m.onset - start), b = Math.min(PAGE_S, m.onset + m.duration - start);
        if (m.duration > 0) {
          sep.push({type: "rect", xref: "x", yref: "y", x0: a, x1: b, y0: lane - 0.25, y1: lane + 0.25,
            fillcolor: beatTint(m.label), line: {width: 0}});
        } else {
          sep.push({type: "line", xref: "x", yref: "y", x0: a, x1: a, y0: lane - 0.3, y1: lane + 0.3,
            line: {color: "rgba(30, 140, 70, 0.95)", width: 1.5}});
        }
      });
      const shortCount = inPage.length - longNotes.length;
      if (shortCount) {
        notes.push({x: 0.05, y: lane + 0.35, text: "annotations: P (blue) · QRS (red) · T / other (green) · " + shortCount + " in view",
          showarrow: false, xanchor: "left", yanchor: "bottom", font: {color: "#404040", size: 10}});
      }
      const [xa, ya] = paperAxes([-0.5, PAGE_S], [rbase - 2.3, 2], "x");
      Plotly.react("paper", traces, {
        paper_bgcolor: "#fff6f6", plot_bgcolor: "#fff6f6", font: {color: "#202020"},
        margin: {l: 10, r: 10, t: 30, b: 10}, xaxis: xa, yaxis: ya, annotations: notes, shapes: sep,
        title: {text: "25 mm/s · 10 mm/mV · " + ECG.fs + " Hz · " + start.toFixed(2) + "–" + (start + PAGE_S).toFixed(2) + " s" +
          (longNotes.length ? " · " + [...new Set(longNotes)].join(", ") : ""),
          font: {size: 13}, x: 0.01, xanchor: "left"},
        showlegend: false
      }, {responsive: true, displaylogo: false});
    }

    let paperMode = false;
    const toggle = document.getElementById("layoutToggle");
    function setMode(paper) {
      paperMode = paper && !!ECG;
      document.getElementById("main").style.display = paperMode ? "none" : "block";
      document.getElementById("overview").style.display = paperMode ? "none" : "block";
      document.getElementById("paper").style.display = paperMode ? "block" : "none";
      toggle.textContent = paperMode ? "stacked view" : "12-lead paper";
      toggle.classList.toggle("on", paperMode);
      if (paperMode) drawPaper(view0);
      else { Plotly.Plots.resize("main"); Plotly.Plots.resize("overview"); }
      setStatus(built[1], view0, paperMode ? Math.min(t1, view0 + PAGE_S) : view1);
    }
    if (ECG) {
      toggle.hidden = false;
      toggle.addEventListener("click", () => setMode(!paperMode));
    }

    // ---- representative beat (aECG derived series) -----------------------
    function drawBeat() {
      if (!REC.beat || !REC.beat.length) return;
      document.getElementById("beat").style.display = "block";
      document.getElementById("beatTitle").style.display = "block";
      const byKey = {};
      REC.beat.forEach(ch => { byKey[leadKey(ch.name)] = ch; });
      const order = ["I","aVR","V1","V4","II","aVL","V2","V5","III","aVF","V3","V6"].filter(k => byKey[k]);
      REC.beat.forEach(ch => { const k = leadKey(ch.name); if (!order.includes(k)) order.push(k); });
      const cols = 4, rows = Math.ceil(order.length / cols);
      let span = 0, lo = Infinity, hi = -Infinity;
      order.forEach(k => {
        const ch = byKey[k], s = toMv(ch.units);
        span = Math.max(span, ch.y.length / ch.fs);
        ch.y.forEach(v => { if (finite(v)) { lo = Math.min(lo, v * s); hi = Math.max(hi, v * s); } });
      });
      lo = Math.floor((Math.min(lo, -0.5) - 0.2) * 2) / 2; hi = Math.ceil((Math.max(hi, 0.5) + 0.4) * 2) / 2;
      const traces = [], shapes = [], notes = [];
      const lay = {paper_bgcolor: "#fff6f6", plot_bgcolor: "#fff6f6", font: {color: "#202020"},
        margin: {l: 10, r: 10, t: 10, b: 10}, showlegend: false,
        grid: {rows, columns: cols, pattern: "independent", xgap: 0.04, ygap: 0.08}};
      const marks = REC.beatAnnotations || [];
      order.forEach((k, n) => {
        const ch = byKey[k], s = toMv(ch.units), ax = n === 0 ? "" : String(n + 1);
        traces.push({type: "scatter", mode: "lines", xaxis: "x" + ax, yaxis: "y" + ax,
          x: ch.y.map((_, i) => i / ch.fs), y: ch.y.map(v => finite(v) ? v * s : null),
          line: {color: "#111111", width: 1.2}, name: k,
          hovertemplate: k + " %{y:.3f} mV @ %{x:.3f} s<extra></extra>"});
        const [xa, ya] = paperAxes([0, span], [lo, hi], "x" + ax);
        lay["xaxis" + ax] = xa; lay["yaxis" + ax] = ya;
        notes.push({xref: "x" + ax, yref: "y" + ax, x: 0.01 * span, y: hi - 0.15, text: k, showarrow: false,
          xanchor: "left", yanchor: "top", font: {size: 12}});
        marks.forEach(m => {
          const yr = "y" + ax + " domain";
          if (m.duration > 0) {
            shapes.push({type: "rect", xref: "x" + ax, yref: yr, x0: m.onset, x1: m.onset + m.duration, y0: 0, y1: 1,
              fillcolor: beatTint(m.label), opacity: 0.5, line: {width: 0}, layer: "below"});
          } else {
            shapes.push({type: "line", xref: "x" + ax, yref: yr, x0: m.onset, x1: m.onset, y0: 0, y1: 1,
              line: {color: "rgba(40, 170, 90, 0.9)", width: 1.5, dash: "dot"}});
          }
          if (n === 0) notes.push({xref: "x", yref: "y domain", x: m.onset + Math.max(m.duration, 0) / 2, y: 0.02,
            text: m.label.replace(/ wave\$/i, ""), showarrow: false, font: {size: 10, color: "#444"}, yanchor: "bottom"});
        });
      });
      lay.shapes = shapes; lay.annotations = notes;
      Plotly.newPlot("beat", traces, lay, {responsive: true, displaylogo: false});
    }
    drawBeat();

    setStatus(built[1], view0, view1);
    if (ECG && (REC.layout === "ecg12" || REC.layout === "auto")) setMode(true);

    // After a channel or group toggle: restack the visible channels and
    // redraw both plots (hidden channels leave no gap).
    function refreshStack() {
      restack();
      syncGroupButtons();
      built = tracesFor(view0, view1);
      ignoreRelayout = true;
      const gm = document.getElementById("main").layout, go = document.getElementById("overview").layout;
      Promise.all([
        Plotly.react("main", built[0], Object.assign({}, gm,
          {yaxis: Object.assign({}, gm.yaxis, {autorange: true})})),
        Plotly.react("overview", overviewTracesNow(), Object.assign({}, go,
          {yaxis: Object.assign({}, go.yaxis, {range: [0, cursor || 1]})}))
      ]).then(() => { ignoreRelayout = false; });
      if (!paperMode) setStatus(built[1], view0, view1);
    }

    function applyWindow(a, b, redraw) {
      view0 = Math.max(t0, Math.min(a, b));
      view1 = Math.min(t1, Math.max(a, b));
      if (view1 - view0 < 1e-6) view1 = Math.min(t1, view0 + 1e-3);
      const next = tracesFor(view0, view1);
      built = next;
      if (redraw) {
        ignoreRelayout = true;
        Promise.all([
          Plotly.restyle("main", {
            x: next[0].map(tr => tr.x),
            y: next[0].map(tr => tr.y),
            customdata: next[0].map(tr => tr.customdata || []),
            text: next[0].map(tr => tr.text || [])
          }, next[0].map((_, i) => i)),
          Plotly.relayout("main", {"xaxis.range": [view0, view1]})
        ]).then(() => { ignoreRelayout = false; });
      }
      Plotly.relayout("overview", {shapes: overviewShapes()});
      if (paperMode) drawPaper(view0);
      setStatus(next[1], view0, paperMode ? Math.min(t1, view0 + PAGE_S) : view1);
    }

    document.getElementById("main").on("plotly_relayout", ev => {
      if (ignoreRelayout) return;
      if (ev["xaxis.range[0]"] === undefined && ev["xaxis.range"] === undefined) {
        if (ev["xaxis.autorange"]) applyWindow(t0, t1, true);
        return;
      }
      const a = ev["xaxis.range"] ? ev["xaxis.range"][0] : ev["xaxis.range[0]"];
      const b = ev["xaxis.range"] ? ev["xaxis.range"][1] : ev["xaxis.range[1]"];
      applyWindow(a, b, true);
    });

    document.getElementById("overview").on("plotly_click", ev => {
      if (!ev.points || !ev.points.length) return;
      const width = Math.max(view1 - view0, (t1 - t0) / 20);
      const center = ev.points[0].x;
      applyWindow(center - width / 2, center + width / 2, true);
    });

    document.querySelectorAll("button[data-window]").forEach(btn => {
      btn.addEventListener("click", () => {
        const which = btn.dataset.window;
        if (which === "all") applyWindow(t0, t1, true);
        else {
          const width = parseFloat(which);
          applyWindow(view0, Math.min(t1, view0 + width), true);
        }
      });
    });

    window.addEventListener("keydown", ev => {
      const width = paperMode ? PAGE_S : view1 - view0;
      const step = paperMode ? PAGE_S : width * 0.5;
      if (ev.key === "ArrowRight") applyWindow(view0 + step, view0 + step + width, true);
      if (ev.key === "ArrowLeft") applyWindow(view0 - step, view0 - step + width, true);
    });
    </script>
    </body>
    </html>
    """
    open(outfile, "w") do io
        write(io, html)
    end
    return outfile
end

function parse_plot_args(args; default_duration::Float64=30.0)
    if length(args) < 2
        error("usage: INPUT OUTPUT.html [--start SEC] [--duration SEC] [--layout auto|stacked|ecg12] " *
              "[--hypnogram FILE] [--hea FILE] [--rate HZ]")
    end
    input = args[1]
    output = args[2]
    start = 0.0
    duration = default_duration
    layout = :auto
    extra = String[]
    i = 3
    while i <= length(args)
        flag = args[i]
        if flag in ("--start", "--duration", "--hypnogram", "--hea", "--annotations", "--layout", "--rate")
            i + 1 <= length(args) || error("$flag needs a value")
            if flag == "--start"
                start = parse(Float64, args[i + 1])
            elseif flag == "--duration"
                duration = parse(Float64, args[i + 1])
            elseif flag == "--layout"
                layout = Symbol(args[i + 1])
                layout in (:auto, :stacked, :ecg12) || error("--layout must be auto, stacked or ecg12")
            else
                push!(extra, flag == "--annotations" ? "--hypnogram" : flag, args[i + 1])
            end
            i += 2
        else
            error("unknown argument $flag")
        end
    end
    return (; input, output, start, duration, layout, extra)
end

function cli_export(tool::AbstractString, input::AbstractString, outfile::AbstractString;
                    start::Float64=0.0, duration::Float64=30.0,
                    pass_duration::Bool=true, extra::Vector{String}=String[],
                    layout::Symbol=:auto)
    bin = joinpath(ROOT, "bin", tool)
    isfile(bin) || error("missing $bin — build the Ada tools with alr build or gprbuild -P meddb.gpr")
    dir = mktempdir()
    prefix = joinpath(dir, "recording")
    argv = String[bin, input, "--export", prefix, "--start", string(start)]
    if pass_duration
        append!(argv, ["--duration", string(duration)])
    end
    append!(argv, extra)
    run(Cmd(argv))
    rec = load_export(prefix)
    plot_recording(rec; outfile, layout)
    return outfile
end

end
