# Publishing rates from proofs

OracleZk takes a proof of a currency's rate, checks it against the proof request bound to that currency, stores the
rate and asks OracleGate to take it. These rules state what a proof request binds, when a publication is refused, how a
stored rate may change and what the reads report.

- `OracleZk_valid_state.spec`: a stored rate carries its signed time and is not dated ahead; a bound request names a parameters hash and a coded verifier.
- `OracleZk_valid_state_run.spec`: runs those invariants on OracleZk's own scene, the gate it publishes to as a model.
- `OracleZk_properties.spec`: who rebinds a proof request and what it stores, how a stored rate moves, the gate's poke, the reads, the refusals.
- `OracleZk_decoded_properties.spec`: on a decoded proof, the print time publishing stores and its refusals by provider, parameters or signing time.
- `OracleZk_decoded_properties_run.spec`: runs those four publication rules.
- `OracleZk_prefix_bytes.spec`: registering a proof request stores the bytes of the trusted URL prefix it is given.
- `OracleZk_prefix_precise_run.spec`: the prefix rules with bit operations precise: what a registration stores, and that it alone moves a currency's prefix bytes.
- `OracleZk_properties_publish_provenance.spec`: publishing turns a proof down only over where it came from, never over the value the parser returns.
- `OracleZk_properties_claim_epoch.spec`: whether publishing refuses, or can still store, a print from a claim of another epoch than its verifier's current one.
- `OracleZk_properties_fixed_floor.spec`: a stored print is rewritten only above the gate's floor, or cleared by a rebind.
- `OracleZk_properties_fixed_publish.spec`: a proof stamped at zero, ahead or not after the gate's floor is refused; refusals come only from provenance, floor or epoch.
