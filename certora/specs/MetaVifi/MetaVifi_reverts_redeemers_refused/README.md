# Payouts while redeemers are refused

These rules ask what the core pays while the vault's liquidity report reads backing below its reservation.
They cover manager fees, fiat claims and rent claims, with reaches showing such calls can start.

- `MetaVifi_reverts_payouts_while_redeemers_refused.spec`: whether a manager fee or fiat claim pays while backing reads below the reservation.
- `MetaVifi_reverts_payouts_while_redeemers_refused_fund_exact_top_up_run.spec`: the fiat claim's pair, the venue funding answered as an exact top-up.
- `MetaVifi_reverts_fee_call_while_redeemers_refused_reach.spec`: a manager-fee call can start while backing reads below the reservation.
- `MetaVifi_reverts_rent_while_redeemers_refused.spec`: whether a rent claim pays while backing reads below the reservation.
- `MetaVifi_reverts_rent_while_redeemers_refused_fund_exact_top_up_run.spec`: the same pair, the venue funding answered as an exact top-up.
