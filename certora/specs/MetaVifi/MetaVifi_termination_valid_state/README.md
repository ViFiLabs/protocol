The core's invariants and transitions at the mark and termination calls.

Files:
- `MetaVifi_mark_termination_custody_gap_write_down_run.spec`: runs the write-down's custody gap rule.
- `MetaVifi_mark_termination_custody_raise_run.spec`: runs the USDC cover at the yield mark and the raise.
- `MetaVifi_mark_termination_doors_reach.spec`: each mark and termination external function returns from the registered
  state.
- `MetaVifi_mark_termination_ledger_bounded_mark_run.spec`: runs the ledger invariants at the mark calls, the mark's
  float bounded.
- `MetaVifi_mark_termination_state_transitions_reach.spec`: a yield mark and a loss realization each return from the
  start the final-termination rule takes.
- `MetaVifi_mark_termination_theta_clock_stretch_run.spec`: runs the theta clock's paused time at the mark calls.
- `MetaVifi_mark_termination_venue_limit_raise_stand_in_run.spec`: runs the four-venue limit at writeDown and markYield,
  the raise answered.
- `MetaVifi_mark_termination_venue_limit_run.spec`: the core lists at most four venues, at the mark and termination
  calls but the write-down and the yield mark.
- `MetaVifi_variable_transitions_mark_termination_open_doors_run.spec`: runs six transition rules at markYield or
  realizeForLoss alone.
