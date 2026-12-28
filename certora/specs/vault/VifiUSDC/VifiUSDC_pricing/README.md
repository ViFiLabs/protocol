The price a deposit, a mint or a claim gets, set against the other way to make the same trade.

Files:
- `VifiUSDC_pricing_deposit_dilution_light.spec`: a deposit never dilutes the staying holders, its rounding stated
  apart.
- `VifiUSDC_pricing_mint_cost_light.spec`: depositing a mint's cost on the real calls, their roundings stated apart.
- `VifiUSDC_pricing_mint_dilution_light.spec`: a mint never dilutes the staying holders, its roundings stated apart.
- `VifiUSDC_pricing_parity.spec`: deposits and mints round-trip each other, and a deposit replays alike from one saved
  state.
- `VifiUSDC_pricing_parity_accrual_doors.spec`: a deposit or a mint whose accrual bills both time fees and lowers the
  NAV can go through.
- `VifiUSDC_pricing_parity_bracket_run.spec`: the two round-trip rules, mulDiv bracketed by products.
- `VifiUSDC_pricing_parity_doors.spec`: with no time fee, the price a deposit, mint, withdrawal or redemption strikes
  and what it moves.
- `VifiUSDC_pricing_parity_family.spec`: shares live, no time fee or revaluation, claims from idle USDC; no call dilutes
  and a deposit can go through.
- `VifiUSDC_pricing_parity_funded_share.spec`: withdrawals claim their share rounded up, redemptions floored, each
  within the funded share left.
- `VifiUSDC_pricing_parity_light.spec`: minting a deposit's shares on the real calls, their roundings stated apart.
