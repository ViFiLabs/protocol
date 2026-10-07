# MetaVifi.sol — functions declared at lines 1–1550

Source: `/Users/matthew/Github/vifi/protocol-poc/src/MetaVifi.sol`
Canon checked against: `/Users/matthew/Github/vifi/specs/research/mathdocs/core-maths.md` (920 lines)
House rules: `/Users/matthew/Github/vifi/protocol-poc/CLAUDE.md` §3

`function`-keyword declarations in range: **23**. Rows 24–28 are the modifiers and constructor in the
same range — not `function` declarations, but they are callables a codebase-wide rename will touch,
so they are listed after the main table rather than dropped.

| line | name | vis | what it does | proposed | reason |
|---|---|---|---|---|---|
| 39 | `poolKey` | external view (`ISsammHook` decl) | Returns the single v4 `PoolKey` an ssAMM hook is bound to, so the core can verify a registered key | KEEP | Name IS the selector of an upstream public function (`lib/uniswap-hooks/src/base/BaseCustomAccounting.sol:120`); renaming breaks the call |
| 40 | `totalShares` | external view (`ISsammHook` decl) | Returns canon's `S_G`, the Guarantor share supply behind the hook's pool; `_splitFee`'s `beta` domain guard | KEEP | §3's domain rule would map `S_G` -> `sG`, but this mirrors `SSAMMHook.sol:120`'s public var — the name is the selector. Docblock's `:546` verified (beta defined only for `S_G > 0`) |
| 48 | `swapRForF` | external (`IRouterSwap` decl) | Router's forward vpAMM leg: sells `rIn` R for F exact-in and returns the F out (`expansion`'s swap) | KEEP | Selector must match `ViFiRouter.sol:240`. Already §3-conformant (`R`/`F` are the domain symbols) |
| 55 | `swapFForRExactOut` | external (`IRouterSwapExactOut` decl) | Router's reverse vpAMM leg: buys exactly `rOut` R for at most `maxFIn` F, returns the F spent | KEEP | Selector must match `ViFiRouter.sol:276` |
| 505 | `_notTerminated` | internal view | The `notTerminated` gate's body, split out so the eight doors share one copy (measured 160 bytes) | KEEP | §3 internal access guard, leading `_` — conformant |
| 522 | `setFloatStrategy` | external | One-time, deployer-only binding of the Yearn float strategy allowed to call `putFloat`/`drawFloat` | KEEP | |
| 532 | `setFactory` | external | One-time, deployer-only binding of the `ViFiFactory` allowed to call `registerCurrency` | KEEP | |
| 542 | `setRouter` | external | One-time, deployer-only binding of the router allowed to call `expansion`/`contraction` | KEEP | |
| 553 | `setAdapter` | external | One-time, deployer-only binding of the AYC venue adapter the core's idle dollars are held in | KEEP | Mirrors the `adapter` storage var; renaming the setter alone would break that pairing |
| 604 | `expansion` | external (`onlyRouter`, `notTerminated`) | Canon's P1 entry: skims `gamma`, mints both VARQ legs, swaps all minted R forward, pays `to` all the F | KEEP | Canon's own operation name (§5.1 "Expansion", `:291`). Citations `:294-303` and `:371` verified |
| 708 | `contraction` | external (`onlyRouter`, `notTerminated`) | Canon's P2 exit: buys back Definition 7's `Delta^opt_R` with part of `exitF`, exercises it, pays net USDC | KEEP | Canon's own operation name (§5.2). **Docblock citation is wrong**: it cites `core-maths.md:294` for "Definition 7"; `:294` is §5.1's P1 entry prose and Definition 7 is at `:331`. `:345-351`, `:355`, `:357`, `:359`, `:371` all verified correct |
| 766 | `putFloat` | external (`onlyFloatStrategy`) | Pulls `amount` USDC from the float strategy into the protocol and credits the float `A_U` | KEEP | |
| 793 | `drawFloat` | external (`onlyFloatStrategy`) | Pays `amount` of the float `A_U` back to the strategy, capped at `maxDraw()`, liquidating AYC if needed | KEEP | |
| 832 | `pushToHub` | external (`notTerminated`) | Canon's float leg `A_U -> H_U`: commits float to one VFE's hub; no USDC moves and `navL()` is unchanged | KEEP | `:417` (float-leg row) and `:605` (allocator actor) verified |
| 858 | `pullFromHub` | external (`notTerminated`) | Canon's `H_U -> A_U`: returns one VFE's undeployed hub to the float — the access invariant's sole door | KEEP | `:417` and `:423` ("returns to the float solely via `H_U -> A_U`") verified verbatim |
| 934 | `addDepth` | external (`notTerminated`) | Canon's P7 `H_U -> XYZ`: hub mints a parked VARQ pair, then the largest balanced slice enters the vpAMM | KEEP | Canon spells the op `addXYZ`/`removeXYZ` (`:385`), but `Depth` is clearer English for the same row and breaks no rule. `:406`, `:603`, `:608`, `:236` verified |
| 1010 | `removeDepth` | external (`notTerminated`) | Canon's P8 `XYZ -> H_U` (deployer door): turns `rOut` R back into hub dollars, parked book drained first | KEEP | `:407`, Definition 8 at `:379`, removal bound at `:385`, E-8 guard (a) at `:409` all verified |
| 1032 | `_removeDepth` | internal | P8's body with the gates lifted off, shared by `removeDepth` and `realizeForLoss`: balanced pull then exercise | KEEP | §3 internal mutator, leading `_` — conformant |
| 1102 | `deployHubToHeadroom` | external (`notTerminated`) | Canon's P6 `H_U -> C_U`: deployer moves `d` hub dollars into this VFE's convergence purse `C_U` | `deployHubToCU` | The file names ONE quantity two ways: the public view is `cU(id)` (line 3251, which just calls `_headroom`), canon's symbol is `C_U` (`:72`), and "Headroom" appears nowhere in canon. §3's domain-math rule points at the symbol. Canon's own name for this row is `deployHUtoCU` (`:420`). Paired decision — see next row |
| 1137 | `convertExcessHeadroom` | external (`notTerminated`) | Canon's P5 `C_U -> H_U`: permissionless harvest of escrow above `RR^max * S_R` back to the hub | `convertExcessCUToHub` | Same `C_U`/"headroom" split as above, plus the current name names neither end of the move; canon's is `convertExcessCUtoHU` (`:419`). If the user keeps "headroom", the consistent fix is the opposite direction — rename `cU(id)` — but the two spellings cannot both stay. Blast radius of the pair: these 2 externals, `_deployToHeadroom`, `_headroom`, and errors `HeadroomWithinCap`/`HeadroomNegative` |
| 1174 | `deployIdle` | external | Deployer-only: sends `amount` of idle USDC into the AYC venue and books the venue's rounding against `A_U` | `deployIdleToAyc` | Weakest of the three proposals. It sits beside `deployHubToHeadroom`, which names both ends of its move; alone, `deployIdle` names neither what is deployed nor where it goes, and "idle" is not a canon term. Drop this one first if the rename budget is tight |
| 1225 | `registerCurrency` | external (`onlyFactory`) | Factory-only: publishes the registry entry and executes canon's whole P0 genesis ledger (Definition 10) | KEEP | Reads as bookkeeping while the body draws the float, mints `F_0`/`X_R`, opens the v4 position, pays the Issuer `W_F` and runs the P6 buffer deploy — but that IS what registration means at the factory/core seam (D14/D16), and the name is load-bearing in `DESIGN-createCurrency.md`. Not proposing; flagging that `registerAndSeedCurrency` is the honest name if the user wants it. `:596` (P0 row), `:566` (Definition 10), `:605` verified |
| 1494 | `realizeForLoss` | external | Canon's stage 3a: pulls P8 depth pro-rata to each live VFE's liquid capacity until the residual is met | KEEP | `:429` (stage 3, "pro-rata across all VFEs' liquid realizable capacity") and the `z* + r*` gauge at `:774` verified. Note only: its two refusals are `ForcedRealization{Required,NotRequired}` and the emitted event is `Realized`, so three vocabularies name one door. Not misleading, so not proposed |

