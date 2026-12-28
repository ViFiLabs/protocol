What a swap collects, books and burns through the core.

Files:
- `MetaVifi_collect_slice.spec`: for any token, the collect step returns only once the core holds its ask above what it
  held.
- `MetaVifi_collect_slice_callback.spec`: the collect step an expansion runs asks only its own caller, once, for what
  the swap owes.
- `MetaVifi_exit_out_slice_books_premise_run.spec`: MV-HL-202 with its premise required before the call: the same
  implication.
- `MetaVifi_exit_out_slice_excess.spec`: a contraction's or exit's books, burns, charge, payout, callback and
  convertible excess.
- `MetaVifi_exit_out_slice_excess_point.spec`: one exit after registration, and the escrow a conversion could move.
- `MetaVifi_exit_out_slice_oracle_reads.spec`: with the desk off, a contraction asks the rate source nothing, so no
  oracle rate changes what it pays.
- `MetaVifi_exit_out_slice_redemption_burns_mode_split_run.spec`: the redemption burns, one rule per contraction mode.
- `MetaVifi_exit_out_slice_root_cut.spec`: with the desk off, an exact-in exit buys back at most 1e12 RT wei less than
  the root it sizes from, never more.
