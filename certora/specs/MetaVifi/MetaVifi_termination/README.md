A currency's end: what a declared or enforced termination takes and how its close moves the escrow.

Files:
- `MetaVifi_mark_termination_close_claim.spec`: a declared termination leaves the escrow at most the holders' claim, the
  pool's removal running as written.
- `MetaVifi_mark_termination_close_claim_parts.spec`: the close's escrow bound in two parts: the clamp at the holders'
  claim, and the claim's rounding.
- `MetaVifi_mark_termination_close_claim_reach_point.spec`: from one starting point, a declared termination reaches the
  clamp at the holders' claim.
- `MetaVifi_mark_termination_declaration.spec`: what a termination takes and leaves, and that a mark or a raise
  completes in a pause.
- `MetaVifi_mark_termination_declaration_mark_yield_run.spec`: runs a yield mark in a pause, on the paths that raise
  nothing.
- `MetaVifi_mark_termination_declaration_reach.spec`: a declared termination returns from the registered state.
- `MetaVifi_mark_termination_enforce_close_report_point.spec`: an enforced termination's close report, at one point.
- `MetaVifi_mark_termination_enforce_close_report_reach.spec`: an enforced termination can return with or without the
  clock's close report.
- `MetaVifi_mark_termination_enforce_no_close_run.spec`: runs the one without the close report, from one start.
- `MetaVifi_mark_termination_escalation.spec`: a yield mark that finds a loss its ledgers cannot absorb can escalate
  into the raise.
- `MetaVifi_mark_termination_ledger_open_doors_run.spec`: two of the float and RT placement invariants, one mark
  function per run.
- `MetaVifi_mark_termination_nav_genesis_point.spec`: the vault's nav around a termination declared the day a currency
  is registered.
- `MetaVifi_mark_termination_nav_genesis_point_light_run.spec`: runs the nav rules at a termination, the close's venue
  mark and pool pull answered.
- `MetaVifi_mark_termination_parked_fiat_open_doors_run.spec`: runs the parked fiat invariant, one mark function per
  run.
- `MetaVifi_mark_termination_run.spec`: the core's invariants at the mark calls; the USDC cover runs only at
  setOtcPrices.
- `MetaVifi_termination_close_slice.spec`: what a termination's close keeps: the smaller of the escrow and the claim,
  and the float and books' sum.
- `MetaVifi_termination_exercise_rate.spec`: a termination's exercise and the protocol rate.
- `MetaVifi_termination_exercise_rate_registration_point_run.spec`: runs its two rules from one start, a close right
  after a registration.
- `MetaVifi_termination_exercise_slice.spec`: the exercise pays the hub one escrow dollar per RT burned, rounded down.
