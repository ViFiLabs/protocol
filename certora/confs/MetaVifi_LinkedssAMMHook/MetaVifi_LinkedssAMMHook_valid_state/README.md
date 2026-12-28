Run settings: the invariants of the core run together with the ssAMM hook.

Files:
- `valid_state_contraction_allowances_shares_loop3_assert.conf`: the allowance and share rows at contraction, loop bound
  3, assert alone, with its reach.
- `valid_state_contraction_example.conf`: one real start at which a contraction completes, loop bound 1.
- `valid_state_contraction_example_light.conf`: the same rule with its figures filled in and the unused code cut.
- `valid_state_contraction_rent_debt.conf`: contraction, one invariant: rent debt within what the core index earned.
- `valid_state_expansion_allowances_shares_assert.conf`: the allowance and share rows at expansion, assert alone, with
  its reach.
- `valid_state_expansion_example.conf`: one real start at which an expansion completes, loop bound 1.
- `valid_state_expansion_example_light.conf`: the same rule with its figures filled in and the unused code cut.
- `valid_state_expansion_rent_debt.conf`: expansion, one invariant: rent debt within what the core index earned.
- `valid_state_open_claim_rent.conf`: the theta clock, at claimRent alone.
- `valid_state_rent_debt.conf`: one invariant: rent debt within what the core index earned.
- `variable_transitions_genesis_d.conf`: the genesis D written once by the seed, every function of the scene but the two
  swaps.
- `variable_transitions_genesis_d_seed.conf`: the genesis D rules at the Issuer's seed, addLiquidity alone.
- `variable_transitions_genesis_d_seed_addresses.conf`: the seed records a genesis D, every contract at an address of
  its own.
- `variable_transitions_swap_frame_contraction.conf`: the hook's allowance and share rows' frame, at a contraction.
- `variable_transitions_swap_frame_expansion.conf`: the hook's allowance and share rows' frame, at an expansion.
