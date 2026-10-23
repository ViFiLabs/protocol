# Termination — the doors, the process, the claims

*Extends [`DESIGN.md`](DESIGN.md) and stacks on [`DESIGN-governance.md`](DESIGN-governance.md).
Decisions continue at D89.*

## Why

A currency can die on `main` and nobody can collect afterwards. `TerminationLib.terminate` runs
canon's Theorem 2 — final mark, rate lock, balanced unwind, the vault's collapse to the float —
and then two of the three claims sit in the closed VFE with no function to pull them. The
library's own header says as much: one door built of canon's three, stages 4 and 5 and the claim
paths still owed.

This milestone delivers the module whole: the three doors canon defines, one process behind
them, and the three claims that follow.

## The shape, in canon's own terms

Canon splits termination in two, and the split is the design: **"One exit, three doors."** The
doors decide *whether* to terminate. The exit freezes the mechanics and pays the claims.

Within the exit, two things behave differently and must not be conflated. The **close** is
atomic and protocol-driven — canon calls it "a final touch" — and if any part fails the whole
thing reverts. The **claim window** is indefinite and holder-driven: the rent and fiat claims sit
static, with no deadline, no decay and no re-pricing, until someone pulls them. A broken close
reverts, which is loud and safe. A missing claim path strands value silently in a currency that
is already closed, which is `main` today.

## Decisions

