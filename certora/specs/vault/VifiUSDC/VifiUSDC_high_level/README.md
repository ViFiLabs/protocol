What a claim, a redemption, dust clearing or a fee change leaves to every other holder.

Files:
- `VifiUSDC_claim_friction.spec`: what a claim costs the holders who stay: the venue loss spare cash covers, two units a
  pull.
- `VifiUSDC_claim_friction_admitted_run.spec`: runs the friction redemption reach over the vault's start as the code
  leaves it.
- `VifiUSDC_claim_friction_point.spec`: what a claim paid from a venue costs the holder who stays, from one start.
- `VifiUSDC_claim_wait_point.spec`: one claim while a venue loss is not booked yet, from one real start.
- `VifiUSDC_epoch_order.spec`: after a request opens an epoch, a retiming can leave it eligible past the next cutoff.
- `VifiUSDC_high_level.spec`: what a redemption and dust clearing pay, and leave to every other claim.
- `VifiUSDC_high_level_epoch_close_over_claim_bound.spec`: the vault's epoch close over the bound of what claims leave
  behind.
- `VifiUSDC_high_level_epoch_remainder_point.spec`: what the last claim of an epoch leaves undelivered, from one real
  start.
- `VifiUSDC_high_level_epoch_rounding_light.spec`: every call keeps an epoch's rounding under one unit per payout, by
  two rounding lemmas.
- `VifiUSDC_high_level_fee_change_mark.spec`: a fee change bills elapsed fees only after the keeper's mark.
- `VifiUSDC_high_level_fee_change_mark_admitted_run.spec`: runs the fee change rule's management fee, the fee clock as
  the vault stamps it.
- `VifiUSDC_high_level_issue_restatements.spec`: the rounding a closed epoch leaves behind.
- `VifiUSDC_high_level_issue_restatements_bracket_run.spec`: runs the epoch close restatements, mulDiv bracketed by
  products.
- `VifiUSDC_high_level_no_unmarked_loss.spec`: a redemption moves no other claim while no loss awaits its mark.
- `VifiUSDC_two_run_claims.spec`: while idle USDC covers them, claims pay the same after another user's claim as without
  it.
- `VifiUSDC_two_run_claims_bracket_run.spec`: runs the two-run claims, mulDiv bracketed by products.
- `VifiUSDC_two_run_claims_one_residual_run.spec`: runs the two-run claims, the draw reading one residual per state.
- `VifiUSDC_two_run_claims_table_run.spec`: runs the two-run claims, one residual per draw and mulDiv bracketed.
