Run settings: the raise: how the core meets an unbooked loss past the vault's claim.

Files:
- `capacity_draw.conf`: the vault's draw of the whole announced ceiling, its witness and its ether refusal.
- `raise_slice_asks_in_order.conf`: the raise first asks each distinct currency its capped share, in order.
- `raise_slice_close_covered.conf`: forced closes while the claim covers the loss or once terminated, and the first ask.
- `raise_slice_close_past_claim.conf`: a raise closes a currency only past the vault claim, with its reach.
- `raise_slice_closing_order_point.conf`: which currency a raise closes, from one real start, with its reach.
- `raise_slice_closing_order_point_light.conf`: which currency a raise closes, from one real start, with its reach, the
  idle steps answered.
- `raise_slice_first_loss_books.conf`: the first of two losses and the claim after it, with its reach.
- `raise_slice_hub_writedown.conf`: the live hubs fall by exactly what the raise realized.
- `raise_slice_later_close.conf`: each close of a raise finds the loss past the vault claim, with its reach.
- `raise_slice_loss_order.conf`: the write-off's order: the rent first, then closed currencies' claims.
- `raise_slice_realized_cap.conf`: the raise realizes at most the loss past the vault claim.
- `raise_slice_refusal.conf`: the raise refuses while the vault claim covers the loss.
- `raise_slice_registration_order.conf`: a raise closes currencies in registration order, with its reach.
- `raise_slice_second_loss.conf`: the second of two losses from the state the first leaves, with its reach.
- `raise_slice_terminated_books.conf`: a raise leaves a terminated currency's books as they were.
- `raise_slice_unmet.conf`: the raise reports what it cannot place as unmet.
- `raise_slice_watermark_lowering.conf`: a watermark falls only on a trusted loss and not under the live value.
- `raise_slice_watermark_total.conf`: where nothing is written off, the watermarks fall by at most what the raise
  realized.
- `raise_slice_write_off.conf`: what a raise writes off rent and closed claims, its unmet part and the watermarks.
