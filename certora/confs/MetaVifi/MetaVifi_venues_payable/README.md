Run settings: whether a payout goes through while idle USDC and what the venues can pay cover it.

Files:
- `venue_slice_payable_fund.conf`: the refusal of a payout the venues cannot or can cover.
- `venue_slice_payable_fund_gas_caps.conf`: the payout and its refusal, paid-out gain bounded, gas caps as listed.
- `venue_slice_payable_fund_liquid_pair.conf`: the payout from two liquid venues, gas caps as listed.
- `venue_slice_payable_fund_liquid_pair_admitted.conf`: the payout from two liquid venues, one-state stand-ins as the
  listing leaves them.
- `venue_slice_payable_fund_partly_liquid_first.conf`: the payout with the first venue partly liquid and the second
  liquid, gas caps as listed.
- `venue_slice_payable_fund_partly_liquid_first_admitted.conf`: the payout, first venue partly liquid, one-state
  stand-ins as the listing leaves them.
- `venue_slice_payable_fund_partly_liquid_second.conf`: the payout with the first venue liquid and the second partly
  liquid, gas caps as listed.
- `venue_slice_payable_fund_pending_bound.conf`: two venues with a payable amount: the payout's refusal, with the
  paid-out gain bounded.
- `venue_slice_payable_fund_two_zero_reports_example.conf`: from one start: a payout of 230,000 USDC two zero-reporting
  venues can pay only together.
- `venue_slice_payable_fund_zero_reports.conf`: the payout from two partly liquid venues that both report zero, gas caps
  as listed.
- `venue_slice_pending_bound.conf`: the payout past a refusing venue and its revert rules, the paid-out gain bounded.
- `venue_slice_pending_bound_admitted.conf`: a payout past a refusing venue, its revert rules and reaches, from a start
  the code leaves.
