Whether a payout goes through while idle USDC and what the venues can pay cover it.

Files:
- `MetaVifi_venue_slice_payable_fund.spec`: whether a payout refuses while the idle USDC and the venues' payable amounts
  cover it.
- `MetaVifi_venue_slice_payable_fund_gas_caps_run.spec`: runs the payable venues' rules, their gas caps as listed.
- `MetaVifi_venue_slice_payable_fund_liquid_pair_run.spec`: runs the payout rule, both venues liquid, gas caps as
  listed.
- `MetaVifi_venue_slice_payable_fund_partly_liquid_first_run.spec`: runs the payout rule, the first venue partly liquid,
  gas caps as listed.
- `MetaVifi_venue_slice_payable_fund_partly_liquid_second_run.spec`: runs the payout rule, the second venue partly
  liquid, gas caps as listed.
- `MetaVifi_venue_slice_payable_fund_pending_bound_run.spec`: runs the payable venues' rules, the paid-out gain bounded.
- `MetaVifi_venue_slice_payable_fund_two_zero_reports_example.spec`: a payout that two venues reporting zero can pay
  only together.
- `MetaVifi_venue_slice_payable_fund_zero_reports_run.spec`: runs the payout rule, two partly liquid venues reporting
  zero, gas caps as listed.
- `MetaVifi_venue_slice_pending_bound_admitted_run.spec`: runs the payout past a refusing or a silent first venue, with
  its reaches, venues as listed.
- `MetaVifi_venue_slice_pending_bound_run.spec`: the payout that skips a refusing venue, the paid-out gain bounded.
