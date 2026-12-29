Run settings: the core's USDC, float, fee books and tokens at the swaps, marks, terminations and registrations.

Files:
- `usdc_doors_contraction.conf`: a contraction lowers the core's USDC by at most its payout.
- `usdc_doors_enforce_termination.conf`: an enforced termination never lowers the core's USDC.
- `usdc_doors_expansion.conf`: an expansion never lowers the core's USDC.
- `usdc_doors_fee_books_contraction_venue_loss_one_step_payout.conf`: MV-VT-61a at a contraction, the payout in one
  step, the fill's clip free, loop bound 2.
- `usdc_doors_fee_books_declared_close.conf`: a declared termination empties the vault's fee book.
- `usdc_doors_fee_books_expansion_venue_loss.conf`: MV-VT-61a at an expansion, loop bound 2.
- `usdc_doors_fee_books_mark.conf`: a yield mark or a loss realization never raises a fee book.
- `usdc_doors_fee_books_registration.conf`: a registration leaves the fee books of the currency registered before it.
- `usdc_doors_fee_books_swaps.conf`: a swap never lowers a fee book.
- `usdc_doors_fee_books_swaps_venue_loss.conf`: MV-VT-61a, a swap lowers the vault fee book by at most the venue loss.
- `usdc_doors_fee_books_termination.conf`: a declared or an enforced termination never raises a fee book.
- `usdc_doors_fee_books_termination_due.conf`: from one start: a declared or an enforced termination that closes its
  currency never raises a fee book.
- `usdc_doors_float_contraction.conf`: a contraction never raises the float.
- `usdc_doors_float_expansion.conf`: an expansion never raises the float.
- `usdc_doors_float_loss.conf`: a loss realization raises the float only when it closes a currency.
- `usdc_doors_hook_calls.conf`: a mark, a loss or a termination calls a hook mutator only on the registered hook.
- `usdc_doors_legs_mark.conf`: a yield mark or a loss realization mints and burns FT and RT only at the core.
- `usdc_doors_legs_registration.conf`: a registration mints FT and RT only to the core.
- `usdc_doors_legs_swaps.conf`: a swap mints and burns FT and RT only at the core.
- `usdc_doors_legs_termination.conf`: a declared or an enforced termination mints and burns FT and RT only at the core.
- `usdc_doors_mark.conf`: a yield mark or a loss realization never lowers the core's USDC.
- `usdc_doors_registration.conf`: a registration never lowers the core's USDC.
- `usdc_doors_swaps_contraction_point.conf`: from one start, a contraction that pays 998 USDC raises no float and burns
  FT and RT only at the core, loop bound 1.
- `usdc_doors_swaps_contraction_point_light.conf`: the float and the legs at that contraction again, the code it
  does not reach cut.
- `usdc_doors_swaps_expansion_point.conf`: from one start, an expansion that takes 1,000 USDC mints FT and RT only to
  the core, loop bound 1.
