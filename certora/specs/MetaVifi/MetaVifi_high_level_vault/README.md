# The vault's calls into the core

These rules follow the vault's calls into the core: fees, payouts from custody, a Curator's defend and the
liquidity report. They state which books each call moves and which it must leave alone. Files are listed by name prefix.

- `MetaVifi_high_level_fee_split*`: how a fee divides between the vault's book and the Guarantors.
- `MetaVifi_high_level_custody_exact_ask.spec`: with the venues paying exactly what is asked, a payout writes off no watermark above its pull and keeps the custody slack.
- `MetaVifi_high_level_curator_defend_*`: a Curator's defend charges nothing to the defend window and can move past the Allocator's cap.
- `MetaVifi_high_level_vault_*`: the vault's calls move no currency books, and accrueManagerFee, reserveFloat and releaseFloat no USDC; the liquidity report's answers, dust included, and backing.
- `MetaVifi_high_level_parked_redemption_doors.spec`: only swaps, depth moves, loss realization and termination lower the parked RT.
