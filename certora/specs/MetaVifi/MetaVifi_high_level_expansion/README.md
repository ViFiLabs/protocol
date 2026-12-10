# Expansions and mints

These rules follow an expansion and a mint end to end. They state the expansion's fee and mint rounding, its
funding rate against the oracle rate, and how a mint moves the protocol rate. Files are listed by name prefix.

- `MetaVifi_high_level_expansion_*`: an expansion's fee and mint rounding with the desk off; its funding rate at, above and below the oracle rate, or zero; the headroom a funding rate above one needs.
- `MetaVifi_high_level_mint_step_rate*`: how a mint moves the protocol rate below and across the oracle rate.
