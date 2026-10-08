# Renaming decisions taken so far

Reviewed in reverse-chronological batches. **Paused after batch 3** to do library extraction
first; resume from batch 3's open question.

## Batch 1 — M9's new helpers (2026-09-09)

| function | decision |
|---|---|
| `_priceFrame` | -> **`_rangeAndPrice`**. Invented noun replaced by what it returns. |
| `_positionAmounts` | **rename, name TBD** — minimally named for what it returns, a superset of `_rangeAndPrice`. |
| `realizationShare` (public) | **downgrade to internal** — no production consumer; ~25 call sites are all in `test/`. Survived M9's over-exposure sweep only because the audit predated it. |
| `_assertRLocation` | **PINNED — correctness, not naming.** See below. |
| `_onlyDeployer` | **drop the gate.** A single `deployer` address is not access control and it is ten doors deep; needs an overhaul, with the router de-permissioning. |
| `_swapExactly` | KEEP |
| `_sqrtRatioX96` | KEEP for now; belongs in a vpAMM math library later. |
| `_onlyCore`, `onlyCore`, `core` | **EXECUTED 2026-09-14** on `poc/15-rename-core`. Was: drop "core" vocabulary entirely — the contract is `MetaVifi`. Four sites named: `SplitLeg.core`, `SplitLeg._onlyCore`/`onlyCore`, the `FT`/`RT` overrides, and `ViFiRouter.onlyCore`. Landed as `core`/`core_` -> `metaVifi`/`metaVifi_`, `onlyCore` -> `onlyMetaVifi`, `_onlyCore` -> `_onlyMetaVifi`, plus `NotCore` -> `NotMetaVifi` and `ZeroCore` -> `ZeroMetaVifi`, which the entry did not name. 295 replacements, 22 files, every affected contract byte-identical. **Identifiers only:** role-noun prose ("the core") is deliberately left, since canon itself uses it and the confusion the review named was an identifier standing next to the type. |

**Convention, user-set:** a modifier takes no leading `_`. The `_` belongs on the internal
function a modifier delegates to (CLAUDE.md §6), not on the modifier itself.

## Batch 2 — termination and the ladder (2026-09-07)

| function | decision |
|---|---|
| `_splitFee` | -> **`_calculateFeeSplit`** |
| `totalShares` | **not ours to rename** — it is `SSAMMHook`'s `public uint256` (`SSAMMHook.sol:120`). `MetaVifi` carries a four-line inline `ISsammHook` stub to read it. Consider importing the hook's real interface instead. |
| `terminate`, `_absorbStage`, `_escrowTotal`, `_vaultClaimTotal`, `_escrow` | KEEP |

## Batch 3 — presented, NOT decided

Blocked on one question that unblocks five names and an error:

**`C_U` has two vocabularies and both cannot stay.** `cU(id)` maps canon's symbol mechanically
per §3; `_headroom`/`deployHubToHeadroom`/`convertExcessHeadroom`/`_deployToHeadroom`/
`HeadroomNegative` are descriptive. Either `cU` wins (mechanical, §3-conformant, ugly at `_cU`
beside a public `cU`) or "headroom" wins (reads better everywhere, breaks §3 for one quantity).

Also proposed in batch 3, undecided: `residualDepth` -> `removableDepth` (M8 proved it is only
one arm of realizable capacity, and "residual" invites the wrong reading); `rr` -> `reserveRatio`;
`_grossValueUSD` -> `_grossValueUSDC`; `withdrawableNow` -> `reportedWithdrawable`.

## Counting note

The 134 figure includes **interface stubs and inherited overrides that cannot be renamed** —
`ISsammHook.poolKey`/`totalShares`, `IRouterSwap.swapRForF`, `IRouterSwapExactOut.
swapFForRExactOut`, 12 immovable overrides across `SSAMMHook`/`ViFiRouter`/`MetaVifiFloatStrategy`.
The renameable surface is meaningfully smaller; recount before resuming.

## PINNED — the R-location question

`_assertRLocation` asserts `S_R = X_R + Z_R`, but `SplitLeg` is a plain `ERC20` with open
`transfer`. Nothing prevents a third location; the invariant holds only because no protocol path
hands RT to a user. `univifi` met this and amended (`univifi/AUDIT.md:105`):
`S_R = X_R + Z_R + R_ext`. Enforce or amend — either changes code. Roadmap step 3.
