Run settings: the core's invariants and transitions with two currencies registered, stated for each of the two.

Files:
- `currency_pair_payer_doors_claims_venue_loss_one_step_payout.conf`: MV-VT-25b and MV-VT-26b, the venue payout in one
  step and mulDiv bracketed, loop bound 2.
- `currency_pair_payer_doors_fiat_claim_venue_loss.conf`: MV-VT-25b, a fiat claim takes past its payout at most the loss
  past the float.
- `currency_pair_payer_doors_rent_claim_venue_loss.conf`: MV-VT-26b, a rent claim takes at most the venue loss past the
  float.
- `currency_pair_pull_from_hub.conf`: a pull lowers its own currency's hub by the amount and leaves another's.
- `currency_pair_swap_doors_other_id_contraction_venue_loss.conf`: MV-VT-24b, a contraction for one id takes from the
  other at most the venue loss.
- `currency_pair_swap_doors_other_id_contraction_venue_loss_free_desk.conf`: MV-VT-24b at a contraction, the desk
  answered free, mulDiv bracketed.
- `currency_pair_swap_doors_other_id_expansion_venue_loss.conf`: MV-VT-24b, an expansion for one id takes from the other
  at most the venue loss.
- `currency_pair_swap_doors_other_id_expansion_venue_loss_free_desk.conf`: MV-VT-24b at an expansion, the desk answered
  free and mulDiv bracketed, loop bound 2.
- `currency_pair_swap_doors_other_id_venue_loss.conf`: MV-VT-24b, a swap for one id takes from the other at most the
  loss past the float.
- `currency_pair_valid_state_ledger.conf`: the ledger invariants.
- `currency_pair_valid_state_ledger_contraction.conf`: the ledger invariants, at a contraction.
- `currency_pair_valid_state_ledger_custody_add_liquidity.conf`: the custody slack at addLiquidity alone.
- `currency_pair_valid_state_ledger_custody_claim_fiat.conf`: the custody slack at claimFiat alone.
- `currency_pair_valid_state_ledger_custody_claim_rent.conf`: the custody slack at claimRent alone.
- `currency_pair_valid_state_ledger_custody_collect_manager_fee.conf`: the custody slack at collectManagerFee alone.
- `currency_pair_valid_state_ledger_custody_contraction.conf`: the custody slack at the contraction alone.
- `currency_pair_valid_state_ledger_custody_delist_adapter.conf`: the custody slack at delistAdapter alone.
- `currency_pair_valid_state_ledger_custody_draw_float.conf`: the custody slack at drawFloat alone.
- `currency_pair_valid_state_ledger_custody_others.conf`: the custody slack at every other function.
- `currency_pair_valid_state_ledger_expansion.conf`: the ledger invariants, at an expansion.
- `currency_pair_valid_state_ledger_expansion_bracket.conf`: the ledger invariants at an expansion, mulDiv bracketed by
  products.
- `currency_pair_valid_state_ledger_open_claim_fiat.conf`: the redemption supply, at claimFiat alone.
- `currency_pair_valid_state_ledger_open_claim_rent.conf`: the redemption supply, at claimRent alone.
- `currency_pair_valid_state_ledger_open_collect_manager_fee.conf`: the pool's redemption position, at collectManagerFee
  alone.
- `currency_pair_valid_state_ledger_open_list_adapter.conf`: the redemption holders, at listAdapter alone.
- `currency_pair_valid_state_ledger_open_set_theta_min.conf`: the redemption holders, at setThetaMin alone.
- `currency_pair_valid_state_ledger_pull_from_hub.conf`: the reserved float and the USDC cover at pullFromHub, its code
  run.
- `currency_pair_valid_state_ledger_push_to_hub.conf`: the reserved float and the USDC cover at pushToHub, its code run.
- `currency_pair_valid_state_ledger_vault_views.conf`: the ledger invariants, the vault's views answered free, without
  the set-once setters.
- `currency_pair_variable_transitions_other_id.conf`: a call for one currency leaves the other's books.
- `currency_pair_variable_transitions_other_id_airlock.conf`: an airlock or depth function for one currency leaves the
  other's books.
- `currency_pair_variable_transitions_other_id_claims_venue_loss_one_step_payout.conf`: MV-VT-20d at the two claims, the
  venue payout in one step, loop bound 2.
- `currency_pair_variable_transitions_other_id_depth_venue_loss.conf`: MV-VT-20d at the two depth functions, loop bound
  2.
- `currency_pair_variable_transitions_other_id_governance.conf`: a governance or clock call for one currency leaves the
  other's books.
- `currency_pair_variable_transitions_other_id_governance_venue_loss.conf`: MV-VT-20d at the five governance and clock
  functions, loop bound 2.
- `currency_pair_variable_transitions_other_id_guarantor.conf`: a claim or Guarantor call for one currency leaves the
  other's books.
- `currency_pair_variable_transitions_other_id_guarantor_pool_venue_loss.conf`: MV-VT-20d at the five Guarantor
  functions that claim no USDC, loop bound 2.
- `currency_pair_variable_transitions_other_id_guarantor_venue_loss.conf`: MV-VT-20e, a claim or Guarantor call takes
  from the other at most the venue loss.
- `currency_pair_variable_transitions_other_id_hub_venue_loss.conf`: MV-VT-20d at the four hub and headroom functions,
  loop bound 2.
- `currency_pair_variable_transitions_other_id_venue_loss.conf`: MV-VT-20d, a call for one id takes from the other at
  most the loss past the float.
