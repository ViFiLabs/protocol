# Configurations that must not run

These 60 configurations build, but they still check v4 figures or v4 code. A pass or a fail from them means
nothing. Issue [#585](https://github.com/ViFiLabs/protocol/issues/585) tracks the rewrite. A configuration leaves
this list when it builds and a reachability rule passes on the prover. All paths are under `certora/confs/`.

- The list comes from a text search and a review, so it can be incomplete.
- One rule stays valid: run `MetaVifi/MetaVifi_high_level/high_level_round_trip_equal_rates_light.conf` with `--rule hlMvBuyingFiatAndSellingItBackAtEqualRatesGainsNothing` only.
- Some configurations outside this list start from books that keep v4's rounding. Their labels say so.
- This list covers the vpAMM model only. The specs do not yet match the proxied core, so other configurations
  can fail to build on `main`.

## Row A (22)

Rules require or assert v4's slot0, tick or liquidity after a core call.

- `MetaVifi/MetaVifi_high_level/high_level_otc_price_lift_exit_point.conf`
- `MetaVifi/MetaVifi_high_level/high_level_otc_same_block_desk_shut_point.conf`
- `MetaVifi/MetaVifi_high_level/high_level_round_trip_rate_fall_purchase.conf`
- `MetaVifi/MetaVifi_high_level/high_level_round_trip_rate_fall_sale.conf`
- `MetaVifi/MetaVifi_high_level/high_level_round_trip_rate_rise_purchase.conf`
- `MetaVifi/MetaVifi_high_level/high_level_round_trip_rate_rise_sale.conf`
- `MetaVifi/MetaVifi_high_level_depth/high_level_depth_addition_leftover_pool_point.conf`
- `MetaVifi/MetaVifi_reverts_redeemers_refused/reverts_contraction_while_redeemers_refused_point.conf`
- `MetaVifi/MetaVifi_swaps/exit_out_slice_excess_point.conf`
- `MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state/valid_state_contraction_example.conf`
- `MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state/valid_state_contraction_example_light.conf`
- `MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state/valid_state_expansion_example.conf`
- `MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state/valid_state_expansion_example_light.conf`
- `VARQHook_LinkedMetaVifi/properties_contraction_exact_input_point_draw_loop1.conf`
- `VARQHook_LinkedMetaVifi/properties_contraction_exact_input_point_ft_range_loop1.conf`
- `VARQHook_LinkedMetaVifi/properties_contraction_exact_input_point_ft_range_pinned_loop1.conf`
- `VARQHook_LinkedMetaVifi/properties_contraction_exact_input_point_loop1.conf`
- `VARQHook_LinkedMetaVifi/properties_contraction_exact_output_point_credit_bracket_loop1.conf`
- `VARQHook_LinkedMetaVifi/properties_contraction_exact_output_point_credit_loop1.conf`
- `VARQHook_LinkedMetaVifi/properties_contraction_exact_output_point_draw_loop1.conf`
- `VARQHook_LinkedMetaVifi/properties_contraction_exact_output_point_loop1.conf`
- `VARQHook_LinkedMetaVifi/properties_expansion_exact_input_fill_point_reach_loop1.conf`

## Row B (4)

A payer override requires the v4 price or payout after a swap.

- `MetaVifi/MetaVifi_usdc_doors/usdc_doors_swaps_contraction_point.conf`
- `MetaVifi/MetaVifi_usdc_doors/usdc_doors_swaps_contraction_point_light.conf`
- `MetaVifi/MetaVifi_usdc_doors/usdc_doors_swaps_expansion_point.conf`
- `MetaVifi/MetaVifi_state_variable_transitions/variable_transitions_oracle_reads_mint_rate_rise_light.conf`

## Row C (2)

The capacity purchase point writes supplies and slot0 by hand, with no ledger.

- `MetaVifi/MetaVifi_depth/depth_slice_capacity_purchase_point.conf`
- `MetaVifi/MetaVifi_math_exit/exitmath_capacity_purchase_point_lemma.conf`

## Row D (31)

`ghostOptimalR` is pinned at v4's reserve reads.

- `MetaVifi/MetaVifi_depth/depth_slice_capacity_delivery_bracket.conf`
- `MetaVifi/MetaVifi_depth/depth_slice_capacity_delivery_split.conf`
- `MetaVifi/MetaVifi_depth/depth_slice_capacity_delivery_split_liquidity_bound.conf`
- `MetaVifi/MetaVifi_depth/depth_slice_capacity_purchase_point.conf`
- `MetaVifi/MetaVifi_depth/depth_slice_capacity_removal_delivery.conf`
- `MetaVifi/MetaVifi_high_level/high_level_otc_price_lift_exit_point.conf`
- `MetaVifi/MetaVifi_high_level/high_level_round_trip_rate_fall_sale.conf`
- `MetaVifi/MetaVifi_high_level/high_level_round_trip_rate_rise_sale.conf`
- `MetaVifi/MetaVifi_termination/mark_termination_nav_genesis_point_light.conf`
- `MetaVifi/MetaVifi_termination/mark_termination_nav_genesis_point_loop1.conf`
- `MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state/valid_state_contraction_example.conf`
- `MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state/valid_state_contraction_example_light.conf`
- `MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state/valid_state_expansion_example.conf`
- `MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state/valid_state_expansion_example_light.conf`
- `MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state/variable_transitions_genesis_d_seed.conf`
- `MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state/variable_transitions_genesis_d_seed_addresses.conf`
- `MetaVifi_LinkedssAMMHook/properties_refused_leg_payout.conf`
- `MetaVifi_LinkedssAMMHook/properties_registered_pool.conf`
- `MetaVifi_LinkedssAMMHook/properties_rent_after_loss.conf`
- `MetaVifi_LinkedssAMMHook/properties_second_guarantor_closure.conf`
- `MetaVifi_LinkedssAMMHook/properties_second_guarantor_deposit.conf`
- `MetaVifi_LinkedssAMMHook/properties_second_guarantor_payout.conf`
- `MetaVifi_LinkedssAMMHook/properties_swap_refusal_closed_pool.conf`
- `VARQHook_LinkedMetaVifi/properties_contraction_exact_input_point_draw_loop1.conf`
- `VARQHook_LinkedMetaVifi/properties_contraction_exact_input_point_loop1.conf`
- `VARQHook_LinkedMetaVifi/properties_contraction_exact_output_point_draw_loop1.conf`
- `VifiUSDC_LinkedMetaVifi/VifiUSDC_LinkedMetaVifi_properties/close_share_price_close.conf`
- `VifiUSDC_LinkedMetaVifi/VifiUSDC_LinkedMetaVifi_properties/close_share_price_point_checks.conf`
- `VifiUSDC_LinkedMetaVifi/VifiUSDC_LinkedMetaVifi_properties/close_share_price_point_light.conf`
- `VifiUSDC_LinkedMetaVifi/VifiUSDC_LinkedMetaVifi_properties/close_share_price_point_loop1.conf`
- `VifiUSDC_LinkedMetaVifi/VifiUSDC_LinkedMetaVifi_properties/close_share_price_pricing.conf`

## Row E (2)

The harness answers slot0, while `CoreLib.rho` now calls the hook.

- `MetaVifi/MetaVifi_math/high_level_lock_rate_purchase_point.conf`
- `MetaVifi/MetaVifi_math/high_level_rho_point.conf`

## Row F (2)

The scene asserts the old `vpAMMHook`.

- `hooks/vpAMMHook/properties.conf`
- `hooks/vpAMMHook/properties_wide_rules.conf`

## Row G (7)

`hlMvOnlyTheTwoTradesMoveTheVpammPrice` is trivially true over slot0, and false as written over the ledger.

- `MetaVifi/MetaVifi_high_level_expansion/high_level_vpamm_price_claims.conf`
- `MetaVifi/MetaVifi_high_level_expansion/high_level_vpamm_price_depth.conf`
- `MetaVifi/MetaVifi_high_level_expansion/high_level_vpamm_price_depth_removal.conf`
- `MetaVifi/MetaVifi_high_level_expansion/high_level_vpamm_price_hub.conf`
- `MetaVifi/MetaVifi_high_level_expansion/high_level_vpamm_price_other_doors.conf`
- `MetaVifi/MetaVifi_high_level_expansion/high_level_vpamm_price_settings.conf`
- `MetaVifi/MetaVifi_high_level_expansion/high_level_vpamm_price_venues.conf`

## Row H (2)

A reachability rule carries v4's swap figures.

- `MetaVifi/MetaVifi_high_level/high_level_round_trip_equal_rates_light.conf`
- `MetaVifi_LinkedssAMMHook/MetaVifi_LinkedssAMMHook_valid_state/valid_state_expansion_example_light.conf`
