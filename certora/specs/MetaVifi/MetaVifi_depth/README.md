# Depth removal and liquid capacity

These rules follow a depth removal: how much it may pull from the vpAMM pool, the dollars it moves from the escrow to
the hub, and how it shifts the protocol rate and the headroom. Others state a currency's liquid capacity and that a
live currency answers its theta read.

- `MetaVifi_depth_slice_capacity_delivery.spec`: a removal of a currency's whole liquid capacity can raise exactly that capacity for its hub.
- `MetaVifi_depth_slice_capacity_delivery_split_run.spec`: a whole capacity removal raises its hub by the capacity less one unit, with FT first and with FT second in the vpAMM.
- `MetaVifi_depth_slice_capacity_delivery_split_liquidity_bound.spec`: the split's two orders at a pool and position liquidity under 2^96.
- `MetaVifi_depth_slice_capacity_donations.spec`: a token balance moved by a donation leaves a currency's liquid capacity as it was.
- `MetaVifi_depth_slice_capacity_removal.spec`: the removal of a currency's whole liquid capacity in one call; the capacity delivery files share it.
- `MetaVifi_depth_slice_capacity_terminated.spec`: a terminated currency's liquid capacity is zero.
- `MetaVifi_depth_slice_headroom_part.spec`: the headroom never falls in a depth removal and rises one unit at most.
- `MetaVifi_depth_slice_hub_move.spec`: a removal moves exactly the dollars it exercises from the escrow to the hub.
- `MetaVifi_depth_slice_parked_first.spec`: a removal the parked books cover leaves the pool's position as it was.
- `MetaVifi_depth_slice_properties.spec`: what a removal asks of the pool, keeps in circulation and refuses above the residual depth.
- `MetaVifi_depth_slice_rate_and_headroom.spec`: a depth removal lowers neither the protocol rate nor the headroom, which rises one unit at most; its two halves run in the `_part` files.
- `MetaVifi_depth_slice_rate_part.spec`: the protocol rate, FT supply over RT supply, never falls in a depth removal.
- `MetaVifi_depth_slice_rate_part_pool_free_run.spec`: the same, with the pool leg's residual cap, balanced pull and location check answered free.
- `MetaVifi_depth_slice_theta_answers.spec`: a live currency whose books hold answers its theta read without a revert.
