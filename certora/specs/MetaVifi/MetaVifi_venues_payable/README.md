# Payouts from the venues' payable amounts

These rules ask whether a payout goes through while the idle USDC and the venues' payable amounts cover it.
The run files hold one admitted premise each, and bound the gain a payout that skips a refusing venue pays
out.

- `MetaVifi_venue_slice_pending_bound_run.spec`: the payout that skips a refusing venue, the paid-out gain bounded.
- `MetaVifi_venue_slice_pending_bound_admitted_run.spec`: the same with its reaches past a refusing or a silent first venue, from the slice's admitted start.
- `MetaVifi_venue_slice_payable_fund.spec`: whether a payout refuses while the idle USDC and the venues' payable amounts cover it.
