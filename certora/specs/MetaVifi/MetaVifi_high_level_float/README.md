# The float and the hub

These rules follow a draw, a manager fee, a hub move and a reservation against the float. They state what
each moves and that it stays within the float the unbooked loss leaves. Files are listed by name prefix.

- `MetaVifi_high_level_float_*`: a draw, manager fee, hub push or reservation stays within the float the unbooked loss leaves.
- `MetaVifi_high_level_hub_and_venue.spec`: a hub move shifts exactly its amount and moves no USDC; a venue deposit's watermark.
- `MetaVifi_high_level_hub_moves_nav.spec`: a hub or headroom move leaves the books nav sums, and the parked books, as they were.
- `MetaVifi_high_level_reserved_float_draw*`: whether a loss past the vault's claim leaves the reserved float drawable.
