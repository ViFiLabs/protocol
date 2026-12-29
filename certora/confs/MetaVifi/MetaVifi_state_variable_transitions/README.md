Run settings: which calls may move each of the core's books, and in which direction.

Files:
- `state_variable_transitions_hub_push_cap_share.conf`: a hub push against the defend cap's share of it, any redemption
  supply.
- `state_variable_transitions_hub_push_cap_share_light.conf`: a hub push against the defend cap's share, refusal reads
  free, any start.
- `state_variable_transitions_issue_restatements.conf`: a hub push against the defend cap's share of it, no redemption
  supply.
- `variable_transitions.conf`: who may move each variable, in the core's scene, without the set-once setters.
- `variable_transitions_claim_caller.conf`: a fiat claim burns from and pays only its caller.
- `variable_transitions_contraction_top_up_venue_loss.conf`: MV-HL-195b, a contraction's top-up takes at most the loss
  past the float.
- `variable_transitions_fee_books.conf`: the fee books rise only in a swap.
- `variable_transitions_fiat_claim.conf`: a fiat claim's exact effects.
- `variable_transitions_fiat_claim_books.conf`: a fiat or rent claim lowers its own book by exactly what it pays.
- `variable_transitions_fiat_claim_books_venue_loss.conf`: MV-HL-113a, a rent claim takes at most the venue loss past
  the float.
- `variable_transitions_fiat_claim_cut_point.conf`: from one start: a fiat claim on a closed currency whose escrow a
  loss cut.
- `variable_transitions_fiat_claim_order.conf`: two fiat claims from one state in either order.
- `variable_transitions_fiat_claim_raise_cut.conf`: what a fiat claim settles and pays once a raise cut the escrow.
- `variable_transitions_governance_frame.conf`: the governance's frame, every function but the swaps.
- `variable_transitions_hook_calls.conf`: no function calls a hook mutator but the registered ssAMM hook's.
- `variable_transitions_hook_calls_contraction.conf`: hook mutator calls, at a contraction.
- `variable_transitions_hook_calls_expansion.conf`: hook mutator calls, at an expansion.
- `variable_transitions_hub_push_spent_cap_point.conf`: one hub push after the Allocator spent its whole defend cap,
  from one real start.
- `variable_transitions_legs.conf`: the legs' mint and burn targets outside the swaps.
- `variable_transitions_oracle_reads_expansion_witness.conf`: that an expansion asks whether the rate is stale.
- `variable_transitions_oracle_reads_mint.conf`: an expansion's mint, the desk off, never asks whether the rate is
  stale, from any start; the emptiness check is off here, the next file runs it.
- `variable_transitions_oracle_reads_mint_rate_rise.conf`: the same mint from one start just after a rate rise.
- `variable_transitions_oracle_reads_mint_rate_rise_light.conf`: that mint again at a purchase of 1,000 USDC, the code
  it does not reach cut.
- `variable_transitions_oracle_reads_vault_views.conf`: which calls read the oracle, the vault's views free, without
  pricing and set-once functions.
- `variable_transitions_parked_fiat.conf`: a terminated currency's parked fiat moves only by a sweep.
- `variable_transitions_parked_fiat_sweep_reach.conf`: a sweep can raise a terminated currency's parked fiat.
- `variable_transitions_parked_fiat_vault_views.conf`: parked fiat by a sweep only, the vault's views answered free, the
  setters out.
- `variable_transitions_post_close_sweep.conf`: a sweep after the close lowers the escrow of the FT it parks.
- `variable_transitions_post_close_sweep_admitted.conf`: a sweep after the close lowers the escrow of the FT it parks,
  pool as kept.
- `variable_transitions_post_close_sweep_point.conf`: a sweep after the close lowers the escrow of the FT it parks, one
  start.
- `variable_transitions_raise_cut.conf`: the escrow and the rent with the part a raise cut.
- `variable_transitions_raise_cut_claim_fiat.conf`: MV-VT-15a, the escrow with the part a raise cut, at claimFiat
  alone.
- `variable_transitions_raise_cut_rent_claim_point.conf`: the escrow with the part a raise cut, at a rent claim, one
  start after a loss.
- `variable_transitions_ramp_assert.conf`: the exposure ramp, the assert alone.
- `variable_transitions_ramp_frame_contraction.conf`: the exposure ramp's frame, at a contraction.
- `variable_transitions_ramp_frame_expansion.conf`: the exposure ramp's frame, at an expansion.
- `variable_transitions_seed_and_venue_deposit.conf`: the set-once wiring and the exposure ramp at the Issuer's seed and
  at a venue deposit, each from one real start.
- `variable_transitions_termination_frame_contraction.conf`: the termination flag's and locked rate's frame, at a
  contraction.
- `variable_transitions_vault_views.conf`: who may move each variable, the vault's views answered free, without the
  set-once setters.
- `variable_transitions_vault_views_venue_loss.conf`: MV-VT-08a, the vault's views answered free.
- `variable_transitions_venue_loss.conf`: MV-VT-08a, a live fee book falls outside the mark by at most the venue loss.
- `variable_transitions_wiring_frame_contraction.conf`: the wiring's and the governance's frame, at a contraction.
- `variable_transitions_wiring_frame_expansion.conf`: the wiring's and the governance's frame, at an expansion.
