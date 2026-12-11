using MeddbPlots

# BIOPAC AcqKnowledge view through meddb-acq --export. Channel names and units
# come from the ACQ channel headers; mixed-rate channels keep their own rates in
# the export JSON (slower channels are held on the fastest grid in the CSV and
# drawn at their native samples); event markers are overlaid. Channels above
# 2000 Hz (e.g. the 4000 Hz NeuroKit2 example) load when --duration is given.
args = parse_plot_args(ARGS; default_duration=30.0)
cli_export(
    "meddb-acq", args.input, args.output;
    start=args.start, duration=args.duration,
    pass_duration=any(==("--duration"), ARGS), extra=args.extra, layout=args.layout,
    markers=args.markers,
)
println("wrote ", abspath(args.output))
