Run settings: what a depth removal pulls and moves, and a currency's liquid capacity.

Files:
- `depth_slice_capacity_delivery_bracket.conf`: a whole capacity removal's delivery to the hub, mulDiv bracketed by
  products.
- `depth_slice_capacity_delivery_split.conf`: a whole capacity removal's delivery to the hub split by token order,
  mulDiv bracketed.
- `depth_slice_capacity_delivery_split_liquidity_bound.conf`: a whole capacity removal's delivery per token order at a
  liquidity under two to the 96.
- `depth_slice_capacity_donations.conf`: a currency's liquid capacity when every token balance moves.
- `depth_slice_capacity_purchase_point.conf`: from one start: a new currency's liquid capacity before and after one
  purchase.
- `depth_slice_capacity_removal_delivery.conf`: a whole capacity removal's delivery to the hub, where the pull floors
  under a unit.
- `depth_slice_capacity_terminated.conf`: a terminated currency's liquid capacity is zero, on the capacity subclass.
- `depth_slice_headroom_part.conf`: a removal's headroom part, on the escrow-read subclass.
- `depth_slice_hub_move.conf`: a removal's dollars from the escrow to the hub, on the hub-read subclass.
- `depth_slice_properties.conf`: the removal bound, its refusal, its witness and the parked books first.
- `depth_slice_pull_rest.conf`: a removal pulls from the pool only for the rest, the removal tie on.
- `depth_slice_rate_part.conf`: a removal's protocol rate part, mulDiv bracketed, on the escrow-read subclass.
- `depth_slice_rate_part_pool_free.conf`: a removal's protocol rate part, mulDiv bracketed, the pool leg answered free.
- `depth_slice_rate_rise.conf`: a removal's rise of the protocol rate, mulDiv bracketed, on the escrow-read subclass.
- `depth_slice_theta_answers.conf`: the termination gate's theta read answers at a live currency.
