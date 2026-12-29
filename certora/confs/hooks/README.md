Run settings: the three Uniswap v4 hooks: one folder per hook.

Folders:
- `VARQHook/`: run settings: the hook on a currency's FT and USDC pool, which sends each swap through the core.
- `ssAMMHook/`: run settings: the hook that runs the Guarantors' stable pool on the StableSwap curve.
- `vpAMMHook/`: run settings: the hook that guards a currency's FT and RT pool: what it admits from the core alone, and
  what it refuses.
