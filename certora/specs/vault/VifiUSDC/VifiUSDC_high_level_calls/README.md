The vault's calls one at a time: what each stores, counts, rounds and pays.

Files:
- `VifiUSDC_high_level_calls.spec`: setters store what they are given; fee switch, valuation requests, equity at zero,
  donations leave prices.
- `VifiUSDC_high_level_donation_pairings.spec`: the share price and NAV under a donation, and a preview under the price.
- `VifiUSDC_high_level_erc7575_interface.spec`: whether the vault claims the ERC-7575 interface id, as ERC-7540 asks of
  a conforming vault.
- `VifiUSDC_high_level_first_capital_mark.spec`: a first sale of shares leaves the price at or under the high water
  mark, and a deposit can make one.
- `VifiUSDC_high_level_fulfilment_price_kept_light.spec`: a fulfilment keeps the share price at its strike, its
  roundings stated apart.
- `VifiUSDC_high_level_mark_first.spec`: a deposit, mint or epoch pricing updates the valuation before it changes any
  fee, share or price.
- `VifiUSDC_high_level_preview_nav_fixed.spec`: with the venue all marked, none pending and no entry fee, a deposit
  preview prices at the live NAV.
- `VifiUSDC_high_level_preview_pending_gain.spec`: a deposit or mint preview never promises more than the call then
  gives.
- `VifiUSDC_high_level_request_id_nonzero.spec`: a redemption request's id is never zero, and what a claim takes off the
  vault's debt.
- `VifiUSDC_high_level_strike_price_fee_up.spec`: an epoch's price is the updated net asset value per share, rounded
  down.
