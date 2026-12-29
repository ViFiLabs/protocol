The protocol's nav, its backing comparison and the rent index.

Files:
- `MetaVifi_nav_slice_exit_excluded_books.spec`: nav at exit value moves with no rent book and with no book of a
  terminated currency.
- `MetaVifi_nav_slice_exit_value.spec`: at exit value, nav is the float plus a live currency's books less its exit
  value, floored at zero.
- `MetaVifi_nav_slice_live_part.spec`: nav can read a live currency with redemption tokens in issue at nonzero price.
- `MetaVifi_nav_slice_mark_identity.spec`: a live currency's marks and circulating fiat add up to its redemption supply,
  within the floors.
- `MetaVifi_nav_slice_no_balance.spec`: nav reads no token balance.
- `MetaVifi_nav_slice_spot_marks.spec`: navL values a live currency's pool position and parked books at the vpAMM's spot
  price.
- `MetaVifi_nav_slice_terminated.spec`: a terminated currency adds nothing to nav.
- `MetaVifi_rent_accrual_slice_exact.spec`: one accrual raises the rent index by the Guarantors' share per live share,
  rounded down.
- `MetaVifi_residual_slice_outside_balances.spec`: the backing comparison reads no balance held outside the core.
- `MetaVifi_residual_slice_outside_balances_principal_run.spec`: runs the residual rules, each venue's principal read
  once.