| # | Decision | Why |
|---|---|---|
| D89 | **`terminate` names the process, not a door.** `TerminationLib.terminate` is the marking, freezing and unwinding. Nothing else in the protocol is called `terminate` | User ruling, 2026-09-18. The name was carrying three meanings at once — the governance door, the shared effect, and the lifecycle event — which is what made the original two-armed function hard to read. Canon prints `terminate` as the governance door's name (vificore-tech-spec section 7.3); this milestone departs from that deliberately, for the same reason |
| D90 | **Doors are contextual verbs upon Termination**: `_forceTermination`, `declareTermination`, `enforceTermination` | User ruling, 2026-09-18. Read together the three names carry the governance story without opening them: *forced* (nobody chose it, nothing can stop it), *declared* (two roles chose it), *enforced* (a rule came due, anyone may push it through). `cosignTermination` already followed this convention, so the grammar was half-established. It also replaces canon's `foreclose` for the θ door |
| D91 | **Claims are `claim` plus what is claimed**: `claimFiat`, `claimRent`, `claimBook` | User ruling, 2026-09-18. Doors read *why termination happened*, claims read *what is being claimed*, so each family mirrors the other's grammar. This drops canon's spec names, `claimLocked` (vificore-tech-spec section 7.3) and `collect` (section 9.5). `claimFiat` loses the hint that it settles at the locked rate, so that fact moves into its NatSpec |
| D92 | **The three doors funnel through one internal entry, `_runTermination`** | `TerminationLib.terminate` takes six arguments and returns two, and `aU` is returned rather than written because Solidity cannot pass a storage reference to a value type. The library's header states the hazard: "A dropped return compiles, type-checks, and silently strands the whole vault take." Three call sites would be three copies of that write-back, each able to lose the vault's whole share without reverting, plus three copies of a six-argument external call against 2,799 B of margin. One internal entry is also the repo's own `onlyX` → `_onlyX` convention (AGENTS.md §6) |
| D93 | **The collateral door has no external entry.** `_forceTermination` is internal and fires from `realizeForLoss`, skipping rather than reverting | Canon gives that door no entry point: it "has no entry point at all: the forced-realization stage of `mark`'s negative branch" (vificore-tech-spec section 7.3), and the stage is "mandatory and unvetoable". Today it is an external arm anyone may call, and `realizeForLoss` records a shortfall without closing anything, so an operator must notice and call again per currency. Moving it inside the raise matches canon and removes a permissionless external — which matters, because the `rho`-skew finding below is atomic only while a permissionless door can be called in the same transaction as a swap. As an internal door its preconditions become conditions: a door that reverted would revert the whole sweep |
| D94 | **`claimFiat` is a direct call, not a lock-plan operation** | Canon makes it a "lock-only delta primitive… the one lock-plan operation live on a terminated currency" (vificore-tech-spec section 7.3). `main` has no flash accounting at all — no `unlock`, no `unlockCallback`, no transient storage — so the canonical shape has nothing to attach to. It settles USDC directly and returns the amount. Recorded as a divergence, not an omission |
| D95 | **`claimRent` needs accounting that does not exist yet, and it spans two contracts** | `bU` accrues per currency (`MetaVifi.sol:1176`), but canon's rent claim is `claimable_i = g_i·a_B − d_i` (core-maths section 5.7, the rent paragraph), and neither the accumulator `a_B` nor the per-holder debt `d_i` exists. The shares `g_i` live in `SSAMMHook`, not the core. So the claim needs new state in `MetaVifi` and a read of the hook's share ledger |
| D96 | **`claimRent` carries no lifecycle gate** | Canon makes rent status-invariant: live rent while active, residual rent after termination, because the fee accrual freezes at the flip and `bU` survives the unwind, excluded from the vault's take (vificore-tech-spec section 3.4, `collect`). So it sits in the claim family by grammar while not being an exit function. It is pause-gated, because it is a USDC outflow |
| D98 | **The mark sits before the rate lock at every door — after #180 removed the refusal that made that impossible** | The collateral door's precondition *is* `markYield`'s refusal condition: both resolve through `_impairmentResidual`, and `WaterfallLib`'s own docblock says the number the door tests against "is also the number `markYield` reports as `vaultClaim` when it refuses". So a mark ahead of the lock reverts exactly when that door is open, and only then — measured, 14 passed / 39 failed in `Termination.t.sol`, almost all `ForcedRealizationRequired`. Canon does not meet this because canon's mark escalates into realize-then-close rather than reverting ("fires inside `mark`'s negative branch"); ours reverts, which is the open question below. **The error's provenance, since it matters for how much of D98 survives:** the audit's section was headed "mark first", while its evidence line read `markYield straight after terminate ok? true`. The heading was encoded here and the output was not. The measured $1,052.63 junior-first absorption came from marking *after* the touch | Audited on this branch: nothing on the termination path marks. `MetaVifi.terminate`'s body is three statements — read the flag, evaluate a guard, call the library — and neither it nor `TerminationLib.terminate` calls `markYield`, while three canon sources put the mark ahead of the lock (the opening of core-maths section 10, mechanism-mechanics/termination.md Layer 4, vificore-tech-spec section 7.3). **The omission decides who eats the loss**: the touch ends `aU += vaultTake`, `maxDraw()` returned `aU` outright, and `drawFloat` bounded on `maxDraw()` alone. Mark and the Vault absorbs, `navL` ~$100,988 → ~$1,052, canon's junior-first ordering; draw first and the Vault leaves with ~$100,488 and the later mark finds nothing to book. **The resolution was not an ordering inside the shared entry, until #180 made it one.** The first fix put the mark on the two doors that fire while the protocol is solvent and left the forced door to the write-down `realizeForLoss` performs as it raises, with `maxDraw()` bounded by custody so the float could not leave with an unbooked take. **#180 then removed the obstacle rather than working around it**: `WaterfallLib.markYield` reports its shortfall and escalates into the raise instead of reverting, so a mark can no longer refuse, and the mark now sits in `_runTermination` ahead of the rate lock at **all three doors**. The two external doors no longer carry their own mark. The escalation seam is in `MetaVifi`, not the library: a delegatecalled library reaching back into its caller's raise would invert the dependency. Measured after #180: one `realizeForLoss()` at the audited state leaves the gap at **one raw unit** — the exercise's own 6-dp residue — which the next mark books, ending at the same `navL` ~$1,052.63 the three-transaction shape reached. What no ordering fixes is an impairment past the whole Vault claim: **3,894.74** stands, for canon's stage 4 (Beta) and stage 5 (the fiat write-down), neither of which this build has (#184) |
| D97 | **`claimBook` wraps a path that already works** | The Guarantor's in-kind claim is not missing on `main`: `SSAMMHook`'s removal path is gated only on the caller's own share balance, with no status read and no core coupling, so a Guarantor can already burn shares for their pro-rata slice of both reserves at any time, including after termination. Canon's gap — its release branch sits behind `whenActive` — does not transfer, because our book lives in the hook rather than the core. `claimBook` gives that path a name of our own; it adds no capability |
| D99 | **The θ door measures and closes in one function.** `checkpointTheta` is folded into `enforceTermination`, which reports an outcome on four arms and reverts on none | User ruling, 2026-09-18. The measurement was split out because R4 puts the cure clock at a *measured* breach, and a door that measured and then reverted would unwind the checkpoint it had just taken — a revert cannot write. That is the same mistake `markYield` made, and #180 had just corrected it: a refusal where a report belonged. So the fix is the correction applied again rather than a second function. It also removes a **fourth category** from a taxonomy set at three — `checkpointTheta` was neither a door, nor the process, nor a claim, but a door's evidence half — which is what put the count at eight. Arms: `Sound` means no record is open, `Checkpointed` starts the clock at a measurement this call commits, `Curing` is the issuer's window and not a refusal of the caller, `Closed` marks first through `_runTermination`. #276 (D114) moved the measurement to a breach clock: the record opens at the write that pushes theta below the floor, a recovery clears it only after it holds for a full grace window, and `Checkpointed` now fires only when no write opened the record first. **Idempotence is load-bearing and was not part of the ruling**: without keeping the first timestamp, any passer-by could hold the cure window open forever by calling once a day, so the fold would have shipped a denial of service. It is pinned by a test with the caller holding no role. The outcome is a return value rather than an event, because the terminal arm already emits `Terminated` and the other three are readable from `thetaBreachedAtOf(id)` at any block — what is missing is a log of the *moment*, which is #186's gap and belongs there rather than solved twice in two shapes. Retires `NotBreached` and `GraceWindowOpen`, and saves 60 B |
| D101 | **The terminal rate-lock writes `D = P_R + rho`, and canon's "last accepted `O_R`" names the mechanism rather than a competing quantity** | User ruling, 2026-09-18, closing protocol_design_docs#153. The two passages looked like a conflict: the opening of core-maths section 10 and Definition 9b (section 5.6) say the locked rate is the last accepted `O_R`, "never the latest print", while Definition 4 (core-maths section 3) makes the settled claim `V_F(W_F) = W_F/D` with `D = P_R + rho` and Theorem 2 Step 2 (core-maths section 10) settles that claim at "the locked rate". **The bridge is that `P_R` cannot move on its own.** `P_R = S_F/S_R` moves only through a mint, and a mint prices off `O_R` (the P7 row, core-maths section 5.3); contraction is rate-neutral outright, Proposition 5 (core-maths section 5.2). So freezing `O_R` freezes `P_R`, and at a termination the doors are shut anyway so no mint can occur at all. Proposition 7(i) (core-maths section 5.8) is the two readings meeting explicitly: genesis holds "with `P_R = O_R` exactly and `D = O_R + I_R = FMR`". **No canon change, no code change** — `lockedD` stays `pR(id) + rho(id)`. The tech-spec §7.3 `lockedRate = pR` reading remains drift and remains wrong, since it drops the `rho` term. **What the ruling was worth, for the record:** on a 250,000 USDC genesis at Base mainnet rates, `W_F/D` is 25,000.00 against `W_F/P_R` at 26,250.00 — 1,250, or 4.76%, exactly the seeded premium, and `D` is the conservative direction because `S_R` left standing (26,250) then exceeds what the claim pays. **It does not close #178**: Def 9b's "never the latest print" is a manipulation property independent of which quantity is locked, and `rho` is still a spot read an outsider can skew before the touch |
| D102 | **The rent accumulator's index lives in the core and its debts live in the hook** | Canon's `claimable_i = g_i*a_B - d_i` needs a checkpoint at the instant a share balance changes, and only `SSAMMHook` observes those instants (`_mint` `:277`, `_burn` `:384`). **The bypass is what settles it**: a Guarantor can burn shares straight through v4's `PositionManager`, so a checkpoint in `claimBook` would be optional in practice and the hook's own mint and burn are the only chokepoints both routes traverse. So `rentPerShare` stays in `MetaVifi`, written on the fee path where `_splitFee` already reads `totalShares()` (one SSTORE, no new external call), while `rentDebtOf` and `rentPendingOf` sit in the hook beside the `shares` write they checkpoint — **no callback at all, because it is the same contract**. The hook staticcalls the core's `rentIndex(bytes32)`; the core reads the hook at claim time. **The push-callback shape was rejected**: the debt SSTOREs would land in the core's storage and the core would need a hook-to-id reverse mapping it does not have, so it is more core bytes for the same gas. **The checkpoint CREDITS pending rent rather than re-basing the debt**, and that is not an optimisation: fees stop at the touch so the index freezes, but `claimBook` keeps moving balances against it, so a re-base alone would pay a Guarantor who burned out `0*index - d_i` and destroy their accrued rent — D96's status-invariance failing in the one state D96 is about. **Measured cost**, A/B against a build with the checkpoint removed: +29,755 gas on a Guarantor's first add (13.3%), +12,657 on subsequent adds, +13,043 on removes. 20,000 of the cold figure is the zero-to-non-zero SSTORE of the debt row, which any correct per-holder accumulator pays once per holder per pool. Accepted rather than shaved: the only cheaper shape is a lazy catch-up at claim time, which splits pre-change accrual across the post-change share set, and the ~7k of reads is recoverable only by inverting the seam and putting a core-to-hook call on the fee path, moving a once-per-holder cost onto every fee-bearing swap. The hook learns its core through a **one-shot binder called by the factory**, not a constructor argument, which would have moved the mined CREATE2 initcode through `Deploy.mineSsammHook`, `03_CreateCurrency` and the factory's hook check; `_mint` and `_burn` revert while unbound, a guard that earns its place because an unbound hook is reachable and a share change in that window silently corrupts the accumulator for every later holder. **Known and bounded:** `shares[address(0)] = MINIMUM_LIQUIDITY` accrues rent nobody can claim, `betaShare * 1000 / S_G` raw units; a *small* book is what would make it bite, not a large one, and the named fix is subtracting `MINIMUM_LIQUIDITY` from the denominator (taken in D118) |
| D103 | **`claimBook` carries no status gate, and names a path that already existed** | D97 anticipated this and the implementation confirms it: the hook holds no view of the core's lifecycle and needs none, because the reserves it pays from are the Guarantor book's own property and no part of the escrow partition. What returns after a close is the corpse — the fiat leg as it stands, canon's "no conversion, no make-whole, no valuation of the corpse token by the protocol" — and what that leg is worth is whatever `claimFiat` settles it at, which is a different claim by a different party. It is a named wrapper over the base's own removal sequence rather than a new capability, and **that claim is asserted rather than asserted-in-prose**: two matched holders, one leaving through `removeLiquidity` and one through `claimBook`, collect the same two legs to within a wei, with the tolerance directed (`assertGe`) because the residue the first burn floors stays with the pool. Three of the base's removal checks are deliberately absent, each argued at its line: no deadline, since the caller names no price and there is nothing to be held hostage over; no slippage bound, since a pro-rata claim on current reserves is not a quote and a minimum would only let a Guarantor refuse their own book; and no `PoolNotInitialized` read, since a share cannot exist on an uninitialized pool, which is AGENTS.md section 11's rule and `InsufficientShares` is what actually answers a caller with nothing |
| D100 | **`theta_min` is per-VFE, and its bounds move from the contract into `config.toml` — reversing D77 for this setting** | Canon forces the first half: θ is not scale-invariant, so genesis sits at `theta = 1` by construction, one reference-scale expansion already takes it to ≈ 0.16, and the floor "must be chosen against growth dynamics — small, single-digit-percent scale — never against the genesis reading of 1" (core-maths section 5.7, exit clause 3). A currency that grows fast and one that barely moves cannot share a number. It lands in `thetaMinOf`, a **mapping and not a `Currency` field** (D82: the struct is copied on both swap legs and no swap path reads θ). **The second half is a deliberate departure and is not derivable from D77**, which says config may tighten a compiled ceiling and never loosen it. Here the bounds themselves — `theta_min_floor` and `theta_min_ceiling` — leave the contract for `config.toml`, on the user's standing objection that a "max" hardcoded in the contract instead of sitting beside the setting it bounds is the wrong shape (the same ruling that moved `max_pause_duration` and `allocator_defend_cap_bps`). **The ceiling also changed value, because the compiled one did not do its stated job**: `MAX_THETA_MIN` was `0.5e18`, three times the post-first-expansion reading and five times canon's band, so a deployment could set a promise every currency breaches after one expansion — precisely the standing eviction notice the old comment claimed the ceiling prevented. It is `0.10e18`, the top of canon's single-digit-percent band; the floor stays `0.01e18`, canon naming none. `grace_window` stays protocol-level: a cure period is a fairness policy about how long anyone's broken promise may stand, not a property of one currency's growth curve. Costs 273 B |
| D127 | **The touch cancels the parked R and releases its mark to the float; a claim burns only the holder's fiat.** `TerminationLib.terminate` burns all of `Z_R` and the residual `Z_F` after the exercise, sets `S_U` to the user claim `ceil(W_F / lockedD)`, and adds everything above it to the Vault's take. `claimFiat` pays `d_F / lockedD`, burns no R, and moves neither `A_U` nor `nav()`. `navWad` skips a terminated entry | User ruling, 2026-10-08 (audit finding 8): **option (b), release at the touch**, the literal canon. The opening of core-maths section 10 partitions the escrow at the touch into the Vault's share, the rent and the user claim, `NAV_LP` includes `V_R(Z_R)` (section 10, the claims at termination), and Step 2 says the parked `Z_R` "cancels in the final partition at its mark" (Theorem 2, Step 2); the P8 guard in section 5.3 names termination cancellation beside exercise-with-fiat as the only ways `Z_R` may leave. **The old rule left `S_U = S_R` and released `V_R(Z_R)` claim by claim** (each claim burnt R at `P_R` and surfaced `V_R` of it as headroom). No door moved that headroom to `A_U` — `convertExcessHeadroom` and `pullFromHub` are `notTerminated`, and the gain mark and #255's loss ladder skip closed entries — while `navWad` counted it, so vifiUSDC priced shares off dollars it could never draw. Worked example: `W_F = 1000`, `P_R = 4`, `rho = 1`, `lockedD = 5` leaves $50 permanently in the closed `S_U`; on the 250,000 USDC fixture it is 500.00 per currency. **Option (a), release on each claim, was rejected** because it strands the Vault's share tied to fiat nobody ever claims: that slice never meets a claim to release it. **Rounding:** the user claim is ceiled, the one partition leg that does not favour the protocol, because it is senior and each claim floors, so the claims over any split of `W_F` never outrun the escrow; the Vault gives up under one raw unit. A claim over the escrow (only by the ceiling's unit, at `rho ~ 0` or a dust `W_F`) releases nothing and keeps `S_U`; `ClaimExceedsEscrow` still bounds every claim. **Consequences:** `S_R` is the pool's stranded wei after every termination, so each reader that divides by it was audited: `_marks` and the lens answer for a closed entry by name (zero, `lockedD`, or `CurrencyTerminated`) rather than panic, and the `_absorbStage`/`_vaultClaimTotal` skips now hold seniority, since `S_U - S_R` on a closed entry is the whole user claim. `Claimed.rBurnt` stays in the event and emits 0 (deprecated by annotation, AGENTS.md section 12). Canon needs no change |

