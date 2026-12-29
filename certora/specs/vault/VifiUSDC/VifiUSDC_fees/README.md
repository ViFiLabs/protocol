The vault's entry, exit, time and performance fees: when each is charged and at which price.

Files:
- `VifiUSDC_fee_change_marked.spec`: a fee change marks, then bills at the old rates, none under the mark.
- `VifiUSDC_high_level_exit_fee_queued_ceil.spec`: an exit-fee change never changes the rounded-up fee charged on shares
  already queued.
- `VifiUSDC_high_level_exit_fee_queued_ceil_admitted_run.spec`: runs the queued exit fee rule rounded up, the vault's
  clocks as the vault writes them.
- `VifiUSDC_high_level_fee_before_capital.spec`: a deposit or mint stamps the fee clock before its USDC enters the core.
- `VifiUSDC_high_level_fee_clock.spec`: a deposit or a mint restarts the fee clock at its own time.
- `VifiUSDC_high_level_fee_floor_faces.spec`: deposit, mint and epoch fees reach at least their bps of gross.
- `VifiUSDC_high_level_marked_price_deposit_fee_up_bracket.spec`: a deposit's mint at the marked book with the entry fee
  rounded up, mulDiv bracketed.
- `VifiUSDC_high_level_mint_price_kept_fee_up.spec`: a mint charges its exact gross and so keeps the share price, up
  only by rounding.
- `VifiUSDC_high_level_mint_price_kept_light.spec`: a mint keeps the share price on the real call, its roundings stated
  apart.
- `VifiUSDC_high_level_new_money_fee_up.spec`: a deposit or mint adds exactly its USDC less the fee rounded up to the
  holders' NAV it prices at.
- `VifiUSDC_high_level_perf_fee_switch_mark.spec`: switching the performance fee on with shares outstanding marks the
  yield in that call.
- `VifiUSDC_high_level_time_fee_cap.spec`: whether a management fee accrual charges at most the NAV it is charged
  against.
- `VifiUSDC_high_level_time_fee_cap_admitted_run.spec`: runs the fee cap rule, the fee clock as the vault stamps it.
- `VifiUSDC_high_level_time_fee_dust.spec`: whether the fee dust carried after the cap can charge past the NAV, and by
  how much.
- `VifiUSDC_high_level_time_fee_dust_admitted_run.spec`: runs the fee dust rules, the fee clock as the vault stamps it.
