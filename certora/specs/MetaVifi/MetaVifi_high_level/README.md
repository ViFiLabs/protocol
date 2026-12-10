# High-level operations

These rules follow one operation end to end: an expansion, an exit, a hub move, a vault call into the core. They state
which books each moves and by exactly how much, how it shifts the protocol rate, and what the float allows once an
unbooked loss is counted. Files are listed by name prefix.

- `MetaVifi_high_level.spec`: expansion headroom, the draw ceiling, excess conversion, a depth addition's rate.
- `MetaVifi_high_level_exit_*`: an exit's book step (escrow, fee, payout) and how far it raises the protocol rate.
- `MetaVifi_high_level_contraction_*`: a contraction lowers the escrow, hub and fee books by exactly its payout, its fee rounded up.
- `MetaVifi_high_level_contraction_headroom.spec`: a contraction never lowers headroom, whole and with the OTC desk off and on.
- `MetaVifi_high_level_round_trip_full_point*`: at the full point, whether a conversion in a round trip, or right after a contraction, moves at most the prior excess.
- `MetaVifi_high_level_round_trip_desk_off.spec`: desk off, a caller's own expansion and contraction in one block return no more USDC than it paid.
