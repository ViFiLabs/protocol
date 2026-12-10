# The core with the stable pool's hook

These rules run the core together with the real ssAMM hook, through which the Guarantors deposit, exit, claim rent
and swap. They state what each Guarantor call through the core books, how rent and the Beta book move, what a stable
swap leaves alone, and which calls a pause or a terminated currency still lets through.

- `MetaVifi_LinkedssAMMHook_valid_state.spec`: rent debt, theta clock and breach, allowances, share sums and the locked minimum stay consistent with the core.
- `MetaVifi_LinkedssAMMHook_valid_state_rent_funding.spec`: ships as an import for MS-RC-16; no shipped run checks its invariant, that claimable rent stays within the Beta book plus a unit a call.
- `MetaVifi_LinkedssAMMHook_properties.spec`: what Guarantor deposits, exits, payouts, rent claims, swaps and sweeps through the core do to the hook.
- `MetaVifi_LinkedssAMMHook_properties_wide_rules.spec`: only swaps and rent claims move rent; a Guarantor call keeps others' shares and can complete beside them.
- `MetaVifi_LinkedssAMMHook_properties_deposit_books.spec`: a Guarantor deposit through the core leaves eleven of the core's books as they were.
- `MetaVifi_LinkedssAMMHook_properties_removal_minima.spec`: a payout through the core that completes pays at least the owner's FT and fiat minima, in either key order.
- `MetaVifi_LinkedssAMMHook_properties_rent_exact.spec`: a rent claim lowers the Beta book by exactly the USDC it pays out.
- `MetaVifi_LinkedssAMMHook_properties_rent_forfeit.spec`: a rent claim can pay out the whole Beta book.
- `MetaVifi_LinkedssAMMHook_properties_rent_pro_rata.spec`: a rent claim pays its capped rent in the share of the rent book no loss wrote off.
- `MetaVifi_LinkedssAMMHook_properties_rent_terminated.spec`: a Guarantor of a terminated currency can still claim a positive rent payout through the core.
- `MetaVifi_LinkedssAMMHook_properties_paused_doors.spec`: while a pause holds, a stable swap can pay out and a Guarantor deposit can credit new shares.
- `MetaVifi_LinkedssAMMHook_properties_swap_supplies.spec`: a stable swap mints and burns no FT, RT, USDC, rwaFiat or pool shares.
- `MetaVifi_LinkedssAMMHook_properties_swap_refusal.spec`: the hook refuses a stable swap of a nonzero amount on a terminated currency.
- `MetaVifi_LinkedssAMMHook_properties_swap_terminated.spec`: whether a stable swap on a terminated currency can still pay out of the Guarantors' reserves.
- `MetaVifi_LinkedssAMMHook_properties_sweep_payee.spec`: a sweep pays the swept rwaFiat to the Issuer and keeps none of it in the core.
- `MetaVifi_LinkedssAMMHook_properties_theta_formula.spec`: theta is the stable pool's D over its genesis D, the maximum before the seed.
- `MetaVifi_LinkedssAMMHook_properties_theta_floor.spec`: a theta floor governance sets lies in the core's band, and the theta clock reads theta against it at once.
- `MetaVifi_LinkedssAMMHook_variable_transitions.spec`: only a swap lets claimable rent outgrow the rent book by more than one unit in one call.
- `MetaVifi_LinkedssAMMHook_variable_transitions_genesis_d.spec`: the genesis D is written once, by the seed deposit, as the pool's D after it.
