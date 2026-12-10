# The gate with its OracleZk

These rules run OracleGate together with the real OracleZk that publishes to it. They state how a publication meets the
gate's ordering floor and a rebind, whether an accepted print is served in its own block, and that the gate's rate stays
no newer than OracleZk's.

- `OracleGate_LinkedOracleZk_valid_state.spec`: the gate's rate is no newer than OracleZk's, a bound currency is registered, and the gate's limits hold.
- `OracleGate_LinkedOracleZk_valid_state_fixed_clocks.spec`: the waiting print's clocks and order, on the joint scene with OracleZk's own code.
- `OracleGate_LinkedOracleZk_properties.spec`: OracleZk leaves the gate's guard, publications need a registered currency, and each step can happen.
- `OracleGate_LinkedOracleZk_properties_gate_floor.spec`: a current-epoch proof signed past the floor is never refused, and whether a stored print over it can get a newer one refused.
- `OracleGate_LinkedOracleZk_properties_gate_floor_facts.spec`: under the gate's facts a current-epoch proof above the floor can be published, also over a stored print above it.
- `OracleGate_LinkedOracleZk_properties_ordering_floor.spec`: whether a proof newer than the accepted print is never refused as not newer, and that a parsed newer proof can still revert.
- `OracleGate_LinkedOracleZk_properties_rebind.spec`: after a rebind to new parameters, whether poke never accepts, or can accept, the print proven under the old ones.
- `OracleGate_LinkedOracleZk_properties_retired_epoch.spec`: after the verifier rotates to a new epoch, whether poke accepts a print published before it.
- `OracleGate_LinkedOracleZk_properties_retired_epoch_admitted_run.spec`: that a rotation retires the old epoch's print, the pending row as its writers leave it.
- `OracleGate_LinkedOracleZk_properties_retired_epoch_reach.spec`: poke can accept under the stub verifier, and can return refusing after a rotation.
- `OracleGate_LinkedOracleZk_properties_same_block.spec`: whether a print the gate accepts is served in that block, and that a published print can be.
