Who may change the vault's fees and timing, pay a claim or queue shares, and which calls can go through.

Files:
- `VifiUSDC_access_control.spec`: who may change the vault's fees and timing, pay a claim, queue shares, set operators
  or lower a balance.
- `VifiUSDC_access_control_families.spec`: under a pause or a frozen venue, which calls still go through, and what an
  unallowed caller cannot do.
- `VifiUSDC_access_control_families_fixed_view.spec`: with an unrecorded loss above the dust, no share is sold and no
  epoch priced.
- `VifiUSDC_access_control_price_gate.spec`: once holders have no equity over debts and fees, no call sells shares, yet
  an epoch can still be priced.
- `VifiUSDC_reachability.spec`: what can happen in the vault: buy, mint, request, price, fund, claim, clear dust, change
  fees, also when paused.
- `VifiUSDC_reachability_admitted_run.spec`: runs the redemption request reach over the vault's start as the code leaves
  it.
- `VifiUSDC_reachability_fee_dust_deposit.spec`: whether a capped accrual that carried fee dust leaves a deposit
  refused.
- `VifiUSDC_reachability_fixed_view.spec`: with the vault funded and a loss above the dust unmarked, a redemption can
  empty another's claim.