## Modifiers and constructor in the same range (not `function` declarations)

| line | name | vis | what it does | proposed | reason |
|---|---|---|---|---|---|
| 438 | `onlyFloatStrategy` | modifier | Caller gate: only the bound Yearn float strategy passes (`putFloat`, `drawFloat`) | KEEP | |
| 445 | `onlyFactory` | modifier | Caller gate: only the bound `ViFiFactory` passes (`registerCurrency`) | KEEP | |
| 454 | `onlyRouter` | modifier | Caller gate: only the bound router passes; runs before the body so an unbound core says `NotRouter` | KEEP | |
| 491 | `notTerminated` | modifier | Subject gate: refuses all eight operating doors onto a VFE that Theorem 2 has closed | KEEP | Deliberately not `only*`-shaped: `only*` tests `msg.sender`, this tests the subject the call names. Eight doors confirmed by grep: 604, 708, 832, 858, 934, 1010, 1102, 1137 |
| 509 | `constructor` | — | Pins USDC, the v4 `PoolManager` and `PositionManager`, the deployer, and `RR^max` (floored at par) | — | |

## Citation audit (claims I opened and checked)

Verified correct: `:72`, `:89`, `:107`, `:147`, `:149`, `:154`, `:236`, `:294-303`, `:345-351`,
`:355`, `:357`, `:359`, `:371`, `:377`, `:379`, `:385`, `:406`, `:407`, `:409`, `:417`, `:419`,
`:420`, `:423`, `:429`, `:546`, `:566`, `:596`, `:601`, `:602`, `:603`, `:605`, `:608`, `:774`,
`:848`.

Wrong:
- **line 627** (`contraction` `@notice`): "`core-maths.md:294` Definition 7" — Definition 7 is at `:331`; `:294` is §5.1's P1 entry prose.
- **line 208** (`EPSILON` constant, out of function scope): "Canon's `epsilon` from I2 (`core-maths.md:231`)" — `:231` is a blank line inside a fenced block; I1 is at `:229` and I2 at `:233`. `_lambda` (line 2912, out of scope) repeats `:231` for I2.
