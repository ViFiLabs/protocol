Run settings: the adapter that puts the protocol's idle USDC into sUSDS through PSM3 and takes it back.

Files:
- `issue_restatements.conf`: a pull of the valuation against the value above it.
- `price_time.conf`: the adapter reports as its price time the rho its rate provider relays.
- `properties.conf`: the withdraw limit, capped value, quote floor and cap, deposit refusals, and the rules every
  adapter keeps.
- `properties_capacity.conf`: the core's withdrawal of the pocket's pay up to the position's value.
- `properties_friction_two_units.conf`: SusdsAdapter's exact withdrawal at its friction bound of two raw units, over
  PSM3 at one rate per block.
- `properties_friction_two_units_reach.conf`: SusdsAdapter's exact withdrawal over PSM3 at one rate per block: a pull
  can burn more than it pays.
- `properties_friction_uncapped.conf`: an exact withdrawal's cost against the venue's whole value.
- `properties_rate_above_bound.conf`: SusdsAdapter's pulls past its premium bound, over PSM3 at one rate per block.
- `properties_rate_above_bound_need.conf`: past twice par, a needed part can be refused while the whole pull pays.
- `properties_rate_bracket.conf`: a deposit raises the position's value by at least its USDC less the premium bound.
- `properties_rate_ceiling_point.conf`: a full pull of a venue above its gain ceiling from one start.
- `properties_rate_fund_fallback.conf`: with a pocket below the counted value, the core's partial ask can be refused.
- `properties_rate_reverts.conf`: what refuses a deposit at one rate; within the premium bound the core can pull the
  pocket's pay up to value.
- `properties_rate_reverts_floor.conf`: a deposit by the core, refused for PSM3's low quote, from one start.
- `properties_rate_sweep.conf`: SusdsAdapter's sweep of a venue with no basis, over PSM3 at one rate per block.
- `properties_rate_sweep_basis.conf`: SusdsAdapter's sweep refused while the venue carries a basis, over PSM3 at one
  rate per block.
- `properties_rate_whole_pull.conf`: SusdsAdapter's pull of its whole counted value, over PSM3 at one rate per block.
- `properties_rate_whole_pull_bound.conf`: within the premium bound, the core can pull the position's whole counted
  value.
- `valid_state.conf`: the adapter's invariants, with PSM3, its rate provider and the core as models.
