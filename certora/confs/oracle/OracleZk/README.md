Run settings: the proof store: what a proof request binds, when a publication is refused and how a stored rate changes.

Files:
- `decoded_properties.conf`: the rules of publishRate whose premise or claim reads the proof, through the decoder.
- `properties.conf`: who rebinds a proof request and what it stores, the rate publishing stores, the gate's poke, the
  reads, the refusals, the gate pointer and the guard's two writes.
- `properties_claim_epoch.conf`: a claim of another epoch than the verifier's.
- `properties_fixed_floor.conf`: prints ordered by the gate's floor, a rebind clearing its print.
- `properties_fixed_publish.conf`: the publication's refusals by signing time and the gate's floor.
- `properties_fixed_publish_dated.conf`: the publication's refusals with the source date check.
- `properties_prefix_other_currency_split.conf`: another currency's URL prefix kept by a registration, short and long.
- `properties_prefix_other_currency_words.conf`: another currency's long URL prefix kept by a registration, word by
  word.
- `properties_prefix_precise.conf`: the stored URL prefix under precise bitwise ops, solc writing it through a byte
  mask.
- `properties_source_date_policy.conf`: who changes a bound request's date format and source age.
- `valid_state.conf`: the proof store's invariants, with the gate it publishes to as a model.
