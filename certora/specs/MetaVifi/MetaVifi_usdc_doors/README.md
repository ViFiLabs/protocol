# The core's USDC, float, fee books and legs at the swap, mark, termination and registration external functions

These rules follow the core's USDC, its float, its fee books and its leg mints and burns through the external
functions the baseline scene cuts: the swaps, the mark, the loss, a termination and a registration. No external
function pays USDC out beyond its payout, moves a fee book the wrong way, or mints or burns a leg away from the core.
Neither swap lifts the float, and a loss lifts it only by a close. The mark, the loss and a close call a hook mutator
only on the registered ssAMM hook.

- `MetaVifi_usdc_doors_swaps.spec`: an expansion keeps the core's USDC and a contraction pays out at most its payout; neither lifts the float, lowers a fee book or touches a leg off the core.
- `MetaVifi_usdc_doors_mark.spec`: the mark, the loss and an enforced close keep the core's USDC; they and a declared close raise no fee book and touch legs only at the core.
- `MetaVifi_usdc_doors_hook_calls.spec`: the mark, the loss and both closes call a hook mutator only on the currency's registered ssAMM hook.
- `MetaVifi_usdc_doors_registration.spec`: a registration keeps the core's USDC and the older currency's fee books, and mints legs only to the core.
