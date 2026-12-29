Run settings: the core's invariants and transitions at the mark and termination calls.

Files:
- `mark_termination_custody_gap_write_down.conf`: MV-VS-02b at the write-down.
- `mark_termination_doors_reach.conf`: each mark and termination function returns from a registered state.
- `mark_termination_state_transitions.conf`: a terminated currency stays terminated and keeps its locked claim rate, at
  the mark calls.
- `mark_termination_state_transitions_assert.conf`: a terminated currency stays terminated and keeps its locked claim
  rate, at the mark calls, asserts alone.
- `mark_termination_state_transitions_reach.conf`: a mark call returns from the final-termination rule's start.
- `mark_termination_valid_state_ledger.conf`: the ledger invariants.
- `mark_termination_valid_state_ledger_assert.conf`: the ledger invariants, headroom and parked fiat, the asserts alone.
- `mark_termination_valid_state_ledger_bounded_mark.conf`: the ledger invariants, the mark's float bounded.
- `mark_termination_valid_state_ledger_custody_declare_termination.conf`: the custody slack at declareTermination alone.
- `mark_termination_valid_state_ledger_custody_enforce_termination.conf`: the custody slack at enforceTermination alone.
- `mark_termination_valid_state_ledger_custody_mark_yield.conf`: the custody slack at markYield alone.
- `mark_termination_valid_state_ledger_custody_realize_for_loss.conf`: the custody slack at realizeForLoss alone.
- `mark_termination_valid_state_ledger_custody_set_otc_prices.conf`: the custody slack at setOtcPrices alone.
- `mark_termination_valid_state_ledger_open_declare_termination.conf`: the redemption holders, at declareTermination
  alone.
- `mark_termination_valid_state_ledger_open_mark_yield.conf`: the ledger invariants, at markYield alone.
- `mark_termination_valid_state_ledger_open_realize_for_loss.conf`: the ledger invariants, at realizeForLoss alone.
- `mark_termination_valid_state_pause.conf`: the pause and defend invariants.
- `mark_termination_valid_state_pause_assert.conf`: the pause and defend invariants but the cosign stamp, the asserts
  alone.
- `mark_termination_valid_state_pause_cosign_assert.conf`: the pause and defend invariants, the cosign stamp, the assert
  alone.
- `mark_termination_valid_state_ramp.conf`: the exposure ramp invariants.
- `mark_termination_valid_state_ramp_assert.conf`: four of the exposure ramp invariants, the asserts alone.
- `mark_termination_valid_state_registry.conf`: the registry and settings invariants.
- `mark_termination_valid_state_registry_assert.conf`: the registry invariants, the listed currency's registration, the
  assert alone.
- `mark_termination_valid_state_registry_par_theta_floor.conf`: max rate at least par, at the mark and termination
  calls.
- `mark_termination_valid_state_retired.conf`: the retired and unregistered invariants.
- `mark_termination_valid_state_termination.conf`: the termination invariants.
- `mark_termination_valid_state_termination_at_declare.conf`: the termination invariants, the declareTermination
  function alone.
- `mark_termination_valid_state_theta.conf`: the theta clock invariants.
- `mark_termination_valid_state_theta_below_floor.conf`: theta, mark/termination, one invariant: below the floor means
  an open breach.
- `mark_termination_valid_state_theta_clock_stretch.conf`: the theta clock's paused time inside its open stretch.
- `mark_termination_valid_state_venue_limit.conf`: at most four venues at the mark and termination calls but writeDown
  and markYield.
- `mark_termination_valid_state_venue_limit_raise_stand_in.conf`: at most four venues at writeDown and markYield, the
  raise answered without its code.
- `mark_termination_valid_state_venues.conf`: the venues invariants.
- `mark_termination_variable_transitions.conf`: nine transition rules at the mark and termination calls.
- `mark_termination_variable_transitions_open_mark_yield.conf`: six transition rules at markYield alone.
- `mark_termination_variable_transitions_open_realize_for_loss.conf`: six transition rules at realizeForLoss alone.
- `mark_termination_variable_transitions_raise_cut.conf`: the escrow and the rent with the part a raise cut.
- `mark_termination_variable_transitions_venue_loss_others.conf`: MV-VT-08a at every call but the mark and the
  write-down.
- `mark_termination_variable_transitions_venue_loss_write_down.conf`: MV-VT-08a at the write-down alone, loop bound 2.
