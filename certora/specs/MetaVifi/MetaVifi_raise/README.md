The raise: how the core meets an unbooked loss past the vault's claim.

How the closing-order files are read:
- They start from the pools, addresses and fee settings of a real registration.
- A close there runs without the mark the code makes before it.

Files:
- `MetaVifi_capacity_draw.spec`: the vault's draw of the whole ceiling: it goes through while idle USDC covers it, it
  can complete, and ether is refused.
- `MetaVifi_raise_slice_asks_in_order.spec`: a raise first asks each distinct currency its share of the need, capped by
  capacity and the rest.
- `MetaVifi_raise_slice_close_covered.spec`: when a forced termination closes nothing; what a raise first asks, realizes
  and refuses.
- `MetaVifi_raise_slice_close_past_claim.spec`: a raise closes a currency only while the loss passes the vault's claim,
  and it can close one.
- `MetaVifi_raise_slice_closing_order_point.spec`: which currency a raise closes, from the closing-order start.
- `MetaVifi_raise_slice_closing_order_point_light_run.spec`: the closing-order rule and its reach with the raise's idle
  steps answered.
- `MetaVifi_raise_slice_first_loss_books.spec`: the first of two losses and the claim after it, from the pinned start.
- `MetaVifi_raise_slice_hub_writedown.spec`: a raise closing nothing writes the live hubs down by exactly what it
  realized, when they hold it.
- `MetaVifi_raise_slice_later_close.spec`: each currency a raise closes still finds the loss past the vault's claim, and
  a raise can close two.
- `MetaVifi_raise_slice_loss_order.spec`: a raise cuts holders' claims only with every currency closed and no rent left.
- `MetaVifi_raise_slice_registration_order.spec`: the order in which a raise closes currencies: registration order.
- `MetaVifi_raise_slice_second_loss.spec`: the second of two losses, from the one state the first and its claim leave.
- `MetaVifi_raise_slice_terminated_books.spec`: a raise leaves an already terminated currency's dollar books unmoved.
- `MetaVifi_raise_slice_watermark_lowering.spec`: a raise lowers a watermark only for a trusted loss, never under the
  live value.
- `MetaVifi_raise_slice_watermark_total.spec`: with nothing written off, a raise's own cuts lower three venues'
  watermarks by at most what it realized.
- `MetaVifi_raise_slice_write_off.spec`: what a raise writes off past the currencies' equity: rent first, then closed
  currencies' claims.
