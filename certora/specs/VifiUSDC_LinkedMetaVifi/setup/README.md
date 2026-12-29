The setup of the vault run together with the core: its base, its starting points and its helpers.

Files:
- `VifiUSDC_LinkedMetaVifi_base.spec`: the scene's base: the vault and the core as code, their other neighbours as
  models.
- `VifiUSDC_LinkedMetaVifi_close_share_price_point_definitions.spec`: the vault and the core at the genesis point.
- `VifiUSDC_LinkedMetaVifi_close_share_price_point_stand_ins.spec`: pricing an epoch and then a close, no venue listed.
- `VifiUSDC_LinkedMetaVifi_close_share_price_seed_definitions.spec`: the parts of a real registration the close never
  reads, pinned.
- `VifiUSDC_LinkedMetaVifi_close_share_price_steps_cuts.spec`: the calls neither the pricing nor the close makes.
- `VifiUSDC_LinkedMetaVifi_close_share_price_steps_definitions.spec`: the state between an epoch's pricing and the
  close.
- `VifiUSDC_LinkedMetaVifi_core_pack.spec`: the core's valid state over its global fields, which this scene assumes.
- `VifiUSDC_LinkedMetaVifi_definitions.spec`: the valid state spec's helpers.
- `VifiUSDC_LinkedMetaVifi_properties_capacity_venue_point_definitions.spec`: the helpers of the VifiUSDC LinkedMetaVifi
  venue point runner.
- `VifiUSDC_LinkedMetaVifi_properties_capacity_views_definitions.spec`: the helpers of the VifiUSDC LinkedMetaVifi
  capacity-view runners.
- `VifiUSDC_LinkedMetaVifi_properties_capacity_views_fee_up_definitions.spec`: the deposit and mint limits' promises
  with the entry fee rounded up.
- `VifiUSDC_LinkedMetaVifi_properties_capacity_views_ghosts.spec`: the venue and pool values the core's reads take, one
  answer per rule.
- `VifiUSDC_LinkedMetaVifi_properties_capacity_views_reach_definitions.spec`: the claim point the limits' reach starts
  from.
- `VifiUSDC_LinkedMetaVifi_properties_claim_cover_definitions.spec`: the claim-cover spec's helpers.
- `VifiUSDC_LinkedMetaVifi_properties_definitions.spec`: the properties spec's helpers.
- `VifiUSDC_LinkedMetaVifi_properties_deposit_definitions.spec`: the properties deposit spec's helpers.
- `VifiUSDC_LinkedMetaVifi_properties_deposit_point_definitions.spec`: the vault at one dollar a share, with a depositor
  of one dollar.
- `VifiUSDC_LinkedMetaVifi_properties_families_claim_definitions.spec`: a real vault and core with epoch 1 priced, paid
  and asked for by the caller alone, for the family rules at a claim.
- `VifiUSDC_LinkedMetaVifi_properties_hub_start_definitions.spec`: a real vault and core with NGN registered, epoch 1
  priced while NGN's hub held most of the float, for the funding reaches.
- `VifiUSDC_LinkedMetaVifi_properties_launch_fees_start_definitions.spec`: a real vault and core with the launch fees
  set and one deposit of one dollar, for the manager fee's reaches.
- `VifiUSDC_LinkedMetaVifi_properties_mint_point_definitions.spec`: the rest of a real vault and core after one deposit
  of one dollar, for the mint's reach.
- `VifiUSDC_LinkedMetaVifi_properties_real_start_definitions.spec`: a real vault and core as deployed, and once
  epoch 1 is priced, for the pricing and claim reaches.
- `VifiUSDC_LinkedMetaVifi_properties_settlement_fees_definitions.spec`: the helpers of the rules on when manager fees
  may be added.
- `VifiUSDC_LinkedMetaVifi_properties_settlement_fees_reach_definitions.spec`: the starting points of the manager fee
  reaches.
