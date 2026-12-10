# Reverts: when a vault call must fail

These rules state when a vault call is refused: a pause, a frozen venue, a loss, no equity, a wrong caller
or controller, an amount or a setting out of bounds. Others state what must go through, and whether the vault can
be a claimant.

- `VifiUSDC_reverts*`: when a call is refused: pauses, a frozen venue, a loss, no equity, wrong callers or controllers, amounts, settings; what goes through, and whether the vault can be a claimant.
