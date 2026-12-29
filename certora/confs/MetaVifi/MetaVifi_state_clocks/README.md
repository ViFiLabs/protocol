Run settings: how a theta clock's records fit together in every reachable state.

Files:
- `valid_state_pause.conf`: the pause and defend invariants.
- `valid_state_pause_contraction.conf`: the pause and defend invariants, at a contraction.
- `valid_state_pause_expansion.conf`: the pause and defend invariants, at an expansion.
- `valid_state_pause_expansion_one_iteration.conf`: the pause and defend invariants, at an expansion, loops run once.
- `valid_state_ramp.conf`: the exposure ramp invariants.
- `valid_state_ramp_contraction.conf`: the exposure ramp invariants, at a contraction.
- `valid_state_ramp_expansion.conf`: the exposure ramp invariants, at an expansion.
- `valid_state_ramp_expansion_one_iteration.conf`: the exposure ramp invariants, at an expansion, loops run once.
- `valid_state_ramp_vault_views.conf`: the ramp invariants, the vault's views answered free, without the set-once
  setters.
- `valid_state_retired.conf`: the retired and unregistered invariants.
- `valid_state_retired_breach_record_assert.conf`: an unregistered id's breach record, the assert alone.
- `valid_state_retired_clocks_contraction.conf`: the retired and unregistered invariants, MV-VS-113 at a contraction.
- `valid_state_retired_clocks_expansion.conf`: the retired and unregistered invariants, MV-VS-113 at an expansion.
- `valid_state_retired_contraction.conf`: the retired and unregistered invariants, at a contraction.
- `valid_state_retired_expansion.conf`: the retired and unregistered invariants, at an expansion.
- `valid_state_retired_expansion_bracket.conf`: the retired invariants at an expansion, mulDiv bracketed by products.
- `valid_state_retired_expansion_one_iteration.conf`: that an expansion can keep the retired and unregistered
  invariants, loops run once.
- `valid_state_retired_vault_views.conf`: retired clock records, the vault's views answered free, without the set-once
  setters.
- `valid_state_theta.conf`: the theta clock invariants.
- `valid_state_theta_below_floor.conf`: theta, one invariant: below the floor means an open breach.
- `valid_state_theta_breach_time_contraction.conf`: the theta clock invariants, MV-VS-114 at a contraction.
- `valid_state_theta_breach_time_expansion.conf`: the theta clock invariants, MV-VS-114 at an expansion.
- `valid_state_theta_clock_stretch.conf`: the theta clock's paused time inside its open stretch.
- `valid_state_theta_clock_stretch_contraction.conf`: the theta clock's paused time at the contraction.
- `valid_state_theta_clock_stretch_expansion.conf`: the theta clock's paused time at the expansion.
- `valid_state_theta_clock_stretch_expansion_one_iteration.conf`: the theta clock's paused time at the expansion, loops
  run once.
- `valid_state_theta_contraction.conf`: the theta clock invariants, at a contraction.
- `valid_state_theta_contraction_below_floor.conf`: theta, contraction, one invariant: below the floor means an open
  breach.
- `valid_state_theta_expansion.conf`: the theta clock invariants, at an expansion.
- `valid_state_theta_expansion_below_floor.conf`: theta, expansion, one invariant: below the floor means an open breach.
- `valid_state_theta_expansion_one_iteration.conf`: the theta clock invariants, at an expansion, loops run once.
- `valid_state_theta_expansion_one_iteration_below_floor.conf`: theta, expansion once, one invariant: below the floor
  means an open breach.
- `valid_state_theta_paused_time_assert.conf`: no paused time without a breach record, the assert alone.
- `valid_state_theta_vault_views.conf`: the theta clock's breach time within its record's age, the vault's views
  answered free.
