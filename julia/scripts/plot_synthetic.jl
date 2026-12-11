using MeddbPlots

# plot_synthetic.jl [OUTPUT.html] [N] [--markers FILE]
let
    outfile = "synthetic.html"
    n = 80_000
    markers = ""
    positional = String[]
    i = 1
    while i <= length(ARGS)
        if ARGS[i] == "--markers"
            i + 1 <= length(ARGS) || error("--markers needs a value")
            markers = ARGS[i + 1]
            i += 2
        elseif startswith(ARGS[i], "-")
            error("unknown argument $(ARGS[i])")
        else
            push!(positional, ARGS[i])
            i += 1
        end
    end
    length(positional) >= 1 && (outfile = positional[1])
    length(positional) >= 2 && (n = parse(Int, positional[2]))
    length(positional) > 2 && error("usage: plot_synthetic.jl [OUTPUT.html] [N] [--markers FILE]")
    rec = synthetic_recording(; n)
    if isempty(markers)
        plot_recording(rec; outfile)
    else
        plot_recording(rec; outfile, overlays=load_overlays(markers))
    end
    println("wrote ", abspath(outfile))
end
