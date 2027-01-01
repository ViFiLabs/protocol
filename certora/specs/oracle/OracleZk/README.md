The proof store: what a proof request binds, when a publication is refused and how a stored rate changes.

Bounds:
- Loops run at most 4 times.

Folders:
- `setup/`: the setup of the proof store's scene: its base, its date and prefix readers and its helpers.

Files:
- `OracleZk_decoded_properties.spec`: on a decoded proof, the print time publishing stores and its refusals by provider
  or parameters.
- `OracleZk_decoded_properties_run.spec`: runs the three publication rules of the proof's decoder.
- `OracleZk_prefix_bytes.spec`: registering a proof request stores the bytes of the trusted URL prefix it is given.
- `OracleZk_prefix_other_currency_split.spec`: a registration keeps another currency's prefix bytes, one rule for a
  short prefix and one for a long one.
- `OracleZk_prefix_other_currency_words.spec`: a registration keeps another currency's long prefix, compared by its
  length and word by word.
- `OracleZk_prefix_precise_run.spec`: runs OracleZk's rules, bit operations precise.
- `OracleZk_properties.spec`: who rebinds a proof request and what it stores, the rate publishing stores, the gate's
  poke, the reads, the refusals, the gate pointer and the guard's two writes.
- `OracleZk_properties_claim_epoch.spec`: publishing refuses a claim of another epoch than its verifier's.
- `OracleZk_properties_fixed_floor.spec`: a stored print is rewritten only above the gate's floor, or cleared by its own
  rebind; other prints stay.
- `OracleZk_properties_fixed_publish.spec`: a proof stamped at zero, ahead or not after the gate's floor is refused.
- `OracleZk_properties_fixed_publish_dated.spec`: the only reasons a publication is refused, with the source date check.
- `OracleZk_properties_source_date_policy.spec`: only a registration by the gate changes a bound request's date format
  and source age.
- `OracleZk_valid_state.spec`: OracleZk invariants: rates dated, not ahead; requests name a params hash and a coded
  verifier; guard open.
- `OracleZk_valid_state_run.spec`: runs the proof store's invariants, with the gate it publishes to as a model.
