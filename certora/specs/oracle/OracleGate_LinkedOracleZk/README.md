The gate run together with the real OracleZk that publishes to it.

Bounds:
- Loops run at most 4 times; some runs set 1 instead.

Folders:
- `setup/`: the setup of the gate run together with its OracleZk.

Files:
- `OracleGate_LinkedOracleZk_properties.spec`: OracleZk leaves the gate's guard, publications need a registered
  currency, and each step can happen.
- `OracleGate_LinkedOracleZk_properties_gate_floor_dated.spec`: the gate's floor and the proofs it lets publish, with
  the source date check.
- `OracleGate_LinkedOracleZk_properties_gate_floor_facts.spec`: from the gate's facts, a current proof above the floor
  publishes.
- `OracleGate_LinkedOracleZk_properties_rebind.spec`: after a rebind to new parameters, poke never accepts the print
  proven under the old ones.
- `OracleGate_LinkedOracleZk_properties_retired_epoch_admitted_run.spec`: runs the retired-epoch rule, the waiting print
  as its writers leave it.
- `OracleGate_LinkedOracleZk_properties_retired_epoch_reach.spec`: a rotation retires the old epoch's print.
- `OracleGate_LinkedOracleZk_properties_retired_epoch_reach_admitted_run.spec`: runs a poke after a rotation, the
  waiting print as its writers leave it.
- `OracleGate_LinkedOracleZk_properties_same_block.spec`: a print the gate accepts is not served in that block.
- `OracleGate_LinkedOracleZk_valid_state.spec`: a bound currency is registered, and the gate's limits hold.
- `OracleGate_LinkedOracleZk_valid_state_fixed_clocks.spec`: the waiting print's clocks and order, on the joint scene
  with OracleZk's own code.
