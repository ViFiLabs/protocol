Run settings: the vault's calls one at a time: what each stores, counts, rounds and pays.

Files:
- `high_level_calls.conf`: setters store what they are given; fee switch, valuation requests, equity at zero, donations
  leave prices.
- `high_level_donation_pairings.conf`: the share price and the NAV under tokens sent straight to the vault.
- `high_level_erc7575_interface.conf`: the vault claims the ERC-7575 interface id.
- `high_level_first_capital_mark.conf`: a first sale of shares leaves the price at or under the high water mark, and a
  deposit can make one.
- `high_level_fulfilment_price_kept_light.conf`: a fulfilment keeps the share price at its strike, roundings by a lemma.
- `high_level_mark_first.conf`: a deposit, a mint or a pricing marks the yield before it charges or prices.
- `high_level_nav_reads.conf`: the holders' NAV and share price reads.
- `high_level_obligation_closing.conf`: a claim lowers the obligation by its delivery and the remainder it closes.
- `high_level_preview_nav_fixed.conf`: with no unmarked gain, no pending gain and no entry fee, a deposit preview prices
  at the live NAV.
- `high_level_preview_pending_gain.conf`: the deposit and mint previews against their calls with a paid-out gain
  pending.
- `high_level_pricing_mark.conf`: a call that prices shares marks the core once.
- `high_level_request_id_nonzero.conf`: a redemption request's id is never zero, with its reach.
- `high_level_strike_price_fee_up.conf`: an epoch's pricing strikes its price on the marked NAV, the exit fee rounded
  up.
