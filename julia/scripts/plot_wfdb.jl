using MeddbPlots

args = parse_plot_args(ARGS; default_duration=30.0)
cli_export("meddb-wfdb", args.input, args.output; start=args.start, duration=args.duration, extra=args.extra, layout=args.layout, markers=args.markers)
println("wrote ", abspath(args.output))
