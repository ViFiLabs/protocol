# Leaf-file function inventory (31 functions, 10 files)

Constructors and modifiers excluded (they are not renameable surface). Line = declaration line.

| File | Line | Name | Vis | One-line description | Proposed | Reason |
|---|---|---|---|---|---|---|
| src/BaseAYCAdapter.sol | 56 | `deposit` | external | Pulls `usdcIn` from MetaVifi and deploys it into the venue, adding it to the cost basis. | KEEP | Conformant. Note the pair is asymmetric: `deposit` (exact-in) vs `withdrawExact`. |
| src/BaseAYCAdapter.sol | 72 | `withdrawExact` | external | Delivers exactly `usdcOut` of USDC to `to` out of the venue; basis drops by that, floored at 0. | KEEP | Exact-out is the primitive (D34); the name says so. |
| src/BaseAYCAdapter.sol | 89 | `valuationInUSDC` | external view | Realizable USDC value of the position, clamped to cost basis plus `maxGainBps`; 0 if venue empty. | KEEP | Conformant. Docblock header says "realizably worth" without mentioning the clamp; the code clamps. |
| src/BaseAYCAdapter.sol | 101 | `isSynchronous` | external view virtual | Whether a withdrawal from this venue settles in the same transaction; every venue must answer. | KEEP | Conformant. No first-party caller yet — nothing in `src/` reads it, so D24 is declared, not enforced. |
| src/BaseAYCAdapter.sol | 104 | `_deploy` | internal virtual | Venue hook: puts USDC already held by this adapter to work in the venue. | KEEP | Internal mutator, leading `_` per §3. |
| src/BaseAYCAdapter.sol | 107 | `_withdraw` | internal virtual | Venue hook: pays exactly `usdcAmount` of USDC to `to` out of the venue. | KEEP | Internal mutator, leading `_` per §3. |
| src/BaseAYCAdapter.sol | 110 | `_grossValueUSD` | internal view virtual | Venue hook: the whole held position priced in USDC 6 dp, rounded down, before the ceiling. | `_grossValueUSDC` | Returns USDC 6 dp, not USD. Every sibling says USDC (`valuationInUSDC`, `usdcIn`, `usdcAmount`), and USD vs USDC is a live distinction in canon's `M_U <= value(USDC) + value(AYC)` bound. |
| src/ERC4626Adapter.sol | 42 | `isSynchronous` | external pure override | Always true: a 4626 `withdraw` settles in-transaction — a mechanism claim, not a depth claim. | KEEP | Overrides the first-party `BaseAYCAdapter` virtual; renames only with the base. |
| src/ERC4626Adapter.sol | 61 | `withdrawableNow` | external view | What the vault reports it would pay this adapter now; the Morpho AYC venue reports 0 while solvent. | `reportedWithdrawable` | Actively misleading: its own docblock says "zero here does not mean illiquid, and a caller must not gate on it". The name asserts a liquidity fact the function cannot deliver; §5 requires unsafe-to-trust returns be flagged at the ABI, not only in prose. |
| src/ERC4626Adapter.sol | 65 | `_deploy` | internal override | Deposits the held USDC into the configured ERC-4626 vault (the Morpho AYC venue by default) for shares. | KEEP | Overrides the first-party base hook. |
| src/ERC4626Adapter.sol | 72 | `_withdraw` | internal override | Burns whatever shares are needed to pay exactly `usdcAmount` to `to`; rounding lands on the shares. | KEEP | Overrides the first-party base hook. |
| src/ERC4626Adapter.sol | 79 | `_grossValueUSD` | internal view override | Prices the whole share balance at the vault's live redeem rate, not at its free liquidity. | `_grossValueUSDC` | Follows the base rename above; must move together. |
| src/SusdsAdapter.sol | 33 | `isSynchronous` | external pure override | Always true: PSM3 swaps atomically, so the Sky AYC venue always settles in-transaction. | KEEP | Overrides the first-party base virtual. |
| src/SusdsAdapter.sol | 40 | `_deploy` | internal override | Swaps the held USDC into sUSDS through PSM3, using the live preview as the slippage floor. | KEEP | Overrides the first-party base hook. |
| src/SusdsAdapter.sol | 47 | `_withdraw` | internal override | Swaps sUSDS back to exactly `usdcAmount` of USDC through PSM3 and sends it to `to`. | KEEP | Overrides the first-party base hook. |
| src/SusdsAdapter.sol | 54 | `_grossValueUSD` | internal view override | Previews the whole sUSDS balance back to USDC through PSM3, rounded down by the module. | `_grossValueUSDC` | Follows the base rename above; must move together. |
| src/MetaVifiFloatStrategy.sol | 20 | `_deployFunds` | internal override | Yearn deposit hook: hands `amount` of USDC to `MetaVifi.putFloat`. | KEEP (override) | Overrides `BaseStrategy._deployFunds` (lib/tokenized-strategy/src/BaseStrategy.sol:182). Immovable. |
| src/MetaVifiFloatStrategy.sol | 24 | `_freeFunds` | internal override | Yearn withdraw hook: pulls `amount` of USDC back out via `MetaVifi.drawFloat`. | KEEP (override) | Overrides `BaseStrategy._freeFunds` (BaseStrategy.sol:205). Immovable. |
| src/MetaVifiFloatStrategy.sol | 51 | `_harvestAndReport` | internal view override | Marks the strategy at `MetaVifi.navL()` (the whole L-book) plus loose USDC sitting here. | KEEP (override) | Overrides `BaseStrategy._harvestAndReport` (BaseStrategy.sol:217). Immovable. |
| src/MetaVifiFloatStrategy.sol | 60 | `availableWithdrawLimit` | public view override | Caps what the Yearn vault may pull at `MetaVifi.maxDraw()` plus loose USDC sitting here. | KEEP (override) | Overrides `BaseStrategy.availableWithdrawLimit` (BaseStrategy.sol:344). Immovable. |
| src/SsammMath.sol | 28 | `d` | internal pure | Solves the two-coin stableswap invariant D from reserves x, y and amplification a by Newton. | KEEP | §3 domain-math mapping: canon/Curve symbol `D` lowercases to `d`. Caveat: `d`'s own parameter `y` shadows the sibling function `y`. |
| src/SsammMath.sol | 51 | `y` | internal pure | Solves the opposite reserve holding D fixed — the stableswap swap quote — by Newton, seeded at D. | KEEP | §3 domain-math mapping: Curve's `y` is already the symbol. Opaque bare, but call sites are library-qualified (`SsammMath.y`). |
| src/SsammMath.sol | 70 | `_within1` | private pure | True when two successive Newton iterates differ by at most 1 wei. | KEEP | Correct English, reads as a predicate. `_` prefix is allowed for a private helper even though §3's math-getter exception would also permit bare. |
| src/SsammMath.sol | 78 | `_mulDiv` | private pure | `Math.mulDiv` that reverts `OutOfDomain` rather than a bare `Panic(0x11)` when the product overflows. | KEEP | The `_` usefully separates the guarded wrapper from OZ's `Math.mulDiv` at the call site. |
| src/FT.sol | 23 | `mint` | external | Mints `amount` fiat-leg tokens to `to`; MetaVifi only. | KEEP | NOT an override — OZ's are internal `_mint`/`_burn`. It is the conventional ERC20 extension name integrators expect. |
| src/FT.sol | 27 | `burn` | external | Burns `amount` fiat-leg tokens from `from`; MetaVifi only. | KEEP | NOT an override; conventional ERC20 extension name (matches OZ `ERC20Burnable`'s public `burn`). |
| src/RT.sol | 23 | `mint` | external | Mints `amount` redemption tokens to `to`; MetaVifi only. | KEEP | NOT an override; conventional ERC20 extension name. |
| src/RT.sol | 27 | `burn` | external | Burns `amount` redemption tokens from `from`; MetaVifi only. | KEEP | NOT an override; conventional ERC20 extension name. |
| src/ChainlinkRateSource.sol | 23 | `rate` | external view | O_R in WAD (NGN per USD): the Chainlink USD/NGN answer inverted, reverting if non-positive or stale. | KEEP | Implements `IRateSource.rate` (src/interfaces/IRateSource.sol:7) — first-party, so renameable only together with the interface. `rate` matches the canon symbol's role. |
| src/ExitMath.sol | 46 | `optimalR` | internal pure | Canon Definition 7: the R that `exitF` fiat buys, the physical (minus) root, rounded down. | KEEP | Names canon's "optimal redemption" directly. A strict §3 symbol mapping of `Delta^opt_R` would give `deltaOptR`, which is worse to read and no more accurate. |
| src/GenesisMath.sol | 52 | `construct` | internal pure | Canon §5.8 Definition 10: the whole genesis state (X_R, F_0, Y_F, W_F, Z_F, C_U) from the provision. | KEEP | Canon calls Definition 10 "genesis construction"; `GenesisMath.construct(...)` reads correctly at both call sites (ViFiFactory.sol:201, :315). |

## Citation verification (against /Users/matthew/Github/vifi/specs/research/mathdocs/core-maths.md)

All four citations in these files check out; none is the eighth bad one.

- `ExitMath.sol:23` cites `core-maths.md:337` for Lemma 2 — line 337 IS "**Lemma 2 (root uniqueness and positivity, G-13)**", and it does contain the quoted phrase "no negative-discriminant case exists". Definition 7 is at :331 and its closed form matches `optimalR` term for term.
- `GenesisMath.sol:6` cites "CM section 5.8 Definition 10" — §5.8 heading is at :550, Definition 10 at :554. Correct.
- `GenesisMath.sol:45` cites `core-maths.md:566` for "the buffer arrives by the float-leg and P6 rows" — line 566 carries exactly that clause. Correct.
- `GenesisMath.sol:50` cites `:72` for `C_U = S_U - S_R` — line 72 is that display equation, under Definition 3 (nominal par). Correct.
- `SsammMath` cites no canon line; it is the Curve StableSwap two-coin invariant, not a canon definition. Its header's statement of the invariant and the Newton recurrences match the code.

## Docblock / code disagreements and stale terms

1. `BaseAYCAdapter.valuationInUSDC` (:77) — the `@notice` says "What the position is realizably worth in USDC"; the code returns `min(gross, principal + principal*maxGainBps/10_000)`. The clamp appears only in a later `@dev`. Described from the code.
2. `ERC4626Adapter.withdrawableNow` (:46) — the `@notice` says "What the venue reports it would pay this adapter right now", which the `@dev` immediately contradicts for the default venue (reports 0 while `withdraw` succeeds). Described from the code plus the caveat; this drove the only substantive rename proposal.
3. Stale "core" naming, flagged as asked. The contract is `MetaVifi`, but: `BaseAYCAdapter.core` / `modifier onlyCore` / `error NotCore` / `error ZeroCore` (:23-27, :44), `FT.core` and `RT.core` with `modifier onlyCore` but `error NotMetaVifi()` (already half-renamed — the two disagree inside one file), `MetaVifiFloatStrategy.core` (:13) and its vault name string `"ViFi Core Float"` (:15), plus "the core" throughout the docblocks of all six adapter/token/strategy files. None of these are functions, so none are in the rename set, but the mixed state in FT.sol/RT.sol is a live inconsistency.
4. `RT.sol:6` calls RT "the reserve leg of a split"; canon Definition 3 (`core-maths.md:67`) calls R the *redemption* token. Loose, not wrong (`S_R = X_R + Z_R` is R-space), but the file's own word differs from canon's.
