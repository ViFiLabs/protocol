# The sUSDS venue adapter

SusdsAdapter puts the protocol's idle USDC into sUSDS through PSM3 and takes it back on the core's call. These rules
state how deposits, withdrawals and sweeps move its cost basis and USDC, how it values and quotes the position against
PSM3, what a pull consumes at any rate, and which calls it refuses.

- `SusdsAdapter_valid_state.spec`: the premium bound is at most 5000 bps, its USDC is the Base token its swaps name, the core address is never zero.
- `SusdsAdapter_valid_state_run.spec`: runs those invariants, PSM3, its rate provider and the core as models.
- `SusdsAdapter_properties.spec`: the withdraw limit, capped value, quote floor and cap, deposit refusals, and the rules every adapter keeps.
- `SusdsAdapter_price_time.spec`: the adapter reports as its price time the rho its rate provider relays.
- `SusdsAdapter_properties_capacity.spec`: the core can withdraw the pocket's pay up to the position's value through the adapter.
- `SusdsAdapter_properties_friction_two_units.spec`: an exact withdrawal consumes at most its USDC plus two raw units, and can consume more than its USDC.
- `SusdsAdapter_properties_friction_uncapped.spec`: above the ceiling, a pull keeps the whole value at least the capped value, and can cost over two units.
- `SusdsAdapter_properties_rate.spec`: whether a pull of at least the value that zeroes the basis leaves no sUSDS of value, or can leave some.
- `SusdsAdapter_properties_rate_above_bound.spec`: a pull of the position's whole counted value consumes exactly the USDC it pays, at any rate.
- `SusdsAdapter_properties_rate_above_bound_need.spec`: past twice par, a part the core needs can be refused while the pull of the whole counted value pays.
- `SusdsAdapter_properties_rate_bracket.spec`: a deposit raises the position's value by at least its USDC less the premium bound.
- `SusdsAdapter_properties_rate_fund_fallback.spec`: with the pocket below the counted value, the venue can refuse the part the core's fund asks.
- `SusdsAdapter_properties_rate_reverts.spec`: what refuses a deposit at one rate; within the premium bound the core can pull the pocket's pay up to value.
- `SusdsAdapter_properties_rate_sweep.spec`: a sweep with no basis pays the core the whole worth of its sUSDS and leaves none, and can pay above zero.
- `SusdsAdapter_properties_rate_sweep_basis.spec`: a sweep of the venue that still carries a basis is refused, and the core's sweep can be refused.
- `SusdsAdapter_properties_rate_whole_pull.spec`: the core can withdraw the position's whole counted value, also held in whole raw units at par.
- `SusdsAdapter_properties_rate_whole_pull_bound.spec`: within the premium bound, the core can pull the position's whole counted value.
