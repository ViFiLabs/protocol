The vault's storage, its neighbours' models, and the helpers of its state, access and revert rules.

Files:
- `VifiUSDC_access_control_definitions.spec`: the VifiUSDC access control spec's helpers.
- `VifiUSDC_access_control_families_definitions.spec`: the function lists of the VifiUSDC access control family rules;
  an unlisted one must refuse.
- `VifiUSDC_admitted_start_definitions.spec`: the vault's epoch clocks, fee clock and settlement epoch as its writers
  keep them.
- `VifiUSDC_ayc_unreadable_cap.spec`: the cap on the core model's list of unreadable venues, for the limit rules.
- `VifiUSDC_erc4626_conversions_definitions.spec`: the conditions under which the two ERC-4626 conversions answer, each
  with its own revert rule.
- `VifiUSDC_fixed_core_views_definitions.spec`: the core's views the vault reads over an unrecorded loss.
- `VifiUSDC_high_level_definitions.spec`: the VifiUSDC high level spec's definitions.
- `VifiUSDC_max_vault_receiver_definitions.spec`: a vault one hour after its launch, on the client's settings, before
  anybody uses it.
- `VifiUSDC_new_deployment_definitions.spec`: the vault and its core as their constructors leave them: nothing
  deposited, owed, lost, frozen or paused.
- `VifiUSDC_reachability_definitions.spec`: the VifiUSDC reachability spec's definitions and helpers.
- `VifiUSDC_reverts_definitions.spec`: the VifiUSDC reverts spec's definitions and helpers.
- `VifiUSDC_reverts_price_gate_definitions.spec`: the NAV the call's first mark leaves, which the deposit gate reads.
- `VifiUSDC_reverts_price_gate_mint_definitions.spec`: the NAV the call's first mark leaves, which the mint gate reads.
- `VifiUSDC_senior_claims_width.spec`: the width pin on the vault's senior claims, imported by the specs whose rules
  need the holders' NAV to answer.
- `VifiUSDC_solo.spec`: the solo vault's neighbours: the core, its keeper and the governance as CVL models.
- `VifiUSDC_storage.spec`: mirrors of the vault's storage, slot by slot.
- `VifiUSDC_termination_gate_answers_definitions.spec`: the core's termination gate on a free answer that never reverts.
- `VifiUSDC_two_run_claims_table_definitions.spec`: the two-run claims' quotient table.
- `VifiUSDC_two_run_definitions.spec`: saved copies of every persistent ghost this scene's CVL writes, put back between
  two runs from one saved state.
- `VifiUSDC_valid_state_signer.spec`: the valid-state scene's signature recovery.
- `VifiUSDC_valid_state_solo_definitions.spec`: the VifiUSDC valid state solo spec's helpers.
- `VifiUSDC_venue_loss_walk_definitions.spec`: the steps of a walk from a new deployment to a venue loss nobody has
  marked: the clock, the placing and the loss.
- `VifiUSDC_withdraw_refusal_cuts.spec`: the withdraw refusal run's one cut.
