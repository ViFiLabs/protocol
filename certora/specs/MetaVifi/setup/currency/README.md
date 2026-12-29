Two currencies, a currency's registration, and the starting points of expansions and round trips.

Files:
- `MetaVifi_currency_deployment_bounds_multi.spec`: the deployment bounds of one currency, kept by id for the
  two-currency scenes.
- `MetaVifi_currency_genesis_cuts.spec`: the genesis scene's five cuts.
- `MetaVifi_currency_genesis_definitions.spec`: the currency genesis valid state spec's helpers.
- `MetaVifi_currency_genesis_grounded.spec`: the genesis scene's start state, its zero rows read one at a time.
- `MetaVifi_currency_genesis_reachability_cuts.spec`: the genesis scene's five cuts for its reachability rules.
- `MetaVifi_currency_genesis_solo.spec`: the neighbours of the genesis scene: the registered currency's neighbours from
  the keyed mirrors of its id.
- `MetaVifi_currency_multi.spec`: keyed layer of the two currency scenes: rows kept apart by id, so a call on one id is
  read against another id's rows.
- `MetaVifi_currency_multi_cut_books.spec`: the parts of each currency's escrow and rent that a raise cut, mirrored per
  currency id.
- `MetaVifi_currency_multi_genesis.spec`: the genesis scene's start: one currency registered, the second id free for its
  registration.
- `MetaVifi_currency_multi_pair.spec`: the pair scene's start: both ids registered, so a call on one is read against the
  other's rows.
- `MetaVifi_currency_pair_definitions.spec`: the currency pair valid state spec's definitions and helpers.
- `MetaVifi_currency_pair_mark_termination_solo.spec`: the pair scene's neighbours at the mark calls, without the swap
  and registration ones.
- `MetaVifi_currency_pair_narrow_zeroing.spec`: the pair scene's start, only the fiat token rows held at zero.
- `MetaVifi_currency_pair_solo.spec`: the neighbours of the currency pair scene: each registered currency's neighbours
  as models, keyed by its id.
- `MetaVifi_currency_pair_variable_transitions_door_groups_definitions.spec`: the three groups of functions the
  two-currency transition runs split.
- `MetaVifi_currency_second_registration_point_definitions.spec`: one real start of a second registration: NGN
  registered a day ago, ARS about to be registered.
- `MetaVifi_currency_single.spec`: the one-currency scenes: one symbolic currency, so each of its rows is one mirror.
- `MetaVifi_currency_single_cut_books.spec`: the parts of the escrow and the rent that a raise cut, mirrored for the one
  registered currency.
- `MetaVifi_high_level_expansion_at_or_above_steps_cuts.spec`: the two sizing steps of an expansion at or above the
  oracle rate, answered by their rules.
- `MetaVifi_high_level_expansion_headroom_cap_cuts.spec`: the expansion headroom floor's sizing steps: lambda free,
  fundedR within its cap.
- `MetaVifi_high_level_expansion_over_steps_cuts.spec`: the two sizing steps of an expansion, answered by their rules.
- `MetaVifi_leftover_pool_point_definitions.spec`: NGN a week after its last holder sold back and the keeper took all
  the depth: 8 units of liquidity are left.
- `MetaVifi_mint_legs_slice_definitions.spec`: the mint legs slice spec's methods entries.
- `MetaVifi_mint_legs_slice_rate_rounding_definitions.spec`: the free quotient of the mint legs' light rate rule, and
  the rounding facts it takes.
- `MetaVifi_mint_legs_slice_registration_point_definitions.spec`: one currency as its registration leaves it, for the
  mint legs' example runs.
- `MetaVifi_refused_redeemers_cuts.spec`: the core's code that the exit from the refused redeemers' start does not
  reach.
- `MetaVifi_refused_redeemers_fee_point_definitions.spec`: that vault again, for a manager-fee call on the library's own
  loss sum.
- `MetaVifi_refused_redeemers_free_amount_cuts.spec`: the same for an exit whose amount is free; the other paths are
  left out, not answered.
- `MetaVifi_refused_redeemers_point_definitions.spec`: a vault whose one venue lost half its deposit, not marked yet.
- `MetaVifi_round_trip_rate_fall_cuts.spec`: the core's code that no trade after the rate fall reaches.
- `MetaVifi_round_trip_rate_fall_point_definitions.spec`: the rate rise point's currency with a rate update 10% down,
  one caller holding 50,500 USDC.
- `MetaVifi_round_trip_rate_fall_steps_definitions.spec`: the state between the two trades after a rate fall.
- `MetaVifi_round_trip_rate_rise_desk_off_cuts.spec`: the core's code that a purchase with the desk off does not
  reach; the desk's first checks stay.
- `MetaVifi_round_trip_rate_rise_point_definitions.spec`: a currency just after its registration and one rate update 5%
  up, one caller holding 1,000 USDC.
- `MetaVifi_round_trip_rate_rise_steps_definitions.spec`: the state between the two trades after a rate rise.
- `MetaVifi_round_trip_real_registration_definitions.spec`: the parts of a real registration the round trip's
  starts leave free, pinned.
