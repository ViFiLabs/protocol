The setup of the keeper's scene: its base, its neighbours as models and the genesis helpers.

Files:
- `VifiKeeper_base.spec`: the keeper's base: its harness, constants and bounds.
- `VifiKeeper_creation_handover_definitions.spec`: the record of what createCurrency hands its creation step, for the
  handover spec.
- `VifiKeeper_creation_step_definitions.spec`: the keeper's creation step specs' setup: the scene's models and a free
  witness.
- `VifiKeeper_genesis_seed_definitions.spec`: the payload lengths the prover can search: a 32 byte currency name and a
  65 byte signature.
- `VifiKeeper_properties_definitions.spec`: the contract alias, definitions and helpers of the VifiKeeper properties
  spec.
- `VifiKeeper_properties_writedown_claim_definitions.spec`: what the core's writeDown and an ssAMM hook's claimEscrow
  receive from the keeper.
- `VifiKeeper_reverts_paused_definitions.spec`: the VifiKeeper paused calls spec's definitions and helpers.
- `VifiKeeper_seed_witness_definitions.spec`: the rate the gate answers when the keeper builds the Issuer's seed
  witness.
- `VifiKeeper_solo.spec`: the keeper's neighbours: core, factory, Permit2 and governance as models, the PoolManager as
  the linked relay.
- `VifiKeeper_writedown_escrow.spec`: the keeper's two calls the core model does not answer: the core's writeDown, and
  the ssAMM hook's claimEscrow.
