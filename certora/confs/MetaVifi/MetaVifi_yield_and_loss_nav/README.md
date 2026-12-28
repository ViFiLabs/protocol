Run settings: the protocol's nav, its backing comparison and the rent index.

Files:
- `nav_slice_exit_excluded_books.conf`: nav at exit value moves with no rent book and no terminated currency's books.
- `nav_slice_exit_value.conf`: nav at exit value of one live currency, navWad's exit arm as code.
- `nav_slice_live_part.conf`: a live currency's part of nav, navWad as code with the pool's legs and price free.
- `nav_slice_mark_identity.conf`: a live currency's marks and circulating fiat add up to its redemption supply.
- `nav_slice_mark_identity_one_iteration.conf`: a live currency's marks and circulating fiat add up to its redemption
  supply, loops run once.
- `nav_slice_no_balance.conf`: nav reads no token balance, the ssAMM's rwaFiat among them.
- `nav_slice_spot_marks.conf`: navL marks the pool position and the parked books at the vpAMM's spot price.
- `nav_slice_terminated.conf`: a terminated currency adds nothing to nav.
- `rent_accrual_slice_exact.conf`: one accrual books exactly the Guarantors' share, floored.
- `residual_slice_outside_balances.conf`: the backing comparison reads no balance held outside the core.
- `residual_slice_outside_balances_principal.conf`: the backing comparison reads no outside balance.
