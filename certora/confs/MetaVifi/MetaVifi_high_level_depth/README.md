Run settings: a depth addition, a depth removal or a venue deployment end to end.

Files:
- `high_level_deploy_idle_watermark_rise.conf`: a venue deposit raises its watermark by at most the venue's value rise.
- `high_level_depth_addition_circulating_fiat_free_nav.conf`: a depth addition keeps the circulating fiat, the NAV free.
- `high_level_depth_addition_hub_to_escrow_cw3.conf`: a depth addition moves its amount from the hub into the escrow,
  push and NAV reads free.
- `high_level_depth_addition_leftover_pool_point.conf`: from one start: a depth addition on a pool with 8 units of
  liquidity left, loops run once.
- `high_level_depth_addition_mint_legs_free_nav.conf`: a depth addition mints FT at the oracle rate and RT at the
  funding rate, the NAV free.
- `high_level_depth_rate_floor.conf`: a depth addition at or below a fresh oracle rate never lowers the protocol rate.
- `high_level_depth_rate_free_nav.conf`: a depth addition's rate against the oracle's, its NAV check read on a free NAV.
- `high_level_depth_removal_delivery.conf`: a whole capacity removal through the core's function, its hub two raw units
  short.
