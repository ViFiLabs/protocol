Run settings: who may change the vault's fees and timing, pay a claim or queue shares, and which calls can go through.

Files:
- `access_control.conf`: who may change the vault's fees and timing, pay a claim, queue shares, set operators or lower a
  balance.
- `access_control_families.conf`: under a pause or a frozen venue, which calls still go through, and what an unallowed
  caller cannot do.
- `access_control_families_fixed_view.conf`: with an unrecorded loss above the dust, who may sell a share or price an
  epoch.
- `access_control_price_gate.conf`: once holders have no equity over debts and fees, no call sells shares, yet an epoch
  can still be priced.
- `reachability.conf`: what can happen in the vault: buy, mint, request, price, fund, claim, clear dust, change fees,
  also when paused.
- `reachability_admitted.conf`: an owner files a redemption request, epochs as the vault writes them.
- `reachability_fee_dust_deposit.conf`: a deposit after a capped fee dust accrual or under its gap, fee clock as
  stamped.
- `reachability_fixed_view.conf`: a claim under an unmarked loss above the dust, on the core's views.
- `reachability_frozen.conf`: a request, a claim and a withdrawal while a venue is frozen.