## The seven functions

```
DOORS

  MetaVifi.realizeForLoss()                      permissionless, pause-exempt (unchanged)
    ├─ AirlockLib.removeDepth(...)               the raise, stage 3a
    ├─ WaterfallLib.absorbStage(..., HubUsd)
    └─ MetaVifi._forceTermination(id)            NEW · internal · no modifiers
         └─ skips unless share > liquidCapacity(id)
              └─ MetaVifi._runTermination(id)

  MetaVifi.declareTermination(id)                RENAMED from terminate
    modifiers: onlyCuratorWithGuardianCosign(id) NEW · notTerminated(id)
    precondition: cosignedAtOf[id] != 0
    └─ MetaVifi._runTermination(id)

  MetaVifi.enforceTermination(id)                NEW door (canon: foreclose)
    modifiers: notTerminated(id) · whenNotPaused(id) · no role gate
    precondition: thetaBreachedAt != 0 and grace elapsed net of paused time
    └─ MetaVifi._runTermination(id)

  MetaVifi.cosignTermination(id)                 exists · Guardian · arms the declared door

THE PROCESS

  MetaVifi._runTermination(id)                   NEW · internal · no modifiers
    └─ TerminationLib.terminate(poolManager, positionManager, c, id, aU, dMark(id))
         └─ CoreLib.assertRLocation(poolManager, c)
    the mark's placement is per door, not here — see D98 and the open question

CLAIMS

  MetaVifi.claimFiat(id, fiatAmount)             NEW · whenTerminated(id) NEW modifier · no pause gate
  MetaVifi.claimRent(id, holder)                 NEW · whenNotPaused(id) · no lifecycle gate
  SSAMMHook.claimBook(...)                       NEW name over an existing path
```

