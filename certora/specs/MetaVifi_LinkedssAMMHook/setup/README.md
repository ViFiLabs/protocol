The setup of the core run together with the ssAMM hook.

Files:
- `MetaVifi_LinkedssAMMHook_admitted_start_definitions.spec`: the one currency's ssAMM pool and vpAMM key as the factory
  and the hook leave them.
- `MetaVifi_LinkedssAMMHook_base.spec`: the scene's base: the core and the ssAMM hook as code, their other neighbours as
  models.
- `MetaVifi_LinkedssAMMHook_closed_pool_swap_definitions.spec`: NGN closed after a venue's loss, and one sale of
  1,000 fiat tokens to its stable pool.
- `MetaVifi_LinkedssAMMHook_contraction_example_definitions.spec`: NGN after its registration and one stable-pool
  purchase, and the example's sale.
- `MetaVifi_LinkedssAMMHook_definitions.spec`: the valid state spec's methods entries, definitions and helpers.
- `MetaVifi_LinkedssAMMHook_example_light_cuts.spec`: the core's code that the two examples never run, cut.
- `MetaVifi_LinkedssAMMHook_example_light_definitions.spec`: the two examples' addresses, balances and quotients, and
  v4's answer to their one swap.
- `MetaVifi_LinkedssAMMHook_expansion_example_definitions.spec`: the contraction example's start, and a purchase with
  1,000 USDC.
- `MetaVifi_LinkedssAMMHook_guarantor_examples_definitions.spec`: the contraction example's NGN just before the Issuer's
  seed, and seven days after an exit request.
- `MetaVifi_LinkedssAMMHook_own_addresses_definitions.spec`: every contract and role of the scene at an address of its
  own, for the examples from a real start.
- `MetaVifi_LinkedssAMMHook_pending_shares_view_definitions.spec`: the hook's own answer on a Guarantor's waiting
  shares, for a payout and a claim.
- `MetaVifi_LinkedssAMMHook_properties_definitions.spec`: the properties spec's methods entries, definitions and
  helpers.
- `MetaVifi_LinkedssAMMHook_properties_refused_leg_definitions.spec`: the refused leg rules' refusal flag, and what the
  hook holds for an owner.
- `MetaVifi_LinkedssAMMHook_properties_swap_refusal_definitions.spec`: the swap refusal rule's hook point for the call's
  key.
- `MetaVifi_LinkedssAMMHook_properties_wide_rules_definitions.spec`: the wide rules spec's helper.
- `MetaVifi_LinkedssAMMHook_rent_after_loss_definitions.spec`: NGN closed, and part of its Guarantors' rent written off
  by a venue's loss.
- `MetaVifi_LinkedssAMMHook_rent_with_cut_definitions.spec`: the rent book of the MetaVifi LinkedssAMMHook scene with
  the part a loss wrote off counted in.
- `MetaVifi_LinkedssAMMHook_second_guarantor_definitions.spec`: a second Guarantor in the contraction example's pool,
  at its deposit, its payout and its claim after a close.
- `MetaVifi_LinkedssAMMHook_seed_addresses_definitions.spec`: the Issuer's seed with every contract at an address of its
  own, and the salt the core gives the Issuer.
- `MetaVifi_LinkedssAMMHook_valid_state_rent_funding_definitions.spec`: the ghost of the MetaVifi LinkedssAMMHook
  rent-funding spec.
- `MetaVifi_LinkedssAMMHook_variable_transitions_definitions.spec`: the definitions and helper of the scene's transition
  rules.
