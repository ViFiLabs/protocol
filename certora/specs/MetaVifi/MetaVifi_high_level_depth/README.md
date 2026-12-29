A depth addition, a depth removal or a venue deployment end to end.

Files:
- `MetaVifi_high_level_deploy_idle_watermark_rise.spec`: a venue deposit raises its watermark by at most the rise of the
  venue's value.
- `MetaVifi_high_level_depth_addition_circulating_fiat_free_nav_run.spec`: runs a depth addition's circulating fiat, the
  NAV free per call.
- `MetaVifi_high_level_depth_addition_hub_to_escrow_cw3_run.spec`: a depth addition's hub and escrow books with the pool
  push and NAV reads answered free.
- `MetaVifi_high_level_depth_addition_leftover_pool_point.spec`: a depth addition on a pool everyone has left, from one
  real start.
- `MetaVifi_high_level_depth_addition_mint_legs_free_nav_run.spec`: runs a depth addition's two mint legs, the NAV free
  per call.
- `MetaVifi_high_level_depth_rate_free_nav.spec`: from a rate at or below a fresh oracle rate, a depth addition passes
  it by its legs' rounding at most.
