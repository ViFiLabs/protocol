Run settings: the theta clock: when a termination falls due, and how pauses, dips and lifts move it.

Files:
- `theta_clock_slice.conf`: whether termination falls due at the step that opens a breach or starts a new stretch below.
- `theta_clock_slice_admitted.conf`: a step into a stretch below, from the slice's start.
- `theta_clock_slice_answers.conf`: an open record's stretch start, the clock's times in order, and its answer.
- `theta_clock_slice_fixed.conf`: the clock's breach time through pauses, dips and lifts.
- `theta_clock_slice_fixed_dip.conf`: the saved total within the grace window, and the dip step.
- `theta_clock_slice_gate_from_last_step.conf`: the termination gate's release counted from the clock's last step.
- `theta_clock_slice_gate_two_dips_point.conf`: from one start: the termination gate over two dips, from an empty clock.
- `theta_clock_slice_repause.conf`: a pause change keeps the breach time earned.
- `theta_clock_slice_saved_total.conf`: MV-HL-283 and MV-HL-169b, the saved breach total within the grace window.
- `theta_clock_slice_stretch_reach.conf`: the reach of a step into a stretch below that carries breach time in.
- `theta_clock_slice_stretch_reach_admitted.conf`: the reach of a step into a stretch below that carries breach time in,
  from the start.
