using MeddbPlots

# FIF (Neuromag / MNE) raw view through meddb-fif --export: an interactive
# stacked view that starts with the EEG (and EOG/ECG/EMG/misc) channels shown.
# MEG (grad, mag) and stim channels are in the page but switched off when the
# file has EEG; the type buttons (eeg, grad, mag, stim, ...) or the channel
# checkboxes turn them on, and the stack closes up around hidden channels.
# Values are in uV, fT and fT/cm; stim events and MNE annotations are overlaid.
# The default window is 5 s because a 376-channel Neuromag file embeds every
# channel; pass --duration for more.
args = parse_plot_args(ARGS; default_duration=5.0)
cli_export(
    "meddb-fif", args.input, args.output;
    start=args.start, duration=args.duration, extra=args.extra, layout=args.layout,
    markers=args.markers,
)
println("wrote ", abspath(args.output))
