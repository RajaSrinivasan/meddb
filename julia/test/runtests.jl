# Unit tests for MeddbPlots that need no Ada build and no downloads.
# Run: julia --project=julia julia/test/runtests.jl
using Test
using MeddbPlots

function write_export(dir)
    prefix = joinpath(dir, "rec")
    open(prefix * ".json", "w") do io
        write(io, """
        {
          "meddb_export_version": 1,
          "name": "mixed", "format": "synthetic", "source": "memory", "start_time": "",
          "duration_s": 2,
          "window": {"start_s": 1, "duration_s": 1},
          "csv_timebase_hz": 4,
          "annotations_in_file": 1,
          "comments": [],
          "channels": [
            {"index": 1, "label": "fast", "column": "fast", "units": "mV", "sampling_rate_hz": 4,
             "gain": 0, "baseline": 0, "physical_min": 0, "physical_max": 0,
             "n_samples_in_file": 8, "n_samples_exported": 4, "exported": true, "note": ""},
            {"index": 2, "label": "slow", "column": "slow", "units": "uV", "sampling_rate_hz": 2,
             "gain": 0, "baseline": 0, "physical_min": 0, "physical_max": 0,
             "n_samples_in_file": 4, "n_samples_exported": 2, "exported": true,
             "type": "stim", "hidden": true, "note": ""},
            {"index": 3, "label": "PCG", "column": "PCG", "units": "", "sampling_rate_hz": 44100,
             "gain": 0, "baseline": 0, "physical_min": 0, "physical_max": 0,
             "n_samples_in_file": 88200, "n_samples_exported": 0, "exported": false,
             "note": "not loaded; pass --duration or --full"}
          ],
          "annotations": [
            {"onset_s": 1.25, "duration_s": 0, "label": "N", "channel": "", "description": "beat"}
          ],
          "representative_beat": {
            "channels": [
              {"label": "I", "units": "uV", "sampling_rate_hz": 500, "samples": [0, 10, 20]},
              {"label": "II", "units": "uV", "sampling_rate_hz": 500, "samples": [0, -5, -10]}
            ],
            "annotations": [
              {"onset_s": 0.002, "duration_s": 0.002, "label": "QRS", "channel": "", "description": ""}
            ]
          }
        }
        """)
    end
    open(prefix * ".csv", "w") do io
        println(io, "time_s,fast,slow")
        println(io, "1,1,10")
        println(io, "1.25,2,10")
        println(io, "1.5,3,20")
        println(io, "1.75,4,20")
    end
    return prefix
end

