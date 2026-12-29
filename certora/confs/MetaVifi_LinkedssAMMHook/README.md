Run settings: the core run together with the real ssAMM hook, where the Guarantors deposit, exit, claim rent and swap.

Folders:
- `MetaVifi_LinkedssAMMHook_valid_state/`: run settings: the invariants of the core run together with the ssAMM hook.

Files:
- `properties.conf`: the scene's rules at every function but the two swaps.
- `properties_beta_book_rent_claim.conf`: unless a loss is booked, only a rent claim lowers the Beta book.
- `properties_contraction.conf`: five of the scene's rules at a contraction.
- `properties_contraction_beta_book_rent_claim.conf`: at a contraction: unless a loss is booked, only a rent claim
  lowers the Beta book.
- `properties_contraction_rent_book_with_cut.conf`: at a contraction: only a rent claim lowers the rent book,
  written-off part included.
- `properties_contraction_size_limits.conf`: four of the scene's rules at a contraction, with higher prover size limits.
- `properties_exit_request_accepted.conf`: a Guarantor's exit request the core lets through.
- `properties_expansion.conf`: six of the scene's rules at an expansion.
- `properties_expansion_beta_book_rent_claim.conf`: at an expansion: unless a loss is booked, only a rent claim
  lowers the Beta book.
- `properties_expansion_no_live_share_fee.conf`: at an expansion: no live share, the whole fee can go to the vault.
- `properties_expansion_rent_book_with_cut.conf`: at an expansion: only a rent claim lowers the rent book, written-off
  part included.
- `properties_guarantor_exit_paused.conf`: the Guarantor exits going through under a pause, and their refusals.
- `properties_payout_sweep_swap_fee_split.conf`: payout reports, sweep, stable swap, fee split.
- `properties_refused_leg.conf`: a payout's minima when a token refuses a leg.
- `properties_refused_leg_payout.conf`: the same two rules, seven days after the Issuer's exit request.
- `properties_registered_pool.conf`: theta and the exit request's caller, from NGN's registered pool.
- `properties_rent_after_loss.conf`: a Guarantor's rent claim on a closed currency, after a venue's loss cut the rent.
- `properties_rent_book_with_cut.conf`: every function but the two swaps: only a rent claim lowers the rent book,
  written-off part included.
- `properties_rent_claim_payee.conf`: the rent claim's payee, pool and venues as the code leaves them.
- `properties_rent_forfeit.conf`: a rent claim's pay against the rent it clears.
- `properties_rent_movers_with_cut.conf`: every function but the two swaps: only a rent claim moves the rent,
  written-off part included.
- `properties_rent_pro_rata.conf`: a rent claim pays its capped rent pro rata to the rent book.
- `properties_second_guarantor_closure.conf`: other holders' shares at a second Guarantor's claim on a closed currency.
- `properties_second_guarantor_deposit.conf`: other holders' shares at a second Guarantor's deposit.
- `properties_second_guarantor_payout.conf`: other holders' shares at a second Guarantor's payout.
- `properties_swap_refusal.conf`: the hook's answer to a swap on a terminated currency.
- `properties_swap_refusal_admitted.conf`: the hook's answer to a swap on a terminated currency, pool as opened.
- `properties_swap_refusal_closed_pool.conf`: the hook's answer to one sale of fiat tokens, on a closed currency's pool.
- `properties_theta_floor.conf`: a theta floor set in the core's band and read by the clock at once.
- `properties_wide_rules.conf`: the Guarantors' rent and other holders' shares, at every call but the swaps.
- `valid_state.conf`: the scene's invariants at every function but the two swaps.
- `valid_state_contraction.conf`: the scene's invariants at a contraction.
- `valid_state_expansion.conf`: the scene's invariants at an expansion.
- `valid_state_rent_funding.conf`: the rent claims within the Beta book, every function but the two swaps.
- `valid_state_rent_funding_expansion.conf`: the rent claims within the Beta book, at an expansion.
- `valid_state_rent_funding_with_cut.conf`: rent claims within the rent book, written-off part counted, except at swaps,
  addLiquidity and claimRent.
- `valid_state_rent_funding_with_cut_add_liquidity.conf`: the rent claims within the rent book, its written-off part
  counted in, addLiquidity alone.
- `valid_state_rent_funding_with_cut_claim_rent.conf`: the rent claims within the rent book, its written-off part
  counted in, claimRent alone.
- `valid_state_rent_funding_with_cut_expansion.conf`: the rent claims within the rent book, its written-off part counted
  in, at an expansion.
- `variable_transitions.conf`: the rent the Guarantors can claim against the rent book, every function but the two
  swaps.
- `variable_transitions_rent_with_cut.conf`: claimable rent against the rent book, except at swaps, addLiquidity and
  claimRent.
- `variable_transitions_rent_with_cut_add_liquidity.conf`: claimable rent against the rent book, its written-off part
  counted, at addLiquidity.
- `variable_transitions_rent_with_cut_claim_rent.conf`: claimable rent against the rent book, its written-off part
  counted, at claimRent.
