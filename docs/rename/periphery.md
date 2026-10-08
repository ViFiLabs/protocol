# Periphery function inventory: SSAMMHook, ViFiRouter, ViFiFactory

31 functions (constructors excluded). Columns: file | line | name | visibility | what it does | proposed name | reason.

## src/SSAMMHook.sol (15)

| file | line | name | visibility | description | proposed | reason |
|---|---|---|---|---|---|---|
| SSAMMHook.sol | 146 | `_beforeInitialize` | internal override | v4's beforeInitialize: binds this hook to its one pool and freezes both legs' `10**(18-dec)` scales. | KEEP (override) | Overrides `BaseCustomAccounting._beforeInitialize` (`:318`), itself an override of `BaseHook._beforeInitialize` (`:93`). Calls `super`, so the rename would break the binding too. |
| SSAMMHook.sol | 178 | `_getAmountIn` | internal override | Quotes a deposit and books it into the reserve ledger; shares are pro-rata on the stable-swap `D`. | KEEP (override) | Declared `virtual` in `BaseCustomCurve` (`:282`). Note: a `_get*` name that mutates `reserve0`/`reserve1`, forced by the base's call order (quote, then pull, then `_mint`). |
| SSAMMHook.sol | 216 | `_mint` | internal override | Credits the deposit's shares to the salt-named recipient; the Issuer's row is the G-book claim `S_G`. | KEEP (override) | Declared `virtual` in `BaseCustomAccounting` (`:401`). Mints an internal `shares` row, not an ERC-20/6909 token, but the name is the base's. |
| SSAMMHook.sol | 233 | `_getAmountOut` | internal override | Quotes a withdrawal as a pro-rata slice of both reserves, never curve-priced, and debits the ledger. | KEEP (override) | Declared `virtual` in `BaseCustomCurve` (`:271`). |
| SSAMMHook.sol | 251 | `_burn` | internal override | Debits the burnt shares from the holder's row and from `totalShares`; the counterpart to `_mint`. | KEEP (override) | Declared `virtual` in `BaseCustomAccounting` (`:413`). |
| SSAMMHook.sol | 281 | `_getUnspecifiedAmount` | internal override | Prices one swap on the ssAMM curve against the hook's own reserves and moves the reserve ledger. | KEEP (override) | Declared `virtual` in `BaseCustomCurve` (`:251`); this is the custom curve itself, feeding the base's `BeforeSwapDelta`. |
| SSAMMHook.sol | 295 | `_getSwapFeeAmount` | internal pure override | Answers zero: `f^ss` is registration-fixed at zero, so the hook charges the curve price and no more. | KEEP (override) | Declared `virtual` in `BaseCustomCurve` (`:260`). |
| SSAMMHook.sol | 306 | `_quote` | private view | Solves `(amountIn, amountOut)` in token units whichever leg was specified, rounding both ways pool-side. | KEEP | Non-canon private helper; `_`-prefixed like `SsammMath._mulDiv`/`_within1`. §3's bare-camelCase exception is for canon symbols (`d`, `y`, `optimalR`), not helpers. |
| SSAMMHook.sol | 386 | `_solveReserve` | private pure | Returns `SsammMath.y`'s counter-reserve, walked up by at most 3 wei until `d` is restored, else reverts. | KEEP | Same as `_quote`: helper, not a canon symbol. Name states the job accurately. |
| SSAMMHook.sol | 417 | `_shareRecipient` | private view | Decodes `addLiquidity`'s salt as the share recipient; zero means the caller, above 160 bits is refused. | KEEP | Accurate; the salt-as-recipient reuse is what the docblock exists to justify. |
| SSAMMHook.sol | 428 | `_toWad` | private view | Scales one leg's token amount up to 18d through that leg's frozen scale factor. | KEEP | One of the two places the decimal gap is crossed; name is exact. |
| SSAMMHook.sol | 436 | `_fromWad` | private view | Scales an 18d amount back down to one leg's token units, rounding the caller's chosen direction. | KEEP | Inverse of `_toWad`; name is exact. |
| SSAMMHook.sol | 442 | `reserves` | external view | Reads both reserve legs in token units, in the pool key's own currency order. | KEEP | Bare camelCase view getter, correct per §3. |
| SSAMMHook.sol | 459 | `wadScale` | public view | Derives any token's `10**(18-dec)` factor live, so a caller can read it before the pool is bound. | KEEP | The live derivation both `ViFiFactory` and `_beforeInitialize` read; keeping the plain name marks it as the one derivation. |
| SSAMMHook.sol | 475 | `wadScales` | external view | Reads the two scale factors frozen at pool initialize; answers `(0, 0)` until the pool binds. | `frozenWadScales` | **Confusion.** One letter separates it from `wadScale`, and that letter carries the live-vs-frozen semantics: calling the wrong one before binding returns `(0, 0)` and divides by zero. Two docblocks (`_ssammParityPriceX96`, `seedCurrency`) exist mostly to explain which to call. |

