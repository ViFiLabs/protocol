# The vault's invariants and transitions

These rules state what holds in every reachable state of the vault and what never moves back. Others state what
pricing, paying and requesting do to an epoch.

- `VifiUSDC_valid_state*`: the vault's invariants: escrow, requests, claims, debts, reserves, fee and timing caps, user lists, the open epoch's cutoff.
- `VifiUSDC_variable_transitions*`: what never moves back or moves only as pricing and funding allow: the fee mark, epochs, cursors, reserves, fees, obligations.
- `VifiUSDC_state_transitions*`: what pricing, paying and requesting do to an epoch's shares, obligation and claims.
