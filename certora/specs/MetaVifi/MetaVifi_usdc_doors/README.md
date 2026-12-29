The core's USDC, float, fee books and tokens at the swaps, marks, terminations and registrations.

Files:
- `MetaVifi_usdc_doors_fee_books_termination_due_run.spec`: runs the fee book rule at both terminations from one start,
  each able to close the currency.
- `MetaVifi_usdc_doors_hook_calls.spec`: the mark, the loss and both closes call a hook mutator only on the currency's
  registered ssAMM hook.
- `MetaVifi_usdc_doors_mark.spec`: the core's USDC, float, fee books and legs at the mark, the loss and a close.
- `MetaVifi_usdc_doors_registration.spec`: a registration keeps the core's USDC and the older currency's fee books, and
  mints legs only to the core.
- `MetaVifi_usdc_doors_swaps.spec`: the core's USDC, float, fee books and leg mints at the two swaps.
- `MetaVifi_usdc_doors_swaps_contraction_point_light_run.spec`: runs the float rule and the legs rule at that
  contraction, the code it does not reach cut.
- `MetaVifi_usdc_doors_swaps_contraction_point_run.spec`: runs the float and the leg mint rules at a contraction that
  pays 998 USDC, from one start.
- `MetaVifi_usdc_doors_swaps_expansion_point_run.spec`: runs the leg mint rule at an expansion that takes 1,000 USDC,
  from one start.
- `MetaVifi_usdc_doors_venue_loss_restatements.spec`: the swaps' fee book rule with the venue loss on a payout.
- `MetaVifi_usdc_doors_venue_loss_restatements_contraction_run.spec`: runs the fee book rule at a contraction.
