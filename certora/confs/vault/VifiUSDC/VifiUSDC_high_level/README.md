Run settings: what a claim, a redemption, dust clearing or a fee change leaves to every other holder.

Files:
- `claim_friction.conf`: the stayers pay exactly what the float absorbs.
- `claim_friction_admitted.conf`: a redemption paid while the float absorbs it, epochs as the vault writes them.
- `claim_friction_point.conf`: a claim paid in part from the sUSDS venue and the price of the holder who stays.
- `claim_wait_point.conf`: a claim while a venue loss is unbooked and what the other holder can claim after it.
- `epoch_order.conf`: after a request opens an epoch, a retiming can leave it eligible past the next cutoff.
- `high_level.conf`: what a redemption and dust clearing pay, and leave to every other claim.
- `high_level_claims_family.conf`: while the vault stays funded, a redemption can lower its own user's claim.
- `high_level_epoch_close_over_claim_bound.conf`: a closing epoch's rounding on the claim bound, the vault's divisions
  free.
- `high_level_epoch_remainder_point.conf`: two equal requests and the claim that closes their epoch.
- `high_level_epoch_rounding_light.conf`: every call keeps an epoch's rounding per payout, by two rounding lemmas.
- `high_level_fee_change_mark.conf`: a fee change's bills against the keeper's mark.
- `high_level_fee_change_mark_admitted.conf`: a fee change bills management only after a mark, fee clock as stamped.
- `high_level_issue_restatements.conf`: an epoch's rounding: less than one unit or one share's USDC per payout.
- `high_level_issue_restatements_bracket.conf`: an epoch's rounding per payout, mulDiv bracketed by products.
- `high_level_no_unmarked_loss.conf`: a redemption moves no other claim while no loss awaits its mark.
- `two_run_claims.conf`: the reaches of another controller's earlier claim and of a redemption run again.
- `two_run_claims_bracket.conf`: the same reaches as `two_run_claims.conf`, mulDiv bracketed by products.
- `two_run_claims_one_residual.conf`: a redemption run again from one state pays the same, the core model's draw on one
  residual.
- `two_run_claims_table.conf`: another's earlier claim and the control, one quotient per operands.