@testset "MeddbPlots" begin
    @testset "native_rows undoes the export hold" begin
        rows, idx = MeddbPlots.native_rows(8, 2.0, 8.0)
        @test rows == [1, 5]
        @test idx == [0, 1]
        rows, idx = MeddbPlots.native_rows(5, 136.0, 500.0)
        @test idx == [0, 1]
        @test rows == [1, 5]
    end

    mktempdir() do dir
        rec = load_export(write_export(dir))
        @testset "per-channel timebase" begin
            fast, slow = rec.channels
            @test isempty(fast.t)
            @test fast.y == [1.0, 2.0, 3.0, 4.0]
            @test slow.t == [1.0, 1.5]
            @test slow.y == [10.0, 20.0]
            @test rec.time == [1.0, 1.25, 1.5, 1.75]
        end
        @testset "channel type and hidden flag" begin
            fast, slow = rec.channels
            @test fast.kind == "" && !fast.hidden
            @test slow.kind == "stim" && slow.hidden
        end
        @testset "not-loaded channels are reported" begin
            @test length(rec.not_loaded) == 1
            @test occursin("PCG", rec.not_loaded[1])
            @test occursin("44100", rec.not_loaded[1])
        end
        @testset "representative beat" begin
            @test [c.name for c in rec.beat] == ["I", "II"]
            @test rec.beat[1].fs == 500.0
            @test rec.beat[2].y == [0.0, -5.0, -10.0]
            @test length(rec.beat_annotations) == 1
            @test rec.beat_annotations[1].label == "QRS"
        end
        @testset "HTML" begin
            out = joinpath(dir, "mixed.html")
            plot_recording(rec; outfile=out, layout=:stacked)
            html = read(out, String)
            @test occursin("Plotly.newPlot", html)
            @test occursin("\"notLoaded\"", html)
            @test occursin("\"beat\"", html)
            @test occursin("function drawPaper", html)
            @test occursin("\"layout\":\"stacked\"", html)
            @test occursin("\"hidden\":true", html)
            @test occursin("\"kind\":\"stim\"", html)
            @test occursin("function refreshStack", html)
            @test_throws ErrorException plot_recording(rec; outfile=out, layout=:bogus)
        end
    end

    @testset "old 8-argument Recording still works" begin
        rec = synthetic_recording(; n=1000)
        @test isempty(rec.not_loaded)
        @test isempty(rec.beat)
        @test all(isempty(ch.t) for ch in rec.channels)
        @test all(ch.kind == "" && !ch.hidden for ch in rec.channels)
    end

    @testset "parse_plot_args --layout" begin
        args = parse_plot_args(["in.scp", "out.html", "--layout", "ecg12", "--duration", "5",
                                "--markers", "marks.json"])
        @test args.layout == :ecg12
        @test args.duration == 5.0
        @test args.markers == "marks.json"
        @test isempty(args.extra)
        @test_throws ErrorException parse_plot_args(["a", "b", "--layout", "grid"])
        @test_throws ErrorException parse_plot_args(["a", "b", "--markers"])
    end

    @testset "marker channel matching" begin
        rec = synthetic_recording(; n=1000)
        @test MeddbPlots.match_channels(rec, "I") == [1]
        @test MeddbPlots.match_channels(rec, "i") == [1]
        @test MeddbPlots.match_channels(rec, "II") == [2]
        @test MeddbPlots.match_channels(rec, "MDC_ECG_LEAD_II") == [2]
        @test MeddbPlots.match_channels(rec, "ABP") == Int[]
        @test MeddbPlots.match_channels(rec, "") == Int[]
        xdf = MeddbPlots.Recording(
            "x", "xdf", "", 1.0, 0.0, [0.0, 0.1],
            [MeddbPlots.Channel("Muse EEG/TP9", "uV", 256.0, [1.0, 2.0])],
            MeddbPlots.Annotation[],
        )
        @test MeddbPlots.match_channels(xdf, "TP9") == [1]
        @test MeddbPlots.match_channels(xdf, "Muse EEG/TP9") == [1]
        @test MeddbPlots.match_channels(xdf, "TP10") == Int[]
        dup = MeddbPlots.Recording(
            "h", "hdf5", "", 1.0, 0.0, [0.0, 0.1],
            [MeddbPlots.Channel("ECG@200Hz", "mV", 200.0, [1.0, 2.0]),
             MeddbPlots.Channel("ECG@500Hz", "mV", 500.0, [1.0, 2.0]),
             MeddbPlots.Channel("PPG", "", 125.0, [1.0, 2.0])],
            MeddbPlots.Annotation[],
        )
        @test MeddbPlots.match_channels(dup, "ECG") == [1, 2]
        @test MeddbPlots.match_channels(dup, "ECG@500Hz") == [2]
        @test MeddbPlots.match_channels(dup, "PPG") == [3]
    end

    @testset "marker file" begin
        fixture = joinpath(@__DIR__, "..", "..", "tests", "fixtures", "overlays", "markers.json")
        ov = load_overlays(fixture)
        @test ov.source == "overlay-fixture"
        @test ov.quality == "degraded"
        @test ov.sampling_rate_hz == 125.0
        @test any(n -> occursin("dicrotic notch not available", n), ov.notes)
        @test !any(m -> m.kind == "dicrotic", ov.markers)
        @test any(m -> m.kind == "systolic" && m.y == 128.0, ov.markers)
        @test any(m -> m.kind == "r_peak" && m.channel == "I" && m.y === nothing, ov.markers)
        @test ov.series[1].name == "HR"
        @test ov.series[1].t_s == [0.35, 1.23]
        @test ov.bands[1].label == "AF"
        @test ov.bands[1].kind == "af"
        mktempdir() do dir
            bad = joinpath(dir, "bad.json")
            open(bad, "w") do io
                write(io, "{\"markers\":[{\"kind\":\"r_peak\"}]}")
            end
            @test_throws ErrorException load_overlays(bad)
            open(bad, "w") do io
                write(io, "[]")
            end
            @test_throws ErrorException load_overlays(bad)
        end
    end

    @testset "overlay HTML" begin
        rec = synthetic_recording(; n=1000)
        fixture = joinpath(@__DIR__, "..", "..", "tests", "fixtures", "overlays", "markers.json")
        mktempdir() do dir
            out = joinpath(dir, "overlay.html")
            plot_recording(rec; outfile=out, overlays=load_overlays(fixture), layout=:stacked)
            html = read(out, String)
            @test occursin("function overlayMarkerTraces", html)
            @test occursin("function kindStyle", html)
            @test occursin("dicrotic notch not available: fs=125 Hz, low confidence", html)
            @test occursin("<!-- overlay-bound: I | II -->", html)
            @test occursin(" ABP ", html)
            @test occursin("\"kind\":\"r_peak\"", html)
            @test occursin("\"kind\":\"systolic\"", html)
            @test occursin("\"name\":\"HR\"", html)
            @test occursin("\"label\":\"AF\"", html)
            @test !occursin("\"kind\":\"dicrotic\"", html)
            # I and II are bound (0-based indexes). ABP is present and unbound.
            @test occursin("\"channel\":\"I\"", html)
            @test occursin("\"channels\":[0]", html)
            @test occursin("\"channel\":\"II\"", html)
            @test occursin("\"channels\":[1]", html)
            @test occursin("\"channel\":\"ABP\"", html)
            @test occursin("\"channels\":[]", html)
        end
    end
end