Two new modifiers: `whenTerminated(id)` and `onlyCuratorWithGuardianCosign(id)`.

## What each door asserts

| Door | Assertion | Who decides | What can stop it |
|---|---|---|---|
| `_forceTermination` | The reserve is gone and the raise could not cover it | No one; it follows from the mark | Nothing — canon's mandatory, unvetoable stage |
| `declareTermination` | A fact outside the books ended the corridor | Curator, on a recorded Guardian co-sign | The co-sign itself |
| `enforceTermination` | The convertibility promise is broken and stayed broken | A rule: measured breach through the grace window | Backfill that cures it; a pause, which tolls rather than consumes the window |

## Dependencies and open rulings

**The rate lock does not block the claims.** `claimFiat` divides by the `lockedD` the process
already stored, so it is correct by construction whatever that value is. Canon's three-way
contradiction over what should be locked — the protocol rate, the last accepted oracle rate, or
`D = P_R + ρ` — bears on the *process*, which is already built and already locks `D`. It still
needs a ruling, and canon needs the same-commit amendment, but it does not gate this work.

**`enforceTermination` cannot compile without two values.** θ_min and the grace-window length are
unratified ⚑ addenda awaiting the contracts sitting (core-maths section 5.7, exit clause 3; overview-tech-spec section 9.1, the cap table). They
enter as config inside compiled bounds, the pattern D77 established, with provisional values
recorded as provisional. The mechanism is value-agnostic; only the numbers are pending.

