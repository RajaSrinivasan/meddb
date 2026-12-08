using MeddbPlots

# Generic labelled column view of a text table through meddb-csv --export.
# Pass --rate HZ for a bare CSV / TXT with no meddb JSON sidecar, OpenSignals
# header or time column.
args = parse_plot_args(ARGS; default_duration=30.0)
cli_export(
    "meddb-csv", args.input, args.output;
    start=args.start, duration=args.duration,
    pass_duration=any(==("--duration"), ARGS), extra=args.extra, layout=args.layout,
    markers=args.markers,
)
println("wrote ", abspath(args.output))
