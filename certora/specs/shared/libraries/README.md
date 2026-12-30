Summaries of the protocol's and v4's math libraries, which the scenes import in place of their code.

Files:
- `ExitMath.spec`: ExitMath's exit sizing: input refusals restated, the root free but deterministic per input, its
  overflow answered.
- `FullMath.spec`: Uniswap v4 FullMath: mulDiv answered by the exact floor it returns; LiquidityAmounts stays real.
- `GenesisMath.spec`: GenesisMath's Issuer stake restated exactly: no path added or pruned.
- `TickMath.spec`: Uniswap v4 TickMath's constants and a monotone ghost of its price for the scenes' pool pins; no
  call is summarized.
- `VARQMath.spec`: VARQMath's swap sizing: grossUp and fundedR exact, netForFtOut free but the same for the same input.
- `VARQMath_rules.spec`: VARQMath's fundedR rule with no methods entry, shared by its summary and by the lemma on the
  real library.
- `ssAMMMath.spec`: ssAMMMath's StableSwap solve: d and y free but deterministic and monotone.
