# The theta clock

A currency's theta clock counts time below its floor and says when termination is due. These rules state
when it falls due, how pauses, dips and lifts move the breach time, and that the saved total stays within
the grace window.

- `MetaVifi_theta_clock_slice.spec`: whether termination falls due at the step that opens a breach or starts a new stretch below.
- `MetaVifi_theta_clock_slice_gate_from_last_step.spec`: the same gate released one grace window after the clock's last step.
- `MetaVifi_theta_clock_slice_answers.spec`: a clock below its floor has an open record, its times kept in order.
- `MetaVifi_theta_clock_slice_fixed.spec`: the fixed clock's breach time through pauses, dips and lifts, capped at the grace window.
- `MetaVifi_theta_clock_slice_fixed_dip.spec`: the fixed clock's saved total stays in the grace window; a dip after time above is not due.
- `MetaVifi_theta_clock_slice_repause.spec`: a pause change keeps the breach time a clock has earned, whatever the new deadlines.
- `MetaVifi_theta_clock_slice_saved_total.spec`: a clock step never takes the saved breach total past the grace window.