## src/ViFiRouter.sol (9)

| file | line | name | visibility | description | proposed | reason |
|---|---|---|---|---|---|---|
| ViFiRouter.sol | 150 | `usdcToFiat` | external | Permissionless entry: USDC in, `id`'s rwaFiat out to `to`, via `expansion` (P1) then an ssAMM sell of the FT. | KEEP | One of the protocol's only two permissionless entry points; name reads as the route it is. |
| ViFiRouter.sol | 201 | `fiatToUsdc` | external | Permissionless exit: rwaFiat in, USDC out to `to`, via an ssAMM buy of FT then `contraction` (P2). | KEEP | Mirror of the above. |
| ViFiRouter.sol | 240 | `swapRForF` | external `onlyCore` | Exists only for `MetaVifi.expansion`: exact-input R to F on the vpAMM, canon's `Delta^swap_F = Y_F Delta_R/(X_R+Delta_R)` (`core-maths.md:300`, verified). | `swapRForFExactIn` | **Confusion.** Its only sibling, `swapFForRExactOut`, names its fill mode; the absence here reads as unspecified rather than as exact-input, and the docblock has to open with "Exact-input." to say so. |
| ViFiRouter.sol | 276 | `swapFForRExactOut` | external `onlyCore` | Exists only for `MetaVifi.contraction`: buys exactly `rOut` of R on the vpAMM for at most `maxFIn` of F. | KEEP | Direction and fill mode both in the name; the model the sibling should match. |
| ViFiRouter.sol | 303 | `unlockCallback` | external | v4's unlock callback: runs the queued swap, then settles or takes each leg off v4's own transient delta. | KEEP (interface) | Declared by `IUnlockCallback` (v4-core); `PoolManager.unlock` calls this selector. |
| ViFiRouter.sol | 318 | `_swap` | internal | Opens one v4 lock around a single swap and reports `(paid, received)`, whichever leg each landed on. | KEEP | Internal mutator, `_`-prefixed per §3. |
| ViFiRouter.sol | 343 | `_settle` | internal | Pays a leg the swap left owing, in one transfer from `swapper` straight to the PoolManager. | KEEP | Deliberately mirrors v4's own `CurrencySettler.settle`; matching the upstream name is the point. |
| ViFiRouter.sol | 364 | `_take` | internal | Delivers a leg the swap left owed straight to `swapper` via v4's `take`; an untouched leg answers zero. | KEEP | Mirrors `CurrencySettler.take`, as above. |
| ViFiRouter.sol | 382 | `_priceLimit` | internal pure | Returns the loosest legal sqrt-price bound for the swap's direction, and never a slippage control. | KEEP | Non-canon helper; the "not slippage protection" caveat is a docblock job, not a name's. |

## src/ViFiFactory.sol (7)

