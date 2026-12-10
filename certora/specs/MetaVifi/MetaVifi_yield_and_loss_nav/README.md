# Nav, residual and rent

These rules read the protocol's nav, the backing comparison and the rent index. They state what nav adds up
to, that these reads take no balance held outside the core, and what one rent accrual adds. Files are listed by name prefix.

- `MetaVifi_nav_slice_no_balance.spec`, `MetaVifi_nav_slice_live_part.spec`: nav reads no token balance, and can read a live currency that has redemption tokens in issue.
- `MetaVifi_nav_slice_exit_value.spec`: at exit value, nav is the float plus a live currency's books less its exit value, floored at zero.
- `MetaVifi_nav_slice_mark_identity.spec`: a live currency's marks and circulating fiat add up to its redemption supply, within the floors.
- `MetaVifi_residual_slice_*`: the backing comparison reads no balance held outside the core.
- `MetaVifi_rent_accrual_slice_exact.spec`: one accrual raises the rent index by exactly the Guarantors' share per live share.
