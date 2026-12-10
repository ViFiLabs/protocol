# Fees: what the vault charges and when

These rules state how the vault charges its entry, exit, time and performance fees. A fee change first marks the
price and then bills at the old rates, and no performance fee is charged at or under the high water mark.

- `VifiUSDC_fee_change_marked.spec`: a fee change marks, then bills at the old rates, none under the mark; within caps zero rates go through.
- `VifiUSDC_unit_tests_*fee*`: how each fee is charged: bps floor, rounding, clock, before capital enters and after the mark, none under the high water mark, whether queued shares keep theirs.