| file | line | name | visibility | description | proposed | reason |
|---|---|---|---|---|---|---|
| ViFiFactory.sol | 191 | `createCurrency` | external (deployer-gated) | Deployer-only: builds one currency per Definition 10, deploys FT/RT, opens both pools, registers on MetaVifi. | KEEP | Accurate and unambiguous. Also the door where `f^ss != 0` is refused (`SsammFeeUnsupported`: `BaseCustomCurve` computes the fee but uses it only in its `HookSwap` event, so it would be silently never taken, and it would accrue to `S_G` and so could never express canon's `alpha`, `core-maths.md:107`) and `vpammFee != 0` is refused (`VpammFeeUnsupported`: Definition 7's exit root is fee-free physics, `core-maths.md:371` Remark 4; measured 30 bps gives `ExerciseShortfall`). |
| ViFiFactory.sol | 310 | `seedCurrency` | external (issuer-gated) | Issuer-only: deposits their `W_F` paired 1:1 by value with rwaFiat into the ssAMM, so `S_G > 0` from birth. | KEEP | Section 5.7's Guarantor leg; name says what the caller is doing. |
| ViFiFactory.sol | 382 | `_openSsamm` | internal | Opens the FT/rwaFiat v4 pool on the caller's mined hook at value parity, discovering coin order from addresses. | KEEP | Internal mutator, `_`-prefixed; `Ssamm` casing matches `SsammMath`/`ssammKey`. |
| ViFiFactory.sol | 401 | `_openVpamm` | internal | Opens the hookless full-range RT/FT v4 pool at the parallel price `I_R` (Definition 10's `Y_F = I_R X_R`, verified `core-maths.md:558`). | KEEP | As above. |
| ViFiFactory.sol | 426 | `_sqrtPriceX96` | internal pure | Converts a WAD rate to a v4 sqrt price for the two 18d legs; `ftIsCurrency0` chooses which way up. | KEEP | Correct if generic. If the sibling below is renamed, `_rateToSqrtPriceX96` would pair with it, but the name as it stands is not wrong. |
| ViFiFactory.sol | 465 | `_ssammParityPriceX96` | internal view | The ssAMM's opening sqrt price at one-whole-FT-per-one-whole-fiat-unit value parity, across the legs' decimal gap. | `_ssammParitySqrtPriceX96` | **Actively misleading.** Returns `uint160(Math.sqrt(ratioX192))`, a sqrt price, but `priceX96` names a different Uniswap quantity (a Q96 price); a v4-literate reader is wrong by a square root. Its own sibling `_sqrtPriceX96` says `sqrt`. |
| ViFiFactory.sol | 491 | `_checkHookPermissions` | internal pure | Refuses a caller-supplied hook whose address bits are not exactly `BaseCustomCurve`'s five permission flags. | KEEP | Access guard, `_`-prefixed per §3; `_check*` matches the house guard idiom. |

## Verification notes

**`core-maths.md` citations: all 7 correct.** `:87` (R lives only in `X_R`/`Z_R`, never user-held), `:107` (`alpha + beta = 1`), `:150` (`S_R = X_R + Z_R`, users hold no R), `:348` (fee as terminal skim, `Delta^out_U = Delta_U(1-gamma)`), `:371` (Remark 4, "the swap and the quadratic are fee-free physics"), `:546` (domain guard: `beta` folds to `alpha` at `S_G = 0`), `:596` (P0 row charges no fee). Unnumbered claims also check: `swapRForF`'s `Delta^swap_F = Y_F Delta_R/(X_R+Delta_R)` is §5.1's forward leg (`:300`); Definition 10 is §5.8 (`:554`); Definition 7's exit root is `:331`; §5.7 is indeed the SSAMM/PFP/Guarantor section.

**Stale intra-repo line anchors (substance right, line numbers drifted).** Not a description conflict, but every cross-file `file:line` anchor in `ViFiRouter.sol` now points at unrelated text:

| cited | claim | actual |
|---|---|---|
| `MetaVifi.sol:699` | `expansion`'s `_mint` pulls `usdcIn` off `msg.sender` | `:1861` |
| `MetaVifi.sol:403` | `contraction` pulls the whole `exitF` | `:735` (`:403` is blank) |
| `MetaVifi.sol:415,418` | `contraction` pays `to` the USDC and the `Delta^ref_F` dust | `:747` and nearby |
| `MetaVifi.sol:567` | the `ssammKey` coin-order comparison at registration | `:1275-1277` |
| `SSAMMHook.sol:363-365` | `sqrtPriceLimitX96` accepted and ignored | `:265-268` |
| `SSAMMHook.sol:409-412` | the specified delta returns as exactly `-amountSpecified` | `_getUnspecifiedAmount` `:288`; the sign pairing is `BaseCustomCurve._beforeSwap`'s, not this file's |

Worth a sweep whether or not the rename lands.
