The keeper, the entry point of users and Issuers: what it takes, passes on and refuses.

Bounds:
- Loops run at most 3 times.

Folders:
- `setup/`: the setup of the keeper's scene: its base, its neighbours as models and the genesis helpers.

Files:
- `VifiKeeper_creation_handover.spec`: creating a currency runs one creation step, on the inputs it was given, and moves
  nothing outside it.
- `VifiKeeper_creation_step.spec`: what the keeper's creation step does to tokens and the protocol, at every name and
  signature.
- `VifiKeeper_genesis_dilution_free_payload.spec`: runs the dilution rule at every payload length.
- `VifiKeeper_genesis_landing_free_payload.spec`: runs the landing rule at every payload length.
- `VifiKeeper_genesis_pull.spec`: what a genesis takes from its Issuer, puts in the core, and does to the core's NAV.
- `VifiKeeper_genesis_pull_free_payload.spec`: runs the pull rule at every payload length.
- `VifiKeeper_genesis_seed.spec`: a genesis seeds its Issuer's book once through the core's deposit, with the factory's
  seed.
- `VifiKeeper_genesis_seed_free_payload.spec`: runs the seed rule at every payload length.
- `VifiKeeper_issue_restatements.spec`: the keeper refuses to add depth while the pool's price lies outside the caller's
  band.
- `VifiKeeper_issue_restatements_genesis.spec`: a genesis registers only the hook addresses the Issuer's permit witness
  names.
- `VifiKeeper_properties.spec`: keeper calls keep no tokens, make one matching core call, pass on what they take and
  admit only allowed callers.
- `VifiKeeper_properties_createcurrency_caller.spec`: the keeper refuses to create a currency for a caller not allowed.
- `VifiKeeper_properties_createcurrency_short_payload.spec`: createCurrency keeps no tokens, makes at most one deposit
  call, and acts only for allowed callers.
- `VifiKeeper_properties_families.spec`: a keeper entry asks its own core call exactly once, and only gated entries ask
  the governance.
- `VifiKeeper_properties_writedown_claim.spec`: a write-down passes on what its caller gave, and a held leg's claim what
  the pool paid.
- `VifiKeeper_reverts_paused.spec`: a pause stops the keeper's six user calls into a stable pool, and its end opens
  them.
- `VifiKeeper_seed_witness.spec`: the Issuer's seed witness differs whenever a currency parameter or the genesis rate
  differs.
