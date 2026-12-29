Which calls may move each of the core's books, and in which direction.

Files:
- `MetaVifi_state_variable_transitions_hub_push_cap_share_light_run.spec`: runs a hub push against the defend cap's
  share, its refusals' reads free.
- `MetaVifi_state_variable_transitions_issue_restatements.spec`: the defend allowance across a push into the hub.
- `MetaVifi_variable_transitions.spec`: what may move a currency's books, supplies and the core's USDC.
- `MetaVifi_variable_transitions_baseline_run.spec`: runs the transition rules in the core's scene, without the set-once
  setters.
- `MetaVifi_variable_transitions_baseline_vault_views_run.spec`: runs thirteen transition rules, the vault's views
  answered free.
- `MetaVifi_variable_transitions_contraction_top_up_venue_loss_restatements.spec`: a contraction's venue top-up, with
  the loss a venue may take on a payout.
- `MetaVifi_variable_transitions_fiat_claim.spec`: what a fiat claim burns and keeps.
- `MetaVifi_variable_transitions_fiat_claim_books.spec`: a fiat or rent claim lowers its book by what it pays.
- `MetaVifi_variable_transitions_fiat_claim_books_venue_loss_restatements.spec`: a rent claim and the other books, with
  the loss a venue may take on a payout.
- `MetaVifi_variable_transitions_fiat_claim_cut_point.spec`: one fiat claim after a loss cut the escrow. No stored value
  dates the registration, so in the example it can lie a week before the claim. The claim reads the time only against
  two pauses, both 0, so every later second pays the same.
- `MetaVifi_variable_transitions_fiat_claim_order.spec`: two fiat claims from one state pay each claimant the same in
  either order, up to one unit.
- `MetaVifi_variable_transitions_fiat_claim_raise_cut.spec`: what a fiat claim settles and pays once a raise cut the
  escrow.
- `MetaVifi_variable_transitions_hook_calls.spec`: hook mutators are called only on the registered ssAMM hook, without
  the set-once setters.
- `MetaVifi_variable_transitions_hub_push_spent_cap_point.spec`: a hub push after the Allocator spent its whole defend
  cap.
- `MetaVifi_variable_transitions_legs_run.spec`: who the token legs mint to and burn from, and the fee books.
- `MetaVifi_variable_transitions_mark_termination_run.spec`: runs nine transition rules at the mark calls.
- `MetaVifi_variable_transitions_oracle_reads.spec`: in the core, only swaps and price posts ask whether the oracle's
  rate is stale; an expansion can.
- `MetaVifi_variable_transitions_oracle_reads_mark_termination_run.spec`: runs the oracle read count at the mark calls.
- `MetaVifi_variable_transitions_oracle_reads_mint.spec`: with the desk off an expansion never asks it, so staleness
  alone never sets the funding rate to one.
- `MetaVifi_variable_transitions_oracle_reads_mint_rate_rise_light_run.spec`: runs that mint at a purchase of 1,000
  USDC, the code it does not reach cut.
- `MetaVifi_variable_transitions_oracle_reads_mint_rate_rise_run.spec`: runs the same mint from one start just after a
  rate rise.
- `MetaVifi_variable_transitions_oracle_reads_vault_views_run.spec`: runs the oracle read count, the vault's views free.
- `MetaVifi_variable_transitions_parked_fiat_vault_views_run.spec`: runs the parked fiat sweep rule, the vault's views
  free.
- `MetaVifi_variable_transitions_post_close_sweep.spec`: whether a sweep after the close lowers the escrow held for the
  FT it parks.
- `MetaVifi_variable_transitions_post_close_sweep_admitted_run.spec`: runs the sweep after a close, from a start as the
  core's code leaves it.
- `MetaVifi_variable_transitions_post_close_sweep_point_run.spec`: runs the sweep after a close at one worked start.
- `MetaVifi_variable_transitions_raise_cut.spec`: the escrow and rent rules with the part a raise cut counted in.
- `MetaVifi_variable_transitions_raise_cut_baseline_run.spec`: runs the escrow and rent rules, a raise's write-off
  counted in, in the core's scene.
- `MetaVifi_variable_transitions_raise_cut_mark_termination_run.spec`: runs the escrow and rent rules, a raise's
  write-off counted in, at the mark calls.
- `MetaVifi_variable_transitions_raise_cut_rent_claim_point_run.spec`: runs the escrow rule at a rent claim, from one
  start after a loss.
- `MetaVifi_variable_transitions_ramp_frame.spec`: no swap moves the exposure ramp fixed at construction, one swap per
  run.
- `MetaVifi_variable_transitions_seed_and_venue_deposit_run.spec`: runs the set-once wiring and the exposure ramp at the
  Issuer's seed and at a venue deposit.
- `MetaVifi_variable_transitions_termination_frame.spec`: no contraction moves the termination flag or the locked claim
  rate.
- `MetaVifi_variable_transitions_venue_loss_baseline_run.spec`: runs MV-VT-08a on the baseline setup.
- `MetaVifi_variable_transitions_venue_loss_baseline_vault_views_run.spec`: runs MV-VT-08a, vault views free.
- `MetaVifi_variable_transitions_venue_loss_mark_termination_run.spec`: runs MV-VT-08a at the mark calls.
- `MetaVifi_variable_transitions_venue_loss_restatements.spec`: the live fee book rule with the venue loss on a payout.
- `MetaVifi_variable_transitions_wiring_frame.spec`: no swap moves the vault, factory or keeper, and no call the
  governance address.
