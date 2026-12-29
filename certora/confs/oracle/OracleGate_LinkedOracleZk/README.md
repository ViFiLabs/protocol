Run settings: the gate run together with the real OracleZk that publishes to it.

Files:
- `properties.conf`: OracleZk leaves the gate's guard, publications need a registered currency, and each step can
  happen.
- `properties_gate_floor_dated.conf`: the gate's floor orders a proof with an admitted source date.
- `properties_gate_floor_facts_loop1.conf`: the gate floor's reaches under the gate's facts, loops run once.
- `properties_rebind.conf`: a rebind keeps the retired request's print.
- `properties_retired_epoch_admitted.conf`: a rotation retires the old epoch's print, waiting print as its writers leave
  it.
- `properties_retired_epoch_reach.conf`: a rotation retires the old epoch's print, poke under the stub and after it.
- `properties_retired_epoch_reach_admitted.conf`: a poke after a rotation returns refusing, waiting print as its writers
  leave it.
- `properties_same_block.conf`: whether an accepted print is served in its own block.
- `valid_state.conf`: a bound currency is registered, and the gate's limits hold.
- `valid_state_fixed_clocks.conf`: the waiting print's clocks and order, on the joint scene with OracleZk's own code.
