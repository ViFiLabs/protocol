The starting points and helpers of the rules that follow one vault call end to end.

Files:
- `VifiUSDC_claim_friction_point_definitions.spec`: a vault that owes its larger holder a redemption, with 9,960 of its
  200,000 USDC in its second venue, sUSDS.
- `VifiUSDC_claim_wait_point_definitions.spec`: a priced epoch funded in part, two holders with a claim each.
- `VifiUSDC_epoch_close_over_claim_bound_definitions.spec`: what the epoch close's light rule takes from the claim
  bound, and its free quotient.
- `VifiUSDC_epoch_payout_rounding_facts_definitions.spec`: the bound on an epoch's rounding per payout, and what one
  payout does to it.
- `VifiUSDC_epoch_remainder_point_definitions.spec`: a new vault whose two holders deposited 1,000.10 USDC each and
  queued every share.
- `VifiUSDC_high_level_erc7575_interface_definitions.spec`: the interface ids the vault is asked about.
- `VifiUSDC_high_level_exit_fee_queued_definitions.spec`: the queued exit-fee rules' hook point for the env of each call
  after the first.
- `VifiUSDC_high_level_fee_before_capital_definitions.spec`: the fee clock as it stood when a call's USDC reached the
  core.
- `VifiUSDC_high_level_fee_clock_definitions.spec`: the two functions that bring capital into the vault, for the fee
  clock's rule.
- `VifiUSDC_high_level_mark_first_definitions.spec`: the three functions that price: a deposit, a mint and an epoch's
  pricing.
- `VifiUSDC_high_level_marked_price_mint_fee_up_definitions.spec`: the gross a mint costs with the entry fee rounded up.
- `VifiUSDC_high_level_marked_price_mint_parts_definitions.spec`: the mint price parts' records and formula.
- `VifiUSDC_high_level_new_money_definitions.spec`: the holders' book and the amount as a call's USDC reaches the core.
- `VifiUSDC_high_level_preview_pending_gain_definitions.spec`: the previews' scene: one listed venue and the gain that
  waits for the next mark.
- `VifiUSDC_high_level_strike_price_definitions.spec`: the holders' book as the call's first reservation or fee booking
  sees it.
