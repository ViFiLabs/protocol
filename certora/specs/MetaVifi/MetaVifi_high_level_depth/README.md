# Depth, capacity and venue deployment

These rules follow a depth addition or removal and a venue deployment end to end. They state which books
each moves and by how much, and the capacity's values at the genesis point. Files are listed by name prefix.

- `MetaVifi_high_level_deploy_idle_floor.spec`: a deposit zeroing a venue's watermark costs the float at least the deposit plus it.
- `MetaVifi_high_level_depth_addition_[chm]*`: a depth addition keeps the circulating fiat, moves its amount from hub to escrow, and mints at the oracle and funding rates within the cap.
- `MetaVifi_high_level_depth_addition_drained_pool*`: at the drained point, whether a depth addition pools nothing and leaves the pool without liquidity, and that it returns.
- `MetaVifi_high_level_capacity_genesis_point*`: at the genesis point, the capacity's two reads at their proved values, and whether a lower pool price lowers it past one unit.
