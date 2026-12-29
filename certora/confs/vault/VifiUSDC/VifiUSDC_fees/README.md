Run settings: the vault's entry, exit, time and performance fees: when each is charged and at which price.

Files:
- `fee_change_marked.conf`: a fee change's own fees, billed on the book its mark leaves, within the depth fee floor.
- `high_level_exit_fee_queued_ceil.conf`: an exit-fee change leaves queued shares at their request's fee, rounded up.
- `high_level_exit_fee_queued_ceil_admitted.conf`: a queued request keeps its exit fee through a change, rounded up,
  clocks as the vault writes them.
- `high_level_fee_before_capital.conf`: a deposit or a mint bills the interval before its USDC reaches the core.
- `high_level_fee_clock.conf`: a deposit or a mint restarts the fee clock.
- `high_level_fee_floor_faces.conf`: a deposit's and a mint's entry fee and a strike's exit fee are at least their bps.
- `high_level_marked_price_deposit_fee_up_bracket.conf`: a deposit's price at the marked book, the fee rounded up,
  mulDiv bracketed.
- `high_level_mint_price_kept_fee_up.conf`: a mint's exact charge keeps the share price, up only by rounding, the fee
  rounded up.
- `high_level_mint_price_kept_light.conf`: a mint keeps the share price, the roundings taken as lemmas.
- `high_level_new_money_fee_up.conf`: a deposit or a mint raises the holders' NAV by its net USDC, the fee rounded up.
- `high_level_perf_fee_switch_mark.conf`: switching the performance fee on marks the yield first.
- `high_level_time_fee_cap.conf`: a management fee accrual charges at most the NAV.
- `high_level_time_fee_cap_admitted.conf`: a management fee accrual charges at most the NAV, fee clock as stamped.
- `high_level_time_fee_dust.conf`: a fee change charges no whole raw unit past the NAV.
- `high_level_time_fee_dust_admitted.conf`: the fee dust past the NAV at the cap, fee clock as stamped.
