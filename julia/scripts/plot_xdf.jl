using MeddbPlots

# Multi-stream view of an XDF (Lab Streaming Layer) file through meddb-xdf --export.
# Numeric streams share one time axis (clock offsets applied, each stream at its
# nominal rate); channels are labelled "<stream>/<channel>"; string and irregular
# streams are drawn as event markers.
args = parse_plot_args(ARGS; default_duration=30.0)
cli_export(
    "meddb-xdf", args.input, args.output;
    start=args.start, duration=args.duration,
    pass_duration=any(==("--duration"), ARGS), extra=args.extra, layout=args.layout,
    markers=args.markers,
)
println("wrote ", abspath(args.output))
