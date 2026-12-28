The core run together with the real ssAMM hook, where the Guarantors deposit, exit, claim rent and swap.

Bounds:
- Loops run at most 3 times; some runs set 1 or 4 instead.

Folders:
- `setup/`: the setup of the core run together with the ssAMM hook.

Files:
- `MetaVifi_LinkedssAMMHook_properties.spec`: what Guarantor deposits, exits, payouts, rent claims, swaps and sweeps
  through the core do to the hook.
- `MetaVifi_LinkedssAMMHook_properties_exit_request_accepted.spec`: the core lets a Guarantor's exit request through,
  paused or not.
- `MetaVifi_LinkedssAMMHook_properties_refused_leg.spec`: a payout's minima cover the owner's whole slice, paid or held,
  when a token refuses a leg.
- `MetaVifi_LinkedssAMMHook_properties_refused_leg_payout_run.spec`: runs the refused leg rules seven days after the
  Issuer's exit request.
- `MetaVifi_LinkedssAMMHook_properties_registered_pool_run.spec`: runs the theta reading and the exit request's caller
  from NGN's registered pool.
- `MetaVifi_LinkedssAMMHook_properties_rent_after_loss_run.spec`: runs the pro rata rent claim on a closed currency,
  after a venue's loss cut its rent.
- `MetaVifi_LinkedssAMMHook_properties_rent_book_with_cut.spec`: only a rent claim lowers the rent book, written-off
  part included.
- `MetaVifi_LinkedssAMMHook_properties_rent_claim_payee_admitted_run.spec`: runs the rent claim's payee rule, the pool
  and the venues as the code leaves them.
- `MetaVifi_LinkedssAMMHook_properties_rent_forfeit.spec`: a rent claim can pay out the whole Beta book.
- `MetaVifi_LinkedssAMMHook_properties_rent_movers_with_cut.spec`: only the swaps and a rent claim move the rent,
  written-off part included.
- `MetaVifi_LinkedssAMMHook_properties_rent_pro_rata.spec`: a rent claim pays its capped rent in the share of the rent
  book no loss wrote off.
- `MetaVifi_LinkedssAMMHook_properties_second_guarantor_closure_run.spec`: other holders' shares when a second Guarantor
  claims on a closed currency.
- `MetaVifi_LinkedssAMMHook_properties_second_guarantor_deposit_run.spec`: other holders' shares when a second Guarantor
  deposits.
- `MetaVifi_LinkedssAMMHook_properties_second_guarantor_payout_run.spec`: other holders' shares when a second Guarantor
  is paid out.
- `MetaVifi_LinkedssAMMHook_properties_swap_refusal.spec`: the hook refuses a stable swap of a nonzero amount on a
  terminated currency.
- `MetaVifi_LinkedssAMMHook_properties_swap_refusal_admitted_run.spec`: runs the swap refusal rule, the two pools as
  built.
- `MetaVifi_LinkedssAMMHook_properties_swap_refusal_closed_pool_run.spec`: runs the swap refusal rule on one sale of
  fiat tokens, on a closed currency's pool.
- `MetaVifi_LinkedssAMMHook_properties_theta_floor.spec`: a floor set through setThetaMin lies in the core's band and is
  read at once.
- `MetaVifi_LinkedssAMMHook_properties_wide_rules.spec`: only swaps and rent claims move rent.
- `MetaVifi_LinkedssAMMHook_valid_state.spec`: rent debt, theta clock and breach, allowances, share sums and the locked
  minimum stay consistent with the core.
- `MetaVifi_LinkedssAMMHook_valid_state_allowances_shares_run.spec`: runs the allowance and share rows at the swaps,
  with a reach at each function.
- `MetaVifi_LinkedssAMMHook_valid_state_contraction_example.spec`: one real start at which a contraction completes.
- `MetaVifi_LinkedssAMMHook_valid_state_contraction_example_light_run.spec`: runs that rule with the example's figures
  filled in and the unused code cut.
- `MetaVifi_LinkedssAMMHook_valid_state_expansion_example.spec`: one real start at which an expansion completes.
- `MetaVifi_LinkedssAMMHook_valid_state_expansion_example_light_run.spec`: runs that rule with the example's figures
  filled in and the unused code cut.
- `MetaVifi_LinkedssAMMHook_valid_state_open_doors_run.spec`: the theta clock reads the live theta, checked at one
  external function on its own.
- `MetaVifi_LinkedssAMMHook_valid_state_rent_funding.spec`: the rent live Guarantors can claim never exceeds the Beta
  book by more than one unit per call made.
- `MetaVifi_LinkedssAMMHook_valid_state_rent_funding_with_cut.spec`: claimable rent stays within the rent book,
  written-off part included.
- `MetaVifi_LinkedssAMMHook_variable_transitions.spec`: only a swap lets claimable rent outgrow the rent book by more
  than one unit in one call.
- `MetaVifi_LinkedssAMMHook_variable_transitions_genesis_d.spec`: the genesis D is written once, by the seed deposit, as
  the pool's D after it.
- `MetaVifi_LinkedssAMMHook_variable_transitions_genesis_d_seed_addresses_run.spec`: runs the seed's reach rule with
  every contract at an address of its own.
- `MetaVifi_LinkedssAMMHook_variable_transitions_genesis_d_seed_run.spec`: runs the genesis D rules at the Issuer's
  seed, the deposit that opens the pool.
- `MetaVifi_LinkedssAMMHook_variable_transitions_rent_with_cut.spec`: only a swap lets claimable rent outgrow the rent
  book with its written-off part.
- `MetaVifi_LinkedssAMMHook_variable_transitions_swap_frame.spec`: no swap raises the core's allowance to the hook or
  moves the hook's share rows.
