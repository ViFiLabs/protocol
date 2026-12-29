The theta clock: when a termination falls due, and how pauses, dips and lifts move it.

Files:
- `MetaVifi_theta_clock_slice.spec`: whether termination falls due at the step that opens a breach or starts a new
  stretch below.
- `MetaVifi_theta_clock_slice_admitted_run.spec`: runs the stretch rule and its reach over the slice's start.
- `MetaVifi_theta_clock_slice_answers.spec`: a clock below its floor has an open record, its times kept in order.
- `MetaVifi_theta_clock_slice_fixed.spec`: the clock's breach time through pauses, dips and lifts, capped at the grace
  window.
- `MetaVifi_theta_clock_slice_fixed_dip.spec`: the clock's saved total stays in the grace window; a dip after time above
  is not due.
- `MetaVifi_theta_clock_slice_gate_from_last_step.spec`: the termination gate's release, counted from the clock's last
  step.
- `MetaVifi_theta_clock_slice_gate_two_dips_point.spec`: the termination gate over two dips, from an empty clock.
- `MetaVifi_theta_clock_slice_repause.spec`: a pause change keeps the breach time a clock has earned, whatever the new
  deadlines.
- `MetaVifi_theta_clock_slice_saved_total.spec`: a clock step never takes the saved breach total past the grace window.
