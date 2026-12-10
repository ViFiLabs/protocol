# Swaps: collecting and exact-out exits

These rules follow the swap functions. The collect step asks only its own caller, once, for what the swap owes. With the
desk off, an exact-out exit's books are stated; a contraction's convertible excess and redemption burns are
stated with the desk running as code.

- `MetaVifi_collect_slice.spec`: for any token, the collect step returns only once the core holds its ask above what it held.
- `MetaVifi_collect_slice_callback.spec`: the collect step an expansion runs asks only its own caller, once, for what the swap owes.
- `MetaVifi_exit_out_slice_books.spec`: with the desk off, an exact-out exit lowers the escrow by its target's gross and books the fee.
- `MetaVifi_exit_out_slice_exact_out_burn.spec`: with the desk off, exact-out exits burn RT per dollar, FT at the floored rate, and park the rest.
- `MetaVifi_exit_out_slice_payout_bound.spec`: with the desk off, a contraction pays at most its FT over the protocol rate.
- `MetaVifi_exit_out_slice_payout_burn.spec`: with the desk off, a contraction pays at most the FT it burns over the protocol rate.
- `MetaVifi_exit_out_slice_excess.spec`: whether a contraction raises the convertible excess.
- `MetaVifi_exit_out_slice_redemption_burns.spec`: a contraction burns no RT without fiat but in an exercise whose fiat rounds to zero.
- `MetaVifi_exit_out_slice_oracle_reads.spec`: with the desk off, a contraction asks the rate source nothing, so no oracle rate changes what it pays.
- `MetaVifi_exit_out_slice_root_cut.spec`: with the desk off, an exact-in exit buys back at most 1e12 RT wei less than the root it sizes from, never more.
