What a depth removal pulls and moves, and a currency's liquid capacity.

Files:
- `MetaVifi_depth_slice_capacity_delivery.spec`: a removal of a currency's whole liquid capacity can raise exactly that
  capacity for its hub.
- `MetaVifi_depth_slice_capacity_delivery_bracket_run.spec`: runs a whole capacity removal's delivery, mulDiv bracketed
  by products.
- `MetaVifi_depth_slice_capacity_delivery_split_liquidity_bound.spec`: the split's two orders at a pool and position
  liquidity under 2^96.
- `MetaVifi_depth_slice_capacity_delivery_split_run.spec`: a whole capacity removal's delivery, a rule and a reach per
  token order.
- `MetaVifi_depth_slice_capacity_donations.spec`: a token balance moved by a donation leaves a currency's liquid
  capacity as it was.
- `MetaVifi_depth_slice_capacity_purchase_point.spec`: the liquid capacity before and after one purchase.
- `MetaVifi_depth_slice_capacity_removal.spec`: the removal of a currency's whole liquid capacity in one call; the
  capacity delivery files share it.
- `MetaVifi_depth_slice_capacity_terminated.spec`: a terminated currency's liquid capacity is zero.
- `MetaVifi_depth_slice_headroom_part.spec`: the headroom never falls in a depth removal and rises one unit at most.
- `MetaVifi_depth_slice_hub_move.spec`: a removal moves exactly the dollars it exercises from the escrow to the hub.
- `MetaVifi_depth_slice_properties.spec`: what a depth removal asks of the pool, keeps in circulation and refuses, and
  that the parked books pay first.
- `MetaVifi_depth_slice_pull_rest.spec`: a depth removal pulls from the pool at most one unit past what the parked books
  cannot exercise.
- `MetaVifi_depth_slice_rate_and_headroom.spec`: the depth removal's floor shared by its rate half and its headroom
  half.
- `MetaVifi_depth_slice_rate_part.spec`: depth removal, rate half: the rate never falls, and how far it rises.
- `MetaVifi_depth_slice_rate_part_pool_free_run.spec`: runs a depth removal's protocol rate part with the pool leg
  answered free.
- `MetaVifi_depth_slice_theta_answers.spec`: a live currency whose books hold answers its theta read without a revert.