**The grace clock starts at the measured breach.** R4, 2026-07-28, superseding `core-maths`'s
forecast form. Since #276 (2026-10-19) the breach is measured at the write that pushes theta
below the floor, and the clock adds up the time below the floor. Pending cooldowns are never
consulted. A backfill cancels a pending foreclosure once it holds for a full grace window.
Paused time that overlaps a stretch below the floor tolls the window.

**The security dependency, which is the real one.** `lockedD` is `dMark(id)` = `pR + rho`, read
at the moment of the touch. `rho` is a spot price on a hookless public pool, and an audit of this
branch showed it is movable by a swap settled through v4's `mint` path — which moves no tokens,
so `CoreLib.assertRLocation` does not fire. Measured on one state: `rho` 4.2×, `lockedD` +15.25%
written once and forever, the vault underpaid by $15,110 left stranded in `sU` backing R the
protocol does not hold. Every claim then divides by that denominator. **This exists on `main`
and predates both this milestone and #172.** Building claim paths over a manipulable lock is
building on sand, so the module's claim half should not land before the mark is sound. The fix's
shape — derive the mark from the position rather than spot, or gate the pool — is being costed.

**Closed since.** [Issue #178](https://github.com/ViFiLabs/protocol/issues/178) is closed. The pool
is no longer hookless: `vpAMMHook` admits swaps and liquidity only from the core
(`DESIGN-varq-v4-surface.md` D108, D130), so an outsider cannot move `rho` before the touch.

**A second defect the mark's placement does not close.** Marking inside the process removes the
ordering race, but `maxDraw()` still returns `aU` outright and `drawFloat` still consults no
custody bound. Post-touch that read overstated `value(AUM)` roughly ninefold in the audited
state, with the senior escrow standing behind it. `DESIGN.md:948` records the reassurance that
"`availableWithdrawLimit` is bounded by `maxDraw() = aU`, and no swap moves `aU`" — true about
swaps, silent about the touch, which moves `aU` by the whole take. Bounding the float boundary
against custody is a change to the vault seam rather than to termination, so it is named here
and not built here.

**Measured wrong the first time, and the error is worth keeping.** This paragraph used to read
"the forced door closes with about half the loss still unbooked", and called #180 a correctness
blocker on that basis. The measurement behind it stopped one transaction too early: it read the gap
immediately after the raise and never asked what the next `markYield` does with it.

It books it, exactly. At the audited state the gap `M_U - value(AUM)` is 99,935.37 before the
raise; the raise realizes 48,917.37 and leaves 51,018.00 — and then a single `markYield` absorbs
that whole remainder junior-first, taking the float from 51,570.63 to 552.63, landing `M_U` on
`value(AUM)` to the unit and `navL` at 1,052.63, which is canon's junior-first ordering. The
residual was unbooked for exactly one transaction, and `maxDraw()`'s custody bound already reported
the post-mark float, 552.63, *during* that window — so the window was never a window in which the
float could leave. The `unrealized` under-reporting claim fell with the same measurement: the
number reports the remainder past the Vault claim, and the float covers that remainder here.

**What the error was, since a doc that quietly loses a wrong claim teaches nobody.** A revert
between two permissionless steps is a HANDOFF, not a fault detection. `markYield`'s refusal was
saying "I cannot cover this from the ledger, go raise it", and reading it as a dead end is what
produced the over-claim. Reading it correctly is also what shrank #180 enough to land here: see
Task 3b in the plan.

**The state that genuinely does not book is a different one, and #180 does not close it either.**
An impairment past the whole Vault claim — every venue closed, every gauge flat, the float and all
three escrow stages spent — leaves 3,894.74 that nothing in this build can absorb (2,894.74 since
D127: the closed entries' parked marks now reach the float, where the junior claim absorbs them). Before #180 that
state reverted forever; it now reports forever. It belongs to canon's stage 4 (Beta, `B_U`) and
stage 5 (the fiat write-down), neither of which exists here: **#184**, whose entry point is the
case B limitation test in `test/Termination.t.sol`, written to be inverted once those stages land.

**Two behaviour changes the split carries, both deliberate.** A VFE the apportionment asks nothing
of now closes alongside one asked past its gauge, because the door runs after the sweep and the
sweep flattens the denominator — but only when the raise needed everything, which is canon's
zero-capacity arm rather than over-termination. And `registerCurrency` now refuses a genesis while
an unbooked impairment exceeds the float, which is outside this module's brief but is the right
refusal: do not open a venue while insolvent.

**Closed since:** whether `markYield` should escalate rather than reverting, which is what canon's
"fires inside `mark`'s negative branch" actually asks for. It does now — #180, Task 3b, and D98
above carries the measurement.

**Also closed:** what the terminal rate-lock writes. Ruled 2026-09-18 as D101 above —
`D = P_R + rho` is the quantity, canon's "last accepted `O_R`" is the mechanism that freezes it,
and the two were never in conflict. The claims are no longer gated on it.

**Still open:** door precedence when two are due at once, which canon nowhere specifies and
vificore-tech-spec section 7.3 defers to a spec never written. And **#178**, now the sole correctness gate on the
claims: Def 9b's "never the latest print" is a manipulation-resistance property independent of
which quantity is locked, and `rho` is a one-block spot read on a hookless public vpAMM that an
outsider can skew before the touch. **The exposure is unbounded upward and its published figure is
not a ceiling.** The audit measured one state: `rho` pushed 4.2x, giving `lockedD` +15.25% and the
vault underpaid by $15,110. That 15.25% is a consequence of that one push, not a property of the
attack: since `D = P_R + rho`, a `k`-fold skew on `rho` moves `D` by `(k-1) * rho/D`, and `rho/D`
is only about 1/21, so the pass-through is damped but the input is not bounded. A constant-product
pool with no hook admits any `rho` an attacker can fund, and the ERC-6909 `mint` route lets them
keep the claim and unwind afterwards. Worked on a 250,000 genesis: `rho` at 4.2x pays the senior
claimant 21,694 of 25,000; at 10x, 17,500; at 100x, 4,375. **Downward is bounded and that bound is
Proposition 1**: `rho >= 0` gives `D >= P_R`, so the claim can never exceed `W_F/P_R`, which is
exactly `S_R` -- the over-collateralization is the defence, and there is no matching one on the
upside. The claims can now be *written*; #178 is what makes the number they divide by trustworthy.

**Closed since.** [Issue #178](https://github.com/ViFiLabs/protocol/issues/178) is closed, so it no
longer gates the claims. `vpAMMHook` admits swaps and liquidity only from the core
(`DESIGN-varq-v4-surface.md` D108, D130). The vpAMM is not a hookless public pool, and an outsider
cannot skew `rho` before the touch.
