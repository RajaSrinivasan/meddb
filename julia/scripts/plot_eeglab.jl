using MeddbPlots

# Stacked multi-channel EEG from an EEGLAB .set (+ .fdt) with its events
args = parse_plot_args(ARGS; default_duration=10.0)
cli_export(
    "meddb-eeglab", args.input, args.output;
    start=args.start, duration=args.duration,
    pass_duration=any(==("--duration"), ARGS), extra=args.extra, layout=args.layout,
    markers=args.markers,
)
println("wrote ", abspath(args.output))
