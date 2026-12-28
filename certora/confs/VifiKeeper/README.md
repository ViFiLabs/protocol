Run settings: the keeper, the entry point of users and Issuers: what it takes, passes on and refuses.

Files:
- `creation_handover.conf`: createCurrency hands its inputs to one creation step.
- `creation_step.conf`: the creation step at every name and signature.
- `genesis_dilution.conf`: VifiKeeper genesis dilution, createCurrency with a 32 byte name and a 65 byte signature.
- `genesis_dilution_free_payload.conf`: VifiKeeper genesis dilution, createCurrency at any payload length.
- `genesis_landing.conf`: VifiKeeper genesis landing, createCurrency with a 32 byte name and a 65 byte signature.
- `genesis_landing_free_payload.conf`: VifiKeeper genesis landing, createCurrency at any payload length.
- `genesis_pull.conf`: VifiKeeper genesis pull, createCurrency with a 32 byte name and a 65 byte signature.
- `genesis_pull_free_payload.conf`: VifiKeeper genesis pull, createCurrency at any payload length.
- `genesis_seed.conf`: VifiKeeper genesis seed, createCurrency with a 32 byte name and a 65 byte signature.
- `genesis_seed_free_payload.conf`: VifiKeeper genesis seed, createCurrency at any payload length.
- `issue_restatements.conf`: a depth addition refused outside its price band.
- `issue_restatements_genesis.conf`: the hooks a genesis registers against the Issuer's signed witness.
- `properties.conf`: keeper calls keep no tokens, make one matching core call, pass on what they take and admit only
  allowed callers.
- `properties_createcurrency.conf`: the rules over every function, at createCurrency.
- `properties_createcurrency_caller.conf`: a currency's creation refused to a caller the governance does not admit.
- `properties_createcurrency_short_payload.conf`: the rules over every function, at createCurrency with a short name and
  signature.
- `properties_families.conf`: who may call the keeper and what each call passes on, one rule a kind of call.
- `properties_writedown_claim.conf`: what a write-down and a held leg's claim pass on.
- `reverts_paused.conf`: the six stable pool calls refused in a pause and open at its end.
- `seed_witness.conf`: one witness binds every currency parameter and the genesis rate.
