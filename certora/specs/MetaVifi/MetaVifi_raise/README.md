# The raise: a loss past the vault's claim

These rules follow the raise that meets an unbooked loss past the vault's claim. They state when a forced termination
closes a currency, the total liquid capacity across currencies, how far a raise's write-down lowers venue watermarks,
and that the vault can draw its whole announced ceiling.

- `MetaVifi_capacity_draw.spec`: the vault's draw of the whole announced ceiling goes through while the core's idle USDC covers it.
- `MetaVifi_capacity_draw_reach.spec`: the vault's draw of the whole announced ceiling can complete with idle USDC covering it.
- `MetaVifi_raise_slice_first_ask.spec`: the raise first asks the first registered currency for its capacity share of the loss, capped.
- `MetaVifi_raise_slice_asks_in_order.spec`: a raise first asks each distinct currency its share of the need, capped by capacity and the rest.
- `MetaVifi_raise_slice_capacity_total.spec`: the total liquid capacity is the sum over every registered currency.
- `MetaVifi_raise_slice_close_covered.spec`: a forced termination closes nothing while the vault's claim covers the unbooked loss.
- `MetaVifi_raise_slice_terminated_close.spec`: a forced termination never closes a currency already terminated.
- `MetaVifi_raise_slice_watermark_lowering.spec`: a raise lowers a venue's watermark only below a trusted loss, never under its live value.
- `MetaVifi_raise_slice_watermark_total.spec`: a write-down lowers any three venues' watermarks, in sum, by no more than it realized.
