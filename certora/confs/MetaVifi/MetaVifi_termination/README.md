Run settings: a currency's end: what a declared or enforced termination takes and how its close moves the escrow.

Files:
- `mark_termination_close_claim.conf`: the escrow a declared termination keeps.
- `mark_termination_close_claim_reach_point_loop1.conf`: the clamp's reach at one declare point, loops run once.
- `mark_termination_declaration.conf`: what a declared termination does, and a raise in a pause.
- `mark_termination_declaration_assert.conf`: what a declared termination does, the asserts alone.
- `mark_termination_declaration_mark_yield.conf`: a yield mark in a pause.
- `mark_termination_declaration_no_usdc.conf`: a declared termination moves no USDC.
- `mark_termination_declaration_parked.conf`: the declared termination's parked books.
- `mark_termination_declaration_reach.conf`: a declared termination returns from the registered state.
- `mark_termination_enforce_close_report_point_loop1.conf`: an enforced termination's close at one point, loops run
  once.
- `mark_termination_enforce_close_report_reach.conf`: an enforced termination can return on the close report.
- `mark_termination_enforce_no_close.conf`: an enforced termination can leave its currency open, from one start.
- `mark_termination_enforce_take.conf`: an enforced close takes exactly the books the holders do not keep.
- `mark_termination_escalation.conf`: the yield mark's escalation into the raise.
- `mark_termination_nav_genesis_point_light.conf`: the vault's nav before and after a termination, its mark and pool
  pull answered.
- `mark_termination_nav_genesis_point_loop1.conf`: the vault's nav before and after a termination, real libraries, loops
  run once.
- `mark_termination_oracle_reads_declare_termination.conf`: the oracle read count at declareTermination alone.
- `mark_termination_oracle_reads_enforce_termination.conf`: the oracle read count at enforceTermination alone.
- `mark_termination_oracle_reads_mark_yield.conf`: the oracle read count at markYield alone.
- `mark_termination_oracle_reads_realize_for_loss.conf`: the oracle read count at realizeForLoss alone.
- `mark_termination_oracle_reads_write_down.conf`: the oracle read count at writeDown alone.
- `mark_termination_parked_fiat_open_mark_yield.conf`: the parked fiat invariant, at markYield alone.
- `mark_termination_parked_fiat_open_realize_for_loss.conf`: the parked fiat invariant, at realizeForLoss alone.
- `mark_termination_reachability_enforce_close.conf`: an enforced termination can close and take the hub.
- `termination_close_slice.conf`: the close keeps the smaller of the escrow and the claim, and the float and books.
- `termination_exercise_rate.conf`: a termination's exercise never lowers the protocol rate and lifts it within its
  bound.
- `termination_exercise_rate_registration_point.conf`: the same two rules from one start, a close right after a
  registration.
- `termination_exercise_slice.conf`: a termination's exercise pays the hub a dollar per burned redemption token.
