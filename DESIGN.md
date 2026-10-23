# POC: renting the protocol

This file is the record of the POC milestones (M1-M9). Later design notes and the code
supersede parts of it; a superseded decision carries a marker that names its successor.

> Design spec for the rented-infrastructure POC, built on branch `poc/external-infra`.
> Milestones 1, 2 (M2a-M2e), 3, 4, 5, 6, 7, 8 and 9 are delivered; the round trip works end to
> end, the airlock buckets are split, an impairment past the Vault claim realizes depth pro-rata
> out of every VFE, a VFE that cannot carry its share can be terminated exactly, and M9's
> collapse of the redundant surface put `MetaVifi` back under EIP-170 with the PR gate green.
> At the milestones, nothing was deployed: the POC lived as fork tests against pinned Base
> mainnet. A later Base Sepolia rehearsal is recorded in `deployments/84532.md`.

## Thesis

Every leg of ViFi that an already-deployed protocol can perform should be
performed by that protocol, not by code we write and audit. What survives that
subtraction is the protocol's irreducible core. This POC measures what survives.

The number to beat is `vifi-v4-hooks`, which implements the same protocol on
deployed Uniswap v4 in **5,820 LoC** of first-party Solidity. At the end of
milestone 1 this design's owned surface **measures 638 lines, 348 of them code**
(see "What we own"). **That 5,820 is a RAW line count and this 348 is a code count**
— the M7 recount below is the first to put both sides on one rule, and re-derives
every ratio in this document on it.

Divide those two and you get 17x, which is not the number. At **comparable
scope** this design would owe roughly **1,200 lines**: the 348 delivered, plus
the ~708-line async epoch vault it omits rather than rents, the ~78-line PSM
adapter and the ~80-line cooldown — all three sized under "Prior art". Against
5,820 that is still close to a **5x** reduction (5,820/1,200 ≈ 4.8), and unlike
17x it survives being quoted back at us.

> **Recounted at the end of M9: 1,586 code — and the constraint that has bound every recount
> since M7 is GONE. `MetaVifi` is legal, the PR gate is green, and the library-extraction
> milestone that D57 called a PREREQUISITE is not needed for deployability at all.** M9 changed
> no behaviour; it removed duplicated and over-exposed surface the M8-close audit found.
>
> **The whole arc, every row built and its exit code read by me** — `git archive <sha> src` into
> a scratch tree sharing this one's `lib/` and `foundry.toml` (neither changed across M9), then
> the buildspec's own command, `forge build --skip 'test/**' --sizes` (`buildspecs/pr.yml:49`,
> opened and confirmed to be exactly that line). The method reproduces the in-tree build of HEAD
> to the byte, which is what licenses the other three rows:
>
> | | commit | `MetaVifi` | EIP-170 margin | PR gate | `src/` code |
> |---|---|---|---|---|---|
> | M9 start | `479223c` | 26,603 | −2,027 | **exit 1** | 1,634 |
> | Task 1 — mechanical duplications | `8bc5240` | 25,131 | −555 | exit 1 | 1,587 |
> | Task 2 — the judgement calls | `8ea2ef1` | 24,596 | −20 | exit 1 | 1,586 |
> | **Task 3 — the over-exposed surface** | **`15b6f0d`** | **24,384** | **+192** | **exit 0** | **1,586** |
>
> **A 2,219-byte swing out of 48 net code lines.** Across the deployables the total is 3,721 B:
> `ViFiFactory` −465, `ViFiRouter` −289, `ChainlinkRateSource` −150, `SusdsAdapter` −148,
> `ERC4626Adapter` −148, `FT` and `RT` −109 each, `MetaVifiFloatStrategy` −84, `SSAMMHook`
> unchanged.
>
> **WHY it worked, because the mechanism is the transferable part: duplicated source multiplies
> into bytecode.** Task 1 removed **thirteen** code lines from `MetaVifi` and bought **1,472
> bytes** — 803 → 790 code, 26,603 → 25,131 B — because those thirteen lines were inlined at
> **five sites each**, so collapsing them deletes four compiled copies. That is ~113 bytes per
> source line at five-site duplication, and it is the number that made the extraction milestone
> unnecessary: three quarters of an overage that had grown for two milestones came off in the
> task with no judgement calls in it. The ordering — collapse before extract, before rename —
> paid for itself by a wider margin than it was argued for.
>
> **WHAT WAS REFUSED IS THE MORE USEFUL RECORD, and this is the part to read if only one part
> is read.**
> - **`_mintVpamm` / `_pushVpamm` was the audit's largest `MetaVifi` finding and the one
>   everyone expected to pay. It was built, measured, and reverted: the merge COSTS bytes.**
>   The audit's `existingTokenId == 0` sentinel measured **+441 B**, the explicit compile-time
>   `bool minting` **+77 B**, against a predicted −15 lines that measured −5. The cause is
>   specific and worth keeping: at `via_ir`, with one caller each, solc was **already inlining
>   and specialising the two originals**, so merging them asks the optimizer to undo the merge —
>   and the sentinel makes `minting` a *runtime* condition on the push path, dragging both the
>   `MINT_POSITION` and `INCREASE_LIQUIDITY` encodings plus the `nextTokenId()` call into a path
>   that can never reach them. The sentinel itself is sound (`PositionManager.nextTokenId = 1`,
>   verified at `lib/v4-periphery/src/PositionManager.sol:121`); it is simply not free.
> - **The whole AMM surface stays split, and the dispositive evidence is `_pullVpamm`, which
>   needs a SECOND flag.** Beyond `minting` it diverges on every axis: liquidity from ONE leg
>   (`getLiquidityForAmount0/1(rWanted)`) against both, `roundUp` inverted, no inbound transfer
>   at all, and `DECREASE_LIQUIDITY`+`TAKE`+`TAKE` against `INCREASE_LIQUIDITY`+`SETTLE`+`SETTLE`
>   with different param types in the same slots. A merged signature carries `rIn`, `fIn` and
>   `rWanted` with each branch using a disjoint subset — a function pretending to be three.
> - **`_bindOnce` was refused twice, in Task 2 and again in Task 3, and the reason is that a
>   revert's identity is behaviour.** Collapsing the four one-shot setters collapses **eight**
>   error selectors — `FloatStrategyAlreadySet`/`ZeroFloatStrategy`, `FactoryAlreadySet`/
>   `ZeroFactory`, `RouterAlreadySet`/`ZeroRouter`, `AdapterAlreadySet`/`ZeroAdapter`
>   (`src/MetaVifi.sol:219-229`) — into two, and **eight tests across four suites assert them by
>   name**. It was held in reserve for the last 20 bytes and is now moot: Task 3 closed the gap
>   without it.
> - **`ViFiFactory`'s shared price tail COSTS 1 line and 19 bytes** and was kept anyway, for the
>   one-home argument. It is the single collapse in M9 that pays nothing, and is recorded as one.
>
> **THE AUDIT WAS DIRECTIONALLY USEFUL AND QUANTITATIVELY UNRELIABLE, and the failure mode is
> not what it looks like.** **Fourteen findings were corrected by measurement** across the three
> tasks — five in Task 1, six in Task 2, three in Task 3 — including the arithmetic of four of
> Task 1's five findings, one finding that **cannot be built as written** (a contract's
> `internal constant` is not reachable as `MetaVifi.USDC_TO_WAD` from another file, solc 9582,
> so it became a file-level constant at `src/MetaVifi.sol:68`), and a proposed hoist that would
> have **changed which error a failed genesis reports**. But the miss that mattered was
> categorical rather than numerical: **audit-mv §4 enumerated `public view` FUNCTIONS and never
> scanned `public` STATE getters**, whose compiler-generated getters cost exactly the same
> selector and dispatch entry — and **every byte that closed the gap was in the category it
> skipped** (`positionManager`, `deployer`, `floatStrategy`: three state bindings, 212 bytes).
> Treat both audits' over-exposure sections as partial, not as a checklist worked through. The
> ABI figures below are read off the compiled artifacts, not summed from the findings.
>
> **THE GATE, and it is what makes "no behaviour change" checkable rather than asserted.** The
> suite went **439 → 440 passing / 30 suites**, and `git diff 479223c..15b6f0d -- test/` is **one
> file, 36 insertions, ZERO deletions, one new test function**. No existing test was edited in
> any of the three tasks. The one addition —
> `test/Termination.t.sol::test_terminationIsAnsweredBeforeTheDeployerGate` — pins an ordering
> **the refactor itself created**: ten copies of an inline `if (msg.sender != deployer)` check,
> written as the first statement of each *body*, became an `onlyDeployer` **modifier**, and a
> body-position check runs after every modifier while a modifier's position is a choice. On the
> five doors that also carry `notTerminated`, listing the new gate first would make a terminated
> currency report `NotDeployer` where it reports `CurrencyTerminated` today. Swapping the five
> killed **zero** tests before the addition and exactly **one** after. No existing test could
> have caught it: `Termination`'s refusal tests all call as the deployer, `Airlock`'s gate tests
> all call on a live currency, and only a stranger at a terminated door arms both gates at once.
>
> **THE STANDING CONVENTION M9 LEAVES BEHIND — the burden of proof is on the SPLIT, not on the
> merge.** If two separate functions gain nothing over one parameterised function, do not split
> them. Two functions cost more surface, more names, more review and more bytes, and Task 1 just
> measured how sharply duplication multiplies into bytecode; a split has to earn that. "The
> distinction is load-bearing" does **not** earn it — a parameter carries a load-bearing
> distinction perfectly well. **The operative test is the CALL SITE**: not "is the distinction
> important" but "does the split communicate it better than a well-chosen parameter does". **The
> mechanism is a `bool` with a named argument** — `_escrowTotal({liveOnly: true})` — and
> deliberately **not an enum**, whose type machinery buys nothing for a two-valued choice on a
> contract measured in bytes. This is a convention, not an anecdote: it flipped **two already-
> decided refusals**, which is the evidence for it. `_escrowTotal`/`_liveEscrowTotal` merged —
> and on the half nobody had examined, because `_escrowTotal()` was **silent** about terminated
> entries, so its scope had to be inferred from the *absence* of a prefix on a different
> function's name (0 bytes, −6 lines, both scopes independently mutation-killed with disjoint
> kill sets). The `FT`/`RT` shared base landed — −30 B per leg, 15 of 19 duplicated lines gone
> per leg. Two exceptions keep it from stampeding: a distinction the **compiler** enforces
> (`MetaVifi.Currency` holds `FT ft; RT rt;` as distinct types, which no parameter replicates —
> so `FT`/`RT` take a shared base, never one contract), and anything where merging moves
> behaviour, FRE-PI ordering, or a revert's identity.
>
> **NOTHING WAS DELETED. The surface was over-exposed, not dead.** Fourteen `public` state
> bindings across seven files became `internal` — **17 selectors off the deployed ABIs for 1,468
> bytes**, from a diff of fourteen substituted keywords with no docblock reworded and no code
> line changed. **Every one had an internal reader**, and each was mutation-tested for the
> converse property — is the binding still exercised through a real internal path, or was the
> getter its only exercise? Fourteen for fourteen killed, smallest kill set 9. A zero there would
> have been the finding. Measured off the compiled artifacts, first-party ABI function entries
> went **136 → 119**: `MetaVifi` 47 → 44, `ViFiFactory` 5 → 2, `ViFiRouter` 7 → 5, `FT`/`RT`
> 12 → 11 each, `SusdsAdapter` 7 → 5, `ERC4626Adapter` 9 → 7, `MetaVifiFloatStrategy` 11 → 10,
> `ChainlinkRateSource` 3 → 1, `SSAMMHook` unchanged. No capability was lost.
>
> **A COUNTER-INTUITIVE RESULT, recorded because it disqualifies a metric: THE FUNCTION COUNT
> WENT UP while every other measure fell.** First-party `function`-keyword declarations under
> `src/` (excluding `src/interfaces/`, which holds third-party glue and the event-only
> `IMetaVifi`) went **129 → 134** — the rule reproduces the audit's own description-table
> inventory exactly, 67 for `MetaVifi` + 31 periphery + 31 leaf = 129. It rose because
> **extracting a helper creates a function**: `MetaVifi` +3 net (`_assertRLocation`,
> `_priceFrame`, `_positionAmounts`, `_onlyDeployer`, less the `_liveEscrowTotal` merge),
> `ViFiFactory` +1 (`_sqrtRatioX96`), the split-leg group +1 (two legs of two became two legs of
> one plus a three-function base), `ViFiRouter` 0 (four sites folded into `_swapExactly` while
> `_swap` was absorbed into it). Meanwhile bytecode fell 2,219, ABI selectors fell 17, and code
> lines fell 48. **"Number of functions" moved opposite to real surface in every direction that
> matters, so it is the wrong metric for it** — and it is the metric a renaming pass is most
> tempted to reach for.
>
> **THE RECOUNT. The rule is M7's, unchanged, and verified on BOTH sides before it was used:**
> every `*.sol` under `src/`, recursively; **raw** is every line, **code** drops blank and
> comment-only lines with `/* … */` tracked across the block. It reproduces, to the line, all
> three standing figures: `vifi-v4-hooks` at **5,820 raw / 3,905 code across 27 files**, this
> tree at M7's HEAD `25b58ca` at **4,997 / 1,563**, and at M8's close `479223c` at **5,509 /
> 1,634**. Nothing below is a rule change on either side. Their `src/` still last changed
> 2026-08-20 (`f588332`), so the denominator has not moved.
>
> | basis | this design | `vifi-v4-hooks` | ratio |
> |---|---|---|---|
> | **code vs code** — like-for-like | 1,586 + 434 + 80 = **2,100** | **3,905** | **1.86x** |
> | code vs raw — the standing arithmetic, extended | 1,586 + 708 + 80 = 2,374 | 5,820 | 2.45x |
> | raw vs raw | 5,624 + 708 + 80 = 6,412 | 5,820 | 0.91x |
>
> **1.86x is the number**, up from M8's 1.82x — **the first milestone in this document's history
> to move the ratio in the favourable direction by removing surface rather than by adding
> less.** `src/` is **1,634 → 1,586 code, −48**: `ViFiRouter` 152 → 118, `MetaVifi` 803 → 790,
> the `FT`/`RT`/`SplitLeg` group 38 → 37, `ViFiFactory` unchanged. Raw went the other way,
> **5,509 → 5,624, +115**, which is the same signal every recount since M2b has carried —
> `MetaVifi.sol` alone is **3,431 raw against 790 code**, so roughly three quarters of it is the
> docblocks carrying the canon citations and the measurements that are this POC's deliverable
> rather than surface it owes. The raw-vs-raw row stays below 1.00 and is not a third opinion.
>
> **THE 27 LAYER-PAIR DISTINCTIONS ARE WRITTEN DOWN AND ARE THE RENAMING EXERCISE'S INPUT — and
> recounting them makes it 28.** They live in `audit-mv.md` §3 (14 numbered items) and
> `audit-rest.md` §3 (14 bolded items), with the four description tables
> (`mv-a.md`, `mv-b.md`, `periphery.md`, `leaf.md`) carrying a per-function row beneath them.
> The standing figure of 27 is one short: `audit-rest.md` §3's
> `BaseAYCAdapter.{deposit, withdrawExact, valuationInUSDC}` / `{_deploy, _withdraw,
> _grossValueUSD}` item is the only one of the 28 whose bold marker **wraps across two lines**,
> so a line-based scan does not see it — which is precisely the pair whose finding is that the
> naming convention for its own axis is inconsistent across its three sub-pairs. M9 already
> resolved four of the 28 as **design** decisions rather than naming ones, which is the rule the
> renaming pass inherits: `_escrowTotal`/`_liveEscrowTotal` **dissolved** into one parameterised
> function; `FT`/`RT` keeps the pair but the distinction is now structural (`src/base/SplitLeg.sol`
> plus one `_onlyCore` override per leg) instead of living in a `@notice` line;
> `_mintVpamm`/`_pushVpamm` is **confirmed as a pair on measurement**, not left open; and
> `maxDraw()`/`aU` is **decided but unspent** — see below.
>
> **`maxDraw` is NOT `aU` under a second selector; the audit's premise was wrong.** It has
> **three internal callers** (`src/MetaVifi.sol:834`, `:874`, `:1325`), each reverting
> `DrawExceedsMax` against it, and the only production consumer of the pair
> (`MetaVifiFloatStrategy:61`). It is the single definition of the ceiling, not an alias; `aU` is
> the slot it currently reads, and `aU`'s getter is the redundant one. Downgrading `aU` measures
> **11 bytes against 77 test call sites**, so it was deferred on the measurement rather than on
> the churn — and deferred to the renaming pass specifically, because moving 77 test lines here
> would break the gate that makes this milestone readable.
>
> **What M9 does NOT buy, stated so the margin is not mistaken for headroom.** **+192 bytes is
> about two source lines of five-site duplication** at Task 1's measured rate. It came from
> selectors, so the next externally-visible function spends part of it back. Extraction is no
> longer needed for **deployability**; it may still be wanted for readability or for headroom
> after the renaming pass, and the thing that should catch the next regression is the size
> snapshot (`AGENTS.md` §11) rather than a red build in CI — which this branch cannot currently
> do, because it deleted the parent protocol's `snapshots/` directory along with the rest of it
> (D1) and no test here emits `snapshotValue`. Eight deployables changed size across M9, so
> whoever restores that gate re-records at milestone level, not per task. Also still open:
> `setFloatStrategy`'s success path is now asserted only by "it did not revert", where its three
> sibling setters each have a positive read; and `currencyIds` remains half-exposed, since
> Solidity generates no `length` for a `public bytes32[]` and fixing it means ADDING surface.
> **Recounted at the end of M8: 1,634 code.** The rule is M7's, unchanged, and re-verified on
> **both** sides before it was used rather than after: every `*.sol` under `src/`, recursively;
> **raw** is every line, **code** drops blank and comment-only lines with `/* … */` tracked
> across the block. It reproduces `vifi-v4-hooks` at **5,820 raw / 3,905 code across 27 files**
> to the line, and this tree at M7's HEAD `25b58ca` at **4,997 / 1,563**, so nothing below is a
> rule change on either side. Their `src/` still last changed 2026-08-20 (`f588332`) — the same
> tree M7 measured, so the denominator has not moved.
>
> | basis | this design | `vifi-v4-hooks` | ratio |
> |---|---|---|---|
> | **code vs code** — like-for-like | 1,634 + 434 + 80 = **2,148** | **3,905** | **1.82x** |
> | code vs raw — the standing arithmetic, extended | 1,634 + 708 + 80 = 2,422 | 5,820 | 2.40x |
> | raw vs raw | 5,509 + 708 + 80 = 6,297 | 5,820 | 0.92x |
>
> **1.82x is the number**, down from M7's 1.88x. M8 adds **+71 code** — `MetaVifi` 733 → 803 and
> one event declaration in `IMetaVifi` — against **+512 raw**, seven raw lines per code line, all
> of it docblock. **The raw-vs-raw row has now crossed below 1.00**: at comparable scope this
> tree's raw total, 6,297, exceeds their 5,820. That is the clearest evidence yet that the row
> measures this document's commenting rather than either implementation — `MetaVifi.sol` alone
> is **3,347 raw against 803 code**, so roughly three quarters of it is the docblocks carrying
> the canon citations and the measurements, which are a deliverable of this POC rather than
> surface it owes. On code, the basis that compares implementations, `src/` is 1,634 against
> 3,905.
>
> **And the constraint that now binds ahead of the ratio: `MetaVifi` is 26,603 bytes of runtime
> against EIP-170's 24,576 — a margin of −2,027 — and it has crossed from a documented limitation
> into a HARD GATE FAILURE.** Measured at this milestone's HEAD with `forge build --sizes`,
> `[profile.default]`, row `MetaVifi`. Plain `forge build` still exits 0; **`forge build --sizes`
> exits 1** on *"some contracts exceed the runtime size limit (EIP-170: 24576 bytes)"* — and that
> is the command the PR gate runs (`buildspecs/pr.yml:49`, `forge build --skip 'test/**'
> --sizes`, exit 1 measured with those exact flags), so **CI fails**, not local builds. M7
> recorded −1,015. **M8 added +1,012 bytes — as much again as the contract was already over**:
> +297 for the gauge, +698 for the driver and +17 for the guard swap, each of those already the
> smallest of several measured forms. So library extraction has stopped being a deferral and is
> now a **prerequisite**: every byte the next milestone spends here is spent on a contract that
> cannot be deployed, and the milestone that adds surface to `MetaVifi` has to extract before it
> adds. The contrast with the prior art is M7's, and it has widened by a whole overage:
> `vifi-v4-hooks`'s `VARQCore` holds "**1,285 bytes** of EIP-170 headroom (six delegatecalled-
> library extractions — the θ/governance doors moved to TermLib after the Pashov audit fixes)"
> (`univifi/AUDIT.md:120`, opened and quoted at that line; their `:19` still carries a superseded
> 738 B, which that line says it supersedes). Their core is **706 code lines** with six libraries
> beside it; our singleton is **803** with none.
>
> **What M8 bought: canon's stage 3a, and stage 3 is now COMPLETE IN BOTH HALVES.** Canon splits
> the stage and M7 built the severe half first. The mild half is `realizeForLoss()`
> (`src/MetaVifi.sol:1494`): permissionless, taking no amount, it computes the residual left past
> the whole Vault claim and pulls depth out of **every live VFE, pro-rata to its liquid
> realizable capacity, down to each one's `Δ^max_R` floor**, with the proceeds landing in `H_U`
> and absorbing through the existing `H_U` row. That is canon's sentence clause by clause: the
> residual "realizes vault position equity, **pro-rata across all VFEs' liquid realizable
> capacity** (the effective gauge `z* + r*`, USD-raised; P8 mechanics — proceeds land in `H_U`
> and absorb via the existing `H_U` row)" (core-maths section 5.5, stage 3a). It introduces **no new primitive**, which is
> also canon's own claim about the stage — `_removeDepth` already performed exactly this pull;
> what was missing was the driver. Worked on the two-VFE fork fixture: gauges of 48,917.368421
> and 42,935.368421 against a residual of exactly 10,000 past the Vault claim give shares of
> 5,325.629927 and 4,674.370072 — two floors summing to `10,000 − 1`, with the second pass
> sweeping the last unit (`test/Realization.t.sol:81`-`:109`). `markYield`'s
> `ForcedRealizationRequired` is no longer a dead end: it names `realizeForLoss()` as the door to
> try, `markYield()` again to book what 3a shrank, and `terminate(id)` only for a VFE 3a left
> capped — which `unrealized` names in aggregate and `realizationShare(id)` against
> `liquidCapacity(id)` names individually. Details in
> [DESIGN-custody.md](DESIGN-custody.md) D58-D62.
>
> **The waterfall's true state, because the M7 block below is now half stale in its turn.**
> Stages 1 and 2 landed in M6; **stage 3 is complete, 3b in M7 and 3a in M8**; stages 4 and 5
> remain unbuilt. So the ladder is 1, 2 and 3, and the correction to M7's standing claim is that
> stage 3 is no longer "the collateral door only" — it has both the partial and the full path,
> and `realizeForLoss()` is the instrument while `terminate(id)` is the last resort rather than
> the only one.
>
> **What stage 4 has to handle first, and it is not a matter of effort.** Stage 4 must reach a
> **terminated** VFE's `B_U`. Theorem 2 Step 3 is explicit that a terminated book's shortfall is
> "absorbed junior-first — `C_U`, then the Vault's `NAV_LP`, then `B_U`, and only past the entire
> rent claim the most-senior `V_F(W_F)`" (core-maths Theorem 2, Step 3; the opening of core-maths section 10 carries the same ordering in prose).
> But M7's terminated-skip lives in `_liveEscrowTotal` (`src/MetaVifi.sol:2300`), the
> denominator of every `∝ E_U` split — so
> reusing `_absorbStage` for stage 4 would apportion the Beta row across live entries alone and
> exclude precisely the books Step 3 names. `VaultStage` has three members and no Beta one
> (`:2436`), and `c.bU` is written by the two fee legs and by registration and **decremented
> nowhere**. That is the first thing the next milestone has to build around, not around the row.
>
> **The gauge M7 used OVERSTATED canon's, so replacing `terminate`'s predicate is a CORRECTION
> and not the loosening this milestone was planned as.** Canon's effective gauge is
> `z* = min(Z_R, Z_F/P_R)` and `r* = min(S^res_R, (Z_F − z*P_R)/(P_R − ρ))` (core-maths section 8, Definition 15); M7 read it
> as `residualDepth(id) + Z_R`. Measured on the fork fixture the two read **50,085.966322 against
> 48,917.368421**, and after one maximal P8 **2,471.443554 against ZERO** — so on M7's form stage
> 3a would have demanded dollars from a VFE whose `removeDepth` reverts `ParkedFiatShortfall`.
> Restoring M7's whole predicate reproduces its verdict verbatim,
> `LiquidCapacityCovers(50085966322, 50085966322)` (`test/Termination.t.sol:493`). The M7 guard
> made two errors at once — an overstated capacity, and one VFE weighed against the whole
> registry's demand — and undoing either alone no longer restores its verdict, which is why that
> test is pinned by the full predicate restore and by neither half.
>
> **What is deferred, with each reason verified against canon rather than assumed.** `δ`
> ordering is **not** deferred for effort: core-maths section 5.5, stage 3, makes 3a "pro-rata across all VFEs' liquid
> realizable capacity" — an apportionment, with no sequence in it — and `δ` appears only in the
> next clause, ordering **terminations**: "among VFEs at that depth, terminations proceed
> weakest-first by ascending `δ_i` (recall-consistent), stopping at the residual". Since
> `terminate` closes one VFE per explicit call, no ordering is reachable, and the fee-velocity
> counter and the epoch window it would need stay out with it. **This also corrects M7's own
> reading**, and D54's: both attached the `δ` clause to the split rather than to the
> terminations. Deferred with it: `markYield` still refuses rather than running 3a inline (canon
> calls stage 3 "keeper/Allocator mechanics" while the mark is permissionless and must stay
> gas-bounded); stages 4 and 5; the claim paths, for D55's unchanged seniority reason; RBAC; and
> the governance and recall doors, which still have no caller.
>
> **`terminate` changed cost character, and it is recorded as a measured property rather than a
> complaint.** Measured with `--gas-report`, one call per run, at n = 1 and n = 3 live entries:
>
> | | n = 1 | n = 3 | per extra VFE |
> |---|---|---|---|
> | M7 (`25b58ca`) | 312,748 | 351,839 | ~19,500 |
> | M8 (`c6f3505`) | 338,386 | 477,047 | ~69,300 |
>
> The plan for this milestone called M7's `terminate` *constant* in registry size. It was not:
> its guard already called `_escrowTotal()` and `_vaultClaimTotal()`, two registry-wide sweeps,
> so it was linear from the start. What M8 changed is the **per-VFE constant**, roughly three and
> a half times over, because the guard now needs `liquidCapacityTotal()` and every entry in that
> sweep runs `ExitMath.optimalR`, a Newton solve. Closing a whole registry is one call per VFE
> against a sweep inside each, so the total is **quadratic** in registry size. Two caveats kept
> with the figures: the n = 1 and n = 3 fixtures differ in more than registry size, so the
> per-VFE column is a fixture-to-fixture difference rather than an isolated marginal cost, and
> the same sweep is `realizeForLoss`'s whole design rather than an accident of it.
>
> **The manipulation surface is on its third appearance and stops being a per-door note here.**
> Every weight in stage 3a and in `terminate`'s guard is `liquidCapacity`, which reads
> `residualDepth` and `ρ` off **live** vpAMM reserves, and this POC's vpAMMs are opened with no
> hook (`src/ViFiFactory.sol:414`, `hooks: IHooks(address(0))`). So any FT holder can swap
> through the PoolManager in the same transaction. The **total** is not skewable — `realized` is
> bounded by `M_U − value(AUM)` net of the Vault claim, ledger quantities no pool trade touches.
> The **split** is: shrinking a sibling's `X_R` lifts this entry's share and can push it past its
> own capacity, which `terminate` then admits. The first guard half still bounds it to a real
> unbooked impairment, so a healthy VFE cannot be closed this way; what an attacker gains is the
> **choice of which genuinely-impaired VFE takes an irreversible termination**. Sightings: M7
> review finding 5, M8 Task 2 review finding 1, M8 Task 3 concern 2. One common cause each time
> it was recorded and not fixed — the hookless vpAMM (D35 territory) plus RBAC deferred POC-wide
> — which is why it is now a standing item in [DESIGN-custody.md](DESIGN-custody.md) D62 rather
> than a note on whichever door last touched it.

> **Recounted at the end of M7: 1,563 code — and the ratio is RE-DERIVED rather than extended,
> because the counting rule had never been applied to the other side of it. It has been now.**
>
> **The rule, stated once and verified rather than assumed.** Every `*.sol` under `src/`,
> recursively; **raw** is every line, **code** drops blank lines and comment-only lines (`//`,
> and `/* … */` tracked across the block). This is M1's rule unchanged — it reproduces the
> recorded M6 figure of **1,480 exactly** at `beb3720`, the commit that wrote it — so nothing
> below is a rule change on this side.
>
> **The 5,820 is `vifi-v4-hooks`'s RAW count, and every recount in this document has divided it
> by our CODE count.** The caveat every recount since M2b has carried — *"the counting rule
> on the other side of it is not ours"* — turns out to be answerable: `vifi-v4-hooks` is on disk
> as the sibling checkout `../univifi` (`origin git@github.com:ViFiLabs/vifi-v4-hooks`). Same
> rule, their `src/`: **5,820 raw / 3,905 code** across 27 files. The raw figure reproduces the
> standing 5,820 **to the line**, which is the proof of what it always was. Two independent
> cross-checks agree: "Prior art" below sizes `VifiUSDC` at 708, `RecallVault` at 338, `IERC7540`
> at 47 and the AYC adapter layer at 433, and all four are raw counts under this rule; and D35's
> *"univifi's 370/225"* is exactly their `SSAMMHook`'s raw / code pair. Their `src/` last changed
> 2026-08-20, before M1 took its measurement, so both counts are of one tree.
>
> **The comparable-scope adjustment carries the same mixing.** The ~708 added for the async epoch
> vault is `VifiUSDC.sol`'s **raw**; its code is **434**. The ~80 for the cooldown τ is an estimate
> with nothing measured behind it — though it is worth recording that `vifi-v4-hooks` *does*
> implement τ, inside its `SSAMMHook` (`src/hooks/SSAMMHook.sol:38`, `:269`), and that hook's
> whole **225** code lines carry τ **and** the PFP machinery ours lacks against our **175**. So 80
> is generous to the denominator rather than flattering to the ratio, and is left standing.
>
> | basis | this design | `vifi-v4-hooks` | ratio |
> |---|---|---|---|
> | **code vs code** — like-for-like | 1,563 + 434 + 80 = **2,077** | **3,905** | **1.88x** |
> | code vs raw — the standing arithmetic, extended | 1,563 + 708 + 80 = 2,351 | 5,820 | 2.48x |
> | raw vs raw | 4,997 + 708 + 80 = 5,785 | 5,820 | 1.01x |
>
> **1.88x is the number.** The raw-vs-raw row is not a third opinion — it measures this
> document's own commenting rather than either implementation. `MetaVifi.sol` is **2,869 raw
> against 733 code**: nearly three quarters of it is the docblocks carrying the canon citations
> and the measurements, and those are a deliverable of this POC rather than surface it owes.
> Code against code is the basis that compares implementations. Restated on it, the trend keeps
> its shape and loses about a third of its height (M1 and M2b carry the PSM adapter estimate,
> **51 code** — their `SkyPsmAdapter` is 78 raw / 51 code — for the reason the M2d block gives;
> M2c built it and the rows from there do not):
>
> | milestone | code | comparable scope | vs 3,905 | (as previously published, vs 5,820) |
> |---|---|---|---|---|
> | M1 | 348 | 913 | 4.28x | 4.8x |
> | M2b | 920 | 1,485 | 2.63x | 3.26x |
> | M2c | 1,021 | 1,535 | 2.54x | 3.22x |
> | M2d | 1,269 | 1,783 | 2.19x | 2.83x |
> | M2e | 1,140 | 1,654 | 2.36x | 3.02x |
> | M3 | 1,313 | 1,827 | 2.14x | 2.77x |
> | M4 | 1,366 | 1,880 | 2.08x | 2.70x |
> | M5 | 1,420 | 1,934 | 2.02x | 2.64x |
> | M6 | 1,480 | 1,994 | 1.96x | 2.57x |
> | M7 | 1,563 | 2,077 | 1.88x | 2.48x |
> | M8 | 1,634 | 2,148 | 1.82x | 2.40x |
> | **M9** | **1,586** | **2,100** | **1.86x** | 2.45x |
>
> **A correction to M6's own figure, found while recounting.** M6 was published at 1,480, measured
> at `beb3720`; its **last** commit, `61733ef`, collapsed the waterfall absorption into one loop
> and gave **13 code lines back** — so M6's net was **+47**, not the +60 it published, and the tree
> M7 started from was **1,467**. The recount missed it by one commit; the row below is left at the
> published 1,480 so the two columns compare like with like. M7 therefore adds **+96 code**
> against what actually shipped: `MetaVifi` 643 → 733, `ViFiFactory` +2, and a
> new four-line `src/interfaces/IMetaVifi.sol` holding the single event declaration. Against
> **+487 raw** — five raw lines per code line, all of it docblock.
>
> **What M7 bought: canon's Theorem 2, exactly, through one of its three doors.** `terminate(id)`
> locks the rate, unwinds the whole vpAMM position balanced, exercises the protocol's own parked
> fiat, and partitions the escrow into the Vault's share, the rent and the user claim — with the
> conservation identity (core-maths Theorem 2, Step 1: "the buckets sum to exactly the claims") asserted as
> an exact equality, no flooring tolerance. Eight mutating doors then refuse a terminated VFE, and
> `markYield` — protocol-wide, so it cannot refuse — skips terminated entries in **both**
> directions of the mark while `M_U` keeps counting them. Details in
> [DESIGN-custody.md](DESIGN-custody.md) D53-D57.
>
> **The waterfall's true state, because the M6 block below is now half stale.** Stages 1 and 2
> landed in M6; **stage 3's termination is this milestone**. Stages 4 and 5 remain unbuilt, and
> stage 4's dependency on stage 3 is unchanged and load-bearing: canon reaches Beta only "past
> *all* realized vault equity" (core-maths section 5.5, stage 4), which is stage 3's output, and stage 3a's protocol-wide
> pro-rata gauge — the `z*+r*` split ordered weakest-first by ascending `δ` — is still not built.
> So the ladder is **not** absent, and it is **not** complete: it is 1, 2 and half of 3.
>
> *(Superseded by the M8 block above on both counts. The gauge is built and the ladder is 1, 2
> and 3. And the parenthetical is wrong quite apart from being stale: core-maths section 5.5, stage 3, attaches
> weakest-first-by-ascending-`δ` to **terminations** "among VFEs at that depth", not to the
> split, which the same sentence makes "pro-rata across all VFEs' liquid realizable capacity".
> The `z*+r*` split has no ordering in it. Left standing with the correction rather than
> rewritten, because M8 scoped `δ` out on the strength of re-reading this passage.)*
>
> **Termination is one door of three, and that is structural rather than a shortcut.** Canon
> reaches Theorem 2 by "the governance judgment on an exogenously strained VFE …, the
> liquidity-driven recall plan (§8.1), or the mandatory collateral-driven stage of the loss
> ladder" (core-maths section 10, opening). This POC has no roles tier, no epoch and no Allocator, so the first two have
> **no caller** — building them means building their callers first. The third needs no role at
> all, because canon makes its execution "mandatory and unvetoable" (core-maths section 5.5, stage 3). The same absence
> makes the guard narrow: with no pro-rata gauge, `terminate` fires on *this VFE's own* liquid
> capacity, which is exact for a single VFE and **conservative for several** — it can refuse a
> termination the split would have required, never authorize one it would not.
>
> **The claim paths are deliberately absent, and the consequence is that a terminated VFE's user
> money sits in `S_U` with no exit.** That is incomplete rather than wrong — nothing can be paid
> out incorrectly — and it is why the conservation test carries the milestone alone. Building
> `claimFiat`/`claimBeta` here would invert seniority: the collateral door is by definition a
> shortfall, so it is precisely the case where stages 4 and 5 still have work, and canon puts both
> ahead of any payout. `Q_U` needs no claim path at all — it rides the vault's own collapse into
> `A_U`, which `navL()` counts, so the Vault owns it through the share price. Only `B_U` is left
> with a claim of its own and no door.
>
> **And a limitation this milestone measured rather than inherited quietly: `MetaVifi` is 1,015
> bytes OVER EIP-170 and is not deployable.** Runtime 25,591 against the 24,576 limit. It is
> pre-existing — the M7 ledger records 25,357 / −781 before this milestone's refusals, which added
> 234, the smallest of four forms tried — and it went unnoticed
> because D1 deleted the `snapshots/` directory that `AGENTS.md` §11's size gate reads. The
> contrast with the prior art is the point: `vifi-v4-hooks`'s `VARQCore` holds **+1,285 bytes of
> headroom** off "six delegatecalled-library extractions" (`univifi/AUDIT.md:120`). Our singleton
> has none, and `MetaVifi.sol` alone is 47% of this POC's owned code. It also hard-constrains the
> decided follow-up of de-permissioning the router: one candidate shape has `MetaVifi` reabsorbing
> the `unlockCallback` M2b moved out, which would make the overage worse.

> **Recounted at the end of M6: 1,480 code.** Comparable scope is **1,480 + 708 + 80 = 2,268**
> against 5,820, a **2.57x** reduction, down from 2.64x. **+60 code lines.**
>
> M6 replaced `markYield`'s blanket refusal of a negative mark with canon's ordered absorption:
> **stage 1**, where a loss inside unrecognised gain books nothing at all, and **stage 2**, the
> Vault claim descending `A_U → H_U → Q_U → C_U` with the purse last, because a collateral event
> should degrade repricing capacity only as a final resort. Before this, a one-wei loss reverted
> the entire mark.
>
> **The order is the deliverable, and the tests had to be built to prove it.** Every
> total-absorbed assertion passed under *both* ordering mutations — a test that checks only the
> sum absorbed passes happily with the purse drained first, which is the precise failure canon
> warns against. It is caught only because the tests stop mid-rung and assert what sits behind
> them.
>
> **Two findings outrank the code.** First, stage 4 is not merely unbuilt but *blocked*: canon
> reaches Beta only past **all realized vault equity**, which is stage 3's output, and stage 3 is
> itself the collateral-driven door into termination. Absorbing `B_U` early would invert the
> seniority the section exists to enforce. *(M7 built that door — see the block above. Stage 4's
> dependency is unchanged: stage 3a's pro-rata gauge is still not built, so "all realized vault
> equity" is still not a quantity this protocol can produce.)* Second, **stage 1 is structurally vacuous with a single
> venue** — measured, `M_U == idle + aycMarked`, so slack is negative exactly when the impairment
> branch fires. Canon's first stage is a *multi-venue* mechanism, dormant until a second venue
> carries unrecognised gain. Neither was visible from reading; both came out of building it.
>
> **A process note, because it cost real time.** Two implementers and this session ended up
> writing `src/MetaVifi.sol` concurrently, and a commit landed that did not compile — one agent's
> half-finished patch captured by another's `commit -a`. The tree was restored and the partial
> work discarded rather than salvaged, on the rule that a task lands as one reviewable unit. The
> failure was in dispatch, not in either agent: both detected the collision and stopped.

> **Recounted at the end of M5: 1,420 code.** Comparable scope is **1,420 + 708 + 80 = 2,208**
> against 5,820, a **2.64x** reduction, down from 2.68x. **+38 code lines.**
>
> M5 added canon's fee: one rate `γ`, split `α`/`β` between two claimants. `Q_U` takes the vault
> LPs' share and sits inside `NAV_LP`; `B_U` takes the Guarantor's rent and does **not** —
> Proposition 9 makes Beta a separate claimant, so booking it into `navL()` would credit LPs with
> somebody else's money. Measured at `γ = 30 bps`, `α = 0.6`: 10,000 USDC round-trips to
> **9,940.09**, the 59.91 cost splitting as 30.000000 on the gross entry and 29.909999 on the
> redeemed exit, plus one raw unit of AMM cost.
>
> **The milestone's more useful output is what it refused.** Before building `γ`, both venue-fee
> alternatives were measured rather than argued. A vpAMM fee **breaks the exit**: `ExitMath`
> solves canon's Definition 7 against a fee-free constant product, so a 30 bps pool starves the
> exercise leg by **100.21** where the fee-free path costs **1 raw unit** — which is exactly why
> canon calls the quadratic *"fee-free physics"* and puts the fee on the USDC leg instead. An
> ssAMM fee is structurally compatible but pays only the Guarantor, and cannot be applied through
> the rented base at all: OpenZeppelin's `BaseCustomCurve` computes `swapFeeAmount` and uses it
> **only in an event**, never in settlement — a 30 bps `f^ss` produced a byte-identical swap.
> Both are now refused at the factory, before the pool is built, with the measurements in their
> docblocks so the guards cannot be lifted on a guess.
>
> **Two corrections landed against this milestone's own plan.** It said the exit's venue draw
> must be sized on the gross redemption; that would have liquidated `Δ_U·γ` out of sUSDS on every
> exit and paid PSM3's rounding on it, for no reason — buckets are *"accounting, not earmarked
> assets"* (core-maths section 1, the buckets), so fee income needs no idle dollars behind it. And it cited core-maths section 6 (the
> collected matrix) for the four-term escrow when the identity is in section 2 (Invariants). Both were caught by implementers checking the
> source rather than the brief, which is the only reason a plan written from canon's prose keeps
> producing code that matches canon's tables.

> **Recounted at the end of M4: 1,366 code.** Comparable scope is **1,366 + 708 + 80 = 2,154**
> against 5,820, a **2.70x** reduction, down from 2.73x. **+20 code lines** — the cheapest
> milestone yet, and cheap for a structural reason rather than by luck.
>
> M4 unpinned canon's funding rule `λ` from 1. Issuance now reprices against the oracle: a
> devaluing currency throttles its redemption leg so fiat-per-R climbs back toward the rate, and
> the buyer's above-par slice `Δ_U(1−λ)` funds the convergence purse. It is the last major
> mechanism canon describes that the POC did not have.
>
> **Twenty lines because M3 made it twenty lines.** `C_U` is a derived identity rather than a
> stored bucket (**D43**), so `ΔS_U = +u` against `ΔS_R = +u·λ` yields `ΔC_U = u(1−λ)` by
> construction at any λ, and `navL()` already read it. **No new accounting was needed anywhere.**
> Had `C_U` been the bucket `PLAN-M3` originally specified — and it did specify one, wrongly —
> every λ-paying operation would have needed its own credit and its own test.
>
> **What the milestone actually bought was a bug.** Task 1 shipped the rule unguarded, and the
> gap was not a mispriced trade: at `λ > 1` an expansion one unit past the budget **committed**,
> and every later `navL()` reverted permanently — taking the vifiUSDC valuation with it, since
> that is what the Yearn strategy reports. Canon's I2 budget closes it in one expression in the
> shared mint leg, so both λ-paying operations inherit it. That is the kind of defect a POC
> exists to find: it was invisible until the mechanism that reaches it was built.

> **Recounted at the end of M3: 3,761 raw / 1,313 code.** Comparable scope is
> **1,313 + 708 + 80 = 2,101** against 5,820, a **2.77x** reduction, down from 3.02x. **+173
> code lines, all but one of them in `MetaVifi.sol`** (364 → 536).
>
> M3 gave the POC canon's USD buckets. It had one, `A_U`; canon has `A_U` (float), `H_U`
> (airlock) and the derived `C_U` (over-collateralization), plus five passages moving capital
> between them and the pool: the float leg `A_U ↔ H_U`, **P7/P8** `H_U ↔ XYZ`, and **P6/P5**
> `H_U ↔ C_U`.
>
> **This one was not a refactor — it closed a measured defect.** Canon's access invariant says
> vifiUSDC redeems from `A_U` only, and that capital committed to a VFE returns to the float
> solely through the hub. With everything collapsed into `aU`, `maxDraw()` returned **150,000**
> where only **100,000** was ever free, and the float allocator could — and in the probe did —
> withdraw a live currency's entire repricing capacity. Four milestones missed it for an
> instructive reason: **the collapse was NAV-neutral.** `C_U` sitting inside `aU` was still
> counted exactly once, so every valuation test agreed. What was broken was access control, not
> arithmetic — which is exactly the class of defect a test suite full of value assertions is
> blind to.
>
> It also closed the last real capability gap. Pool depth had been write-once at genesis;
> P7/P8 make it adjustable, which matters because the seed measurement showed **18× the seed
> bought ~75× the trade ceiling** — depth is the dominant lever on what the protocol can serve.
>
> **The ratio moved against us and that is the honest outcome.** Every milestone that bought
> canon fidelity has paid for it in owned lines: 4.79x at M1, 3.26x, 3.22x, 2.85x, back up to
> 3.02x at M2e when the hook rebase returned surface, and now 2.77x. M2e remains the only
> milestone to give lines back. There is no remaining identified change that would return
> more — the `V4Router` rental was measured and closed as not worth it (**D29b**), and what is
> left undone (`Q_U` and fees, the impairment waterfall, RBAC over the passages) all adds.
>
> **Recounted at the end of M2e: 2,999 raw / 1,140 code — and the ratio has moved back TOWARDS
> the thesis for the first time since milestone 1.** Comparable scope is
> **1,140 + 708 + 80 = 1,928** against 5,820, a **3.02x** reduction, up from 2.82x.
>
> M2e reversed **D30** (one hook for every currency) in favour of one hook per pool, which is
> what OpenZeppelin's `BaseCustomCurve` requires, and rebased `SSAMMHook` on it: **332 → 175
> code lines, −157.** `ViFiFactory` gave back **+22** for the permission-bit check that now
> guards a caller-supplied hook address, and `MetaVifi` −1, for a net **−136**.
>
> **This is the first milestone that returned owned surface rather than spending it**, and it is
> worth being precise about why, because the justification recorded in D35 was wrong. That
> decision cited `univifi`'s 370/225 against our 652/328 as evidence of ~100 wasted lines. The
> comparison was never like-for-like: `univifi`'s hook is single-pool *because the base forces
> it to be*, so a real part of our excess was `mapping(PoolId => …)` keying — a capability, not
> waste. The saving turned out larger than forecast anyway, but it came mostly from the
> consequences of dropping multi-pool support, not from inheriting a base class.
>
> **What it cost, in three parts.** The suite runs 1.74x slower in wall-clock (2.89s → 5.03s),
> because every currency now needs its own mined CREATE2 salt. `createCurrency` is no longer
> self-contained — mining is off-chain, and the factory verifies the hook's permission bits at
> the boundary in place of the trust an immutable singleton used to give for free. And v4-core
> now points at `d153b04`, which is **post-`v4.0.0` and untagged**: `BaseCustomCurve` needs
> `types/PoolOperation.sol`, no released v4-core has it, and both uniswap-hooks releases pin the
> same unreleased commit. The POC depends on an unreleased core as a direct result.
>
> **One consequence recorded but deliberately not acted on:** that same v4-core move dissolved
> the build failure behind **D29a**. `V4Router` compiles now. Its other objections stand — an
> exact `0.8.26` pragma against our `0.8.30` house pin, and inheriting multi-hop calldata
> decoding for two fixed one-hop routes — but "it does not build" is no longer among them. At
> `ViFiRouter`'s 152 code lines that is the largest remaining rentable block, and a better
> target than this one was.
>
> **Recounted at the end of M2d: 3,102 raw / 1,269 code — and the comparable-scope arithmetic
> has been corrected.** M2d added the two halves of the round trip (`ExitMath` 61/16, the
> hand-rolled `ViFiRouter` 258/107) plus `expansion` and `contraction` inside `MetaVifi`. It rented
> nothing new, and it un-rented one thing: **D29a** retired `V4Router` from the rented set
> after a measured build failure, so the router is owned surface that the plan had budgeted as
> free.
>
> **The correction.** Every recount since M1 has added `+78` for a PSM adapter, sized here under
> "Prior art" as *"the best available estimate for `SUSDSStrategy`"* — that is, a line still
> owed. M2c **built** it (`SusdsAdapter` 59/28 plus `BaseAYCAdapter` 111/41, 69 code lines), so
> from M2c onward the 78 is inside `code` already and adding it again counts it twice. M1 and
> M2b legitimately carry it — the adapter did not exist yet — so only M2c and M2d change. Note the
> direction: the adjustment sits in the **denominator**, so the double-count was *understating*
> this design's ratio, not flattering it. Comparable scope is now `code + 708 + 80` — the
> ~708-line async epoch vault (still omitted; **D25** keeps `vifiUSDC` a 4626 Yearn vault) and
> the ~80-line cooldown (nothing in `src/` implements one).
>
> So **1,269 + 708 + 80 = 2,057** against 5,820, a **2.83x** reduction. Restated on the same
> corrected basis, M2c was 3.22x rather than the 3.1x recorded above.
>
> | milestone | code | comparable scope | vs 5,820 |
> |---|---|---|---|
> | M1 | 348 | 1,214 | 4.8x |
> | M2b | 920 | 1,786 | 3.26x |
> | M2c | 1,021 | 1,809 | 3.22x |
> | M2d | 1,269 | 2,057 | **2.83x** |
>
> **The trend is the finding, and it runs against the thesis.** Every milestone that buys canon
> fidelity has bought it in owned lines, and none has given any back. Two distinct causes, worth
> separating because only one is a decision: M2a *chose* to pay for the ssAMM hook (328 code
> lines) to get onto one venue, and that was a trade made with the cost visible. D29a was not a
> choice — the vendored `v4-periphery` does not compile against the pinned `v4-core`, so a
> component budgeted as rentable simply was not. **D35** is the first identified change that
> would give lines back (~100, rebasing the hook on OZ's `BaseCustomCurve`), and it is still
> unbuilt. The 5,820 comparison also remains only as sound as the counting rule on the other
> side of it, which is not ours.
>
> **What the POC now does, end to end.** A user sends USDC and receives circulating RWA fiat,
> and sends it back and receives USDC: `usdcToFiat` mints both VARQ legs against the oracle rate,
> swaps the minted R forward through the vpAMM, and sells the fiat through the ssAMM;
> `fiatToUsdc` reverses it, solving canon's Definition 7 quadratic for the optimal split and
> exercising the R it buys back. The vpAMM is a rented Uniswap v4 pool with its position held
> through the rented `PositionManager`; the ssAMM is a v4 pool priced by a hook this project
> owns. The float earns in sUSDS through Sky's PSM3, and yield is recognized into `A_U`.
> **Measured on the pinned fork:** 500 USDC round-trips to 499.999999 USDC — a 1-raw-unit loss
> to rounding, both pools being fee-free — while `navL()` moves by **exactly zero**, on one trip
> and cumulatively over ten. The user pays the rounding; the vault does not subsidize them.
>
> **What it still does not do.** No fees (`γ = 0`, so `Q_U` and `B_U` never accrue and canon's
> terminal skim is absent). No `λ` funding rule — `λ` is pinned at 1. No impairment waterfall
> beyond `A_U` absorbing venue friction. No async redemption, which is the 708 lines above and
> the one block nobody deploys for us. No G-book valuation: `S_G` is a hook ledger and `navL` is
> deliberately blind to it. No Curator, no multi-venue AYC admission, and no Remark 4 swap-back
> recovery (**D37**, measured unreachable).
>
> **Recounted at the end of M2c: 2,412 raw / 1,021 code.** M2c added the sUSDS venue (67/37)
> and the AYC plumbing inside `MetaVifi`, and rented nothing new — PSM3 and sUSDS were already
> in the rented set, so this is the first milestone since M1 that adds a capability without
> adding a venue. At comparable scope the figure is now **1,021 + 708 + 78 + 80 ≈ 1,887**
> against 5,820, a **3.1x** reduction. The trend is the finding: each milestone that buys
> canon fidelity buys it in owned lines.
>
> **Recounted at the end of M2b, and the ratio has moved against us.** The owned
> surface now measures **2,107 lines, 920 of them code** — up from 348. Almost all
> of that is one decision: M2a took the ssAMM off Curve and onto a Uniswap v4 pool
> priced by a hook this project wrote, and `SSAMMHook.sol` alone is 328 code lines.
> Milestone 1 had *predicted* 370 for exactly that, so its estimate held; what
> changed is that we chose to pay it. At comparable scope the figure is now
> **920 + 708 + 78 + 80 ≈ 1,786**, against 5,820 — a **3.3x** reduction, not 4.8x.
> The honest reading is that renting the G-book was worth roughly 1.5x of the
> thesis, and that leaving Curve bought one venue, one router and canon fidelity at
> that price. The 5,820 comparison remains only as sound as the counting rule on
> the other side of it, which is still not ours. The comparison is only as sound as the
counting rule on the other side of it, which is not ours and which those three
added figures also come from; what is not in doubt is the omission the raw ratio
flatters, recorded under "Prior art".

## Decisions

| # | Decision | Rationale |
|---|---|---|
| D1 | Clean room: this branch **deletes** the parent protocol; `src/` holds only POC code | Structural, not enforced. The v1 contracts, tests, scripts, snapshots and broadcast artifacts are removed on `poc/external-infra` and remain on `main`. Nothing can import code that is not in the tree, so no gate is needed — an earlier draft hardened one before this was seen |
| D2 | Success bar: deposit → SPLIT → swap both legs → RECOMBINE → vault redeem, with idle USDC earning and marking into NAV, **superseded by [DESIGN-varq-v4-surface.md](DESIGN-varq-v4-surface.md) D115-D118** | Guarantor lifecycle deferred |
| D3 | Fork tests only, against Base mainnet | Every counterparty real, fully reproducible, nothing left standing to operate |
| D4 | vpAMM = vanilla full-range Uniswap v4 pool (RT/FT), no hook, **superseded by [DESIGN-varq-v4-surface.md](DESIGN-varq-v4-surface.md) D108** | Confirmed by `vifi-v4-hooks`: a vanilla pool suffices for this leg |
| D5 | ssAMM = Curve stableswap-ng pool (FT/cNGN) — **superseded by [DESIGN-custody.md](DESIGN-custody.md) D19** | Chosen over Aerodrome on evidence — see below |
| D6 | The USDC vault is a Yearn v3 vault from the permissionless factory, **superseded by [DESIGN-vault.md](DESIGN-vault.md)** | Yearn owns share math, withdrawal queues, roles, and the debt allocator |
| D7 | One yield strategy: sUSDS via Sky PSM3 | sUSDe rejected on evidence — see below |
| D8 | `O_R` = CBN rate, sourced from the Chainlink NGN/USD feed, **superseded by D104** | Chainlink tracks the CBN NFEM window to 0.005% — see below |
| D9 | Pool liquidity is sourced from the core's float `A_U`, not from the harness | Canon: `Valuations.nav` is `s.aU` plus every VFE's booked `NAV_LP`, so the **core** holds the positions and the vault holds a claim on `nav()`. Supersedes the earlier harness-seeded scoping |
| D10 | The G-book **is** the Curve LP token: `S_G` ≡ LP balance, no vault — **superseded by [DESIGN-custody.md](DESIGN-custody.md) D22** | A Curve NG pool is its own ERC-20, so custody, claims, NAV and balanced unwind are native to the token. The G-book reaches **zero owned lines**; a vault on top would add a dependency and remove no code. D9 still holds for the vpAMM leg. **The "zero owned lines" claim no longer holds**: D22 makes the G-book a share ledger inside the ssAMM hook we write and own, not a rented token — an owned-line recount is pending, tracked with the rest of the milestone |
| D11 | `putFloat`/`drawFloat` is a Yearn TokenizedStrategy, **superseded by [DESIGN-vault.md](DESIGN-vault.md)** | The strategy interface is the float pair verbatim: `_deployFunds` → `putFloat`, `_freeFunds` → `drawFloat`, `_harvestAndReport` → the claim on `nav()`. One vault, two strategies; Yearn's debt allocator decides float versus yield and `update_max_debt_for_strategy` caps each |
| D12 | Genesis ships first; the round trip is milestone 2 | Genesis is the deploy-script-heavy half, which is where this design claims the wiring lives |
| D104 | **`O_R` comes from the zk oracle: one `OracleGate` and one `OracleZk` per chain, with every currency registered in them.** The Chainlink source, its feed constant and `[oracle].max_age` are removed | The OracleGate tech spec reads `O_R` from the official page itself, proved by a Reclaim (zkTLS) proof and then guarded by core-maths Definition 9. Chainlink only stood in for that page (D8) and lagged it by a day. `OracleZk` proves where a print came from; `OracleGate` decides whether to accept it, and holds each currency's guard, including `tau_stale` (so D79 goes too). One pair per chain gives one Curator door per chain. The genesis rate is a governance seed and needs no proof; the Curator binds each currency's proof request (verifier, URL prefix, and the hash of one fixed request JSON) before the currency can be created, and can rebind it when a bank changes its API. Only a proof of that exact request can move the rate. On a stale rate the mint prices at `lambda = 1` and OTC stands aside, since its premium is relative to a live `O_R`. |

## What we rent

Every address below was probed on Base mainnet on 2026-09-01. Evidence is the
contract's own answer, not documentation.

| Role | Address | Verified by |
|---|---|---|
| USDC | `0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913` | `symbol()="USDC"`, `decimals()=6` |
| cNGN | `0x46C85152bFe9f96829aA94755D9f915F9B10EF5F` | `symbol()="cNGN"`, `decimals()=6` |
| USDS | `0x820C137fa70C8691f0e44Dc420a5e53c168921Dc` | `symbol()="USDS"` |
| sUSDS | `0x5875eEE11Cf8398102FdAd704C9E96607675467a` | `symbol()="sUSDS"`, `decimals()=18` |
| Sky PSM3 | `0x1601843c5E9bC251A3272907010AFa41Fa18347E` | `usdc()`, `usds()`, `susds()` return the three rows above; `totalAssets()=3.528e24` |
| v4 PoolManager | `0x498581fF718922c3f8e6A244956aF099B2652b2b` | 24,010 bytes; `owner()=0x31FAfd48…` |
| Yearn v3.0.4 factory | `0x770D0d1Fb036483Ed4AbB6d53c1C88fb277D812F` | `name()="Yearn v3.0.4 Vault Factory"`, `apiVersion()="3.0.4"` |
| Yearn v3.0.4 TokenizedStrategy singleton | `0xD377919FA87120584B21279a491F82D5265A139c` | 16,145 bytes; `apiVersion()="3.0.4"`, `FACTORY()` == the row above. Probed 2026-09-10, later than the rest of this table |
| Chainlink NGN/USD (no longer rented, D104) | `0xdfbb5Cbc88E382de007bfe6CE99C388176ED80aD` | `description()="NGN / USD"`, `decimals()=8`, `aggregator()=0x74535Ecc…` |

Curve's NG factory and pool were rented here through milestone 1 (D5/D10) and left the
rented set when [DESIGN-custody.md](DESIGN-custody.md) D19 moved the ssAMM onto a Uniswap
v4 pool priced by a hook this POC writes and owns.

Vendor interfaces are submoduled wherever the vendor ships Solidity, rather than
hand-written: `yearn/tokenized-strategy` (`BaseStrategy`, which the float strategy
implements), `sparkdotfi/spark-psm` (`IPSM3`), `chainlink-brownie-contracts`
(`AggregatorV3Interface`). The reason is that a hand-written header can compile and still
mean something else — `swapExactIn(assetIn, assetOut, …)` with the first two transposed
swaps the wrong way — and on a surface we *implement* rather than call, a mismatch is
silent. The exception is Yearn's *vault* and factory (Yearn's *strategy* side is Solidity
and is submoduled), which ship no Solidity header to import.

`yearn/tokenized-strategy` is pinned to the **`v3.0.4` tag** specifically, and that is a
correctness constraint rather than a version preference. `BaseStrategy` carries no logic of
its own: it `delegatecall`s a hardcoded `tokenizedStrategyAddress`, so **that address is the
float strategy's implementation**, and it is a `constant` compiled into the strategy's
bytecode — not settable, not overridable. Yearn's *master branch* leaves it a Foundry test
placeholder that holds no code on Base, while each *release tag* bakes in the singleton
really deployed for that release; `v3.0.4`'s is the row added to the table above. So the
singleton is **rented, not deployed by us** — the same thing we do with Yearn's vault, and
for the same reason: Yearn already bears that maintenance on-chain. Pinning the tag, rather
than editing the vendored constant, is what keeps a `forge update` or a fresh clone from
silently reverting it; the residual risk is a careless re-pin, and `test/FloatStrategy.t.sol`
asserts the deployed strategy's own constant against `Addresses.YEARN_TOKENIZED_STRATEGY` to
catch that. The failure it guards against is silent — a `delegatecall` to a codeless address
succeeds with empty returndata — so the strategy would deploy, bind and answer nothing.
[DESIGN-custody.md](DESIGN-custody.md) D67 carries the decision.

### Why Curve rather than Aerodrome (D5)

**Superseded by [DESIGN-custody.md](DESIGN-custody.md) D19**: the ssAMM moved off Curve
entirely, onto a Uniswap v4 pool priced by a hook this POC writes and owns. The comparison
below is kept as the record of why Curve was the milestone-1 choice between these two.

| | Aerodrome `0x420DD381…` | Curve NG `0xd2002373…` |
|---|---|---|
| pools | 28,710 | 728 |
| fee | `stableFee()=5` → 0.05%, set by governance | per-pool at deploy; a live pool runs 1 bps (`fee()=1e6` of `1e10`) |
| `A` | not a parameter (fixed `x³y+y³x`) | chosen at deploy (`A()=1500` → A=15 on the sample pool) |

ViFi's ssAMM parameterises `A` at registration. Curve is the only one of the two
that lets us set it, and its fee floor is an order of magnitude lower.

### Why sUSDS and not sUSDe (D7)

sUSDS is reachable from USDC through PSM3 at par with no slippage, and prices as
a redeemable ERC-4626. sUSDe **on Base is not ERC-4626**: `asset()`,
`totalAssets()` and `convertToAssets()` all revert on
`0x211Cc4DD073734dA055fbF44a2b4667d5E5fE5d2`; only `decimals()` answers. Staking
happens on Ethereum, so a Base-side strategy could only acquire it by swapping at
a market price with no redemption path — making its mark a manipulable DEX price
rather than a redeemable NAV. ViFi's AYC design requires the opposite.

### Why Chainlink carries a central-bank rate (D8)

**Superseded by D104.** The protocol no longer reads Chainlink. This section records why D8 held until then.

`O_R` is the CBN rate. Measured 2026-09-01 against the feeder's own source
(`cbn.gov.ng/api/GetAllNFEM_RatesGRAPH`, field `weightedAvgRate`):

```
CBN NFEM  Sep-01-2026 : 1,329.43
CBN NFEM  Aug-31-2026 : 1,332.94
Chainlink (8 min old) : 1,333.01     0.005% from the Aug-31 print
```

Since the 2023 float the CBN's published rate *is* the market-determined NFEM
weighted average, so the two series coincide. Two caveats stand: Chainlink
appears to lag the CBN print by roughly a day, which matters to an exit floor of
`min(recorded, TWAP)`; and only `OracleZk` proves the CBN print itself, so it
remains the production answer if the windows ever diverge as they did pre-2023.

## What we own

Counted at the end of milestone 1 with `find src -name '*.sol'`; **raw** is every
line, **code** drops comment and blank lines. Both are given because neither is
self-evidently the right one and only one of them is comparable to a number
someone else counted.

| Contract | Purpose | raw / code |
|---|---|---|
| `FT.sol`, `RT.sol` | ERC-20s, mint/burn gated to the core | 60 / 38 |
| `Core.sol` | `split` against `O_R`; holds the float `A_U`; custodies both LP positions; books `NAV_LP`; exposes `nav() = A_U + Σ NAV_LP`, `putFloat`, `drawFloat`, `maxDraw`, the deployer-gated pool openers, and a one-time `setFloatStrategy` binding that gates the float pair. `recombine` is milestone 2 | 365 / 203 |
| `CoreFloatStrategy.sol` | Yearn `BaseStrategy`: `_deployFunds` → `putFloat`, `_freeFunds` → `drawFloat`, `_harvestAndReport` → `nav()` plus any idle asset, and `availableWithdrawLimit` → `core.maxDraw()` plus idle. **Not** `maxWithdraw`, which is `external` on the TokenizedStrategy singleton and cannot be overridden | 52 / 22 |
| `ChainlinkRateSource.sol` | `O_R` behind the one-function `IRateSource`, so the source swaps for `OracleZk` without touching the core | 31 / 19 |
| `Addresses.sol` | the rented addresses, each with the answer that identified it | 32 / 14 |
| ~~`SUSDSStrategy.sol`~~ | Deferred to milestone 2 — genesis needs no yield leg | — |
| `interfaces/` | Hand-written for the **Vyper** vendors only — Curve's pool and factory, Yearn's vault and factory. Neither ships a Solidity header to import, and every other vendor surface is submoduled. Each carries only the members a test actually calls, and their signatures are pinned by fork assertions, the same tripwire the addresses get | 98 / 52 |
| **Total** | | **638 / 348** |

The pre-genesis draft estimated ~600 and the measurement came in at 638 raw, so
the estimate held. It held for a reason worth stating: taking D9 and D11 moved
float custody, position custody and `nav()` in-house, which is where canon puts
them, and `Core.sol` is 57% of the owned surface as a result.

## Milestone 1 — genesis (delivered)

The first deliverable. One fork test, mostly deploy-script wiring:

1. Deploy `FT` (vNGN), `RT`, `Core`; register NGN with its parameters; bind `O_R` to the Chainlink aggregator
2. `deploy_new_vault(USDC, …)` on the Yearn factory; deploy `CoreFloatStrategy`; `core.setFloatStrategy(address(strategy))`; `set_role` and `set_deposit_limit` (the factory records a role manager but grants it nothing, and a fresh v3 vault caps deposits at zero, so neither is optional either); `add_strategy`; `update_max_debt_for_strategy` sets the float cap. **The bind is not optional** — `putFloat`/`drawFloat` are gated on it, so without it step 4 reverts `NotFloatStrategy`. It must be called by the address that deployed the core, which is recorded immutably at construction. The vault carries **one** strategy in M1 — `SUSDSStrategy` and the AYC cap belong to milestone 2, where yield is actually exercised
3. LPs deposit USDC into the vault and receive shares
4. `update_debt(CoreFloatStrategy, x)` → `putFloat(x)` → the core's `A_U = x`
5. The core splits from `A_U` at `O_R`; `PoolManager.initialize` the RT/FT pool at `P_R = O_R`; mint the full-range position, owned by the core
6. `deploy_plain_pool([FT, cNGN], A, fee)`; the **Issuer** seeds it 1:1 as first Guarantor, so `S_G > 0` from birth (protocol#50, §7.1.1)
7. Assert the genesis invariants: `P_R = O_R`, `S_G > 0` (as the Issuer's LP *balance*, not
   `add_liquidity`'s return), `nav()` conserved against the USDC that entered the float, and
   the opening ratio per CM §5.8 — checked as **value parity between the pool's own custodied
   balances**, cNGN scaled by `1e12`.

   Not `get_virtual_price() ≈ 1e18`: that **cannot fail on a first deposit**. Curve NG mints
   `mint_amount = D` when `total_supply == 0`, so `get_virtual_price() = D·1e18/totalSupply`
   is `1e18` identically for any opening ratio — confirmed empirically against a 3x-lopsided
   seed. The `1e12` scaling reproduces Curve's own internal `rate_multiplier`
   (`10^(36-decimals)`), so the parity check is mechanism-identical rather than a heuristic.

**The adversarial test that belongs here**, because it is the sharpest new risk
in D11: Yearn's debt allocator may call `_freeFunds` on any rebalance, which is
`drawFloat`. Assert that an allocator withdrawal exceeding `core.maxDraw()` is
refused — that the vault cannot break a core solvency constraint while behaving
correctly by its own rules.

### Result

`test_genesis_endToEnd` in `test/Genesis.t.sol` runs all seven steps in one fork test.
The suite is **55 tests across 8 files**, of which **49 are fork tests** pinned at
`Addresses.FORK_BLOCK` — every contract that inherits `ForkFixture`, whose `setUp`
calls `createSelectFork` against the pin. The other six are `test/Tokens.t.sol`, which
is `contract TokensTest is Test`: plain unit tests over `FT` and `RT` that select no
fork of their own. `make poc-test` passes `--fork-url $RPC_BASE` to the whole run, so
those six execute against Base at **head**, unpinned. A green run therefore means the
fork was real for the 49 that select it, not for all 55. The four invariants, observed:

| | Invariant | Observed at the pinned block | Constrains |
|---|---|---|---|
| I | `P_R = O_R` | `rho() = 1333013410114905755950` against `oR() = 1333013410114905755951`, both WAD — one wei apart | the **contract** |
| II | `S_G > 0` from birth — **superseded, D19/D22** | `26660268202298057559510000`, held by the Issuer as an LP balance | the **harness** |
| III | nav conserved | `nav() = 99999999999` against the `100000000000` that entered the float: `A_U = 50000000000` plus `NAV_LP = 49999999999` | the **contract** |
| IV | the Curve pool custodied both legs in full — **superseded, D19** | FT `13330134101149057559510000` against cNGN·1e12 `13330134101149000000000000` — 5.76e10 apart, inside the 1e12 granularity of cNGN's last digit | the **harness** |

**Two of the four constrain the harness, not the contract, and the table used to hide it.**
I and III are pinned by mutations to `src/`: a wrong price or a wrong mark breaks them. II
and IV are pinned only by mutations to the test, and IV is the sharper case. `_issuerSeed`
sizes the cNGN leg as `cngnLeg = ftOut / 1e12` from `split`'s own return value
(`test/Genesis.t.sol:125`), so `cngnHeldInWad ≈ ftHeld` holds **by construction** and moves
with `split`'s output even if `split` is wrong. **No first-party formula can break invariant
IV.** What it does verify is real and worth checking — that Curve took both legs in full and
custodied them, which a transposed coin order or a fee-taking pool would break — but that is
a property of the *rented pool*, not the opening ratio of CM §5.8, which is what this row
used to be labelled. Sizing `cngnLeg` from `usdcIn` and `O_R` directly rather than from
`split`'s return would turn IV into a real constraint on the contract (the test's own
comment at `:118` notes the two are numerically equal today, so the swap is free); that is
not written. `test/Genesis.t.sol:149-152` already makes the same concession for II.

**M2a retired II and IV, and the two rows that were only ever the harness's are the two it
took.** D19 moved the G-book off Curve onto a Uniswap v4 pool priced by a hook this project
owns, and D22 made `S_G` that hook's `shares` row, so there is no Curve pool custodying a
pair and no LP balance to read: `_issuerSeed` and the `add_liquidity` call it drove are both
gone from `test/Genesis.t.sol`, which now ends on the two invariants that are its own.
`S_G > 0` from birth did not lapse with them — it moved to
`test_seedCurrency_givesTheIssuerGenesisGuarantorShares`, which asserts the Issuer's `shares`
row IS the whole G-book, a strictly stronger statement than the LP balance II read.
Invariant IV has no successor and needs none: it was a property of the rented pool.

The narrowed `test_genesis_endToEnd` numbers its own two invariants **I** and **II**. Those
are this table's **I** and **III**. Two rows of the mutation table below therefore name code
this tree no longer has; they are kept as the milestone-1 measurement they are, marked in
place.

Each was checked by mutation rather than by reasoning, because two of the four
originally could not fail at all and reasoning is what let them through. The
mutations are marked **src** or **test** for the reason above:

| Mutation | Where | Fails |
|---|---|---|
| `_sqrtPriceX96FromOr` opens the pool at `2·O_R` | src | I, `2666026820229811511901 !~= 1333013410114905755951` |
| `_issuerSeed` seeds a third of the cNGN leg — **M1 only, `_issuerSeed` deleted with Curve (D19)** | test | IV, off by `8.9e24` |
| the Issuer never calls `add_liquidity` — **M1 only, `add_liquidity` is Curve's (D19)** | test | II, `0 <= 0` |
| `seedVpamm` stops decrementing `aU` | src | III, `149999999999` |
| `navLP()` returns `0` | src | III, `50000000000` |
| `navLP()` reverts to the superseded par-sum mark | src | III, `149999999999` — the 2x this design already rejected once |
| `putFloat` books `A_U` without pulling the USDC | src | the custody readback in step 4, `0 != 100000000000` |
| `setFloatStrategy` is not called | test | step 4 reverts `NotFloatStrategy`, which is the claim above stated as a test |
| the pool is opened upside down (**both** the `_sqrtPriceX96FromOr` branch and `rho()`'s) | src | III, `75000014069` — **not** I, which survives it exactly. An inverted price strands a leg at mint, so conservation catches what the price equality cannot |

That last row is why invariant I is not the vpAMM's real check. The direct
rejections of an inverted pool are `test_genesis_vpammOpensAtPrEqualsOr`'s
off-chain-derived sqrt price and its tick sign, and both orderings are exercised:
which one the fixture's core takes is a function of the test contract's deployment
nonces, and it flipped from RT-first to FT-first the moment `setUp` gained the
TokenizedStrategy stand-up, so the paired test now searches for whichever ordering
the fixture did *not* land on. That stand-up has since been deleted (Layout, below),
which moves the nonces again — and the search is exactly why that costs nothing.

**What genesis established.** A rented Yearn v3 vault reaches the core's float
without the core giving up custody: `deploy_new_vault` → `set_role` →
`set_deposit_limit` → `add_strategy` → `update_max_debt_for_strategy` → an LP
`deposit` → `update_debt` → `putFloat` → `A_U`, driven end to end rather than
short-circuited by calling the strategy directly. The core custodies the v4
position and books `NAV_LP` off the PoolManager's own ledger (D9). The G-book is
the Curve LP token and cost zero owned lines (D10). And the vault cannot pull float
the core has committed — `availableWithdrawLimit` refuses it before `_freeFunds`
is reached (`test_allocatorCannotDrawCommittedFloat`).

**What renting the price costs: reported NAV is third-party manipulable.**
`CoreFloatStrategy._harvestAndReport` returns `core.nav()`, which carries `navLP()`, which
is marked off `rho()` — the live `slot0` of a **public, hookless, `fee = 0`** v4 pool. Any
address may swap RT/FT and move that mark, and at `fee = 0` a round trip costs only price
impact. `report()` is where a moved mark would latch into the vault's price per share. This
is the direct cost of renting a public AMM for the price rather than writing a hook that
could restrict who trades against it, and it is the bill for D4.

**Solvency survives it**, and the reason is worth stating precisely.
`availableWithdrawLimit` is bounded by `maxDraw()`, and no swap moves `aU`: a
manipulated mark cannot make the core release one dollar more USDC than the float actually
holds — that is the ceiling `test_allocatorCannotDrawCommittedFloat` pins.
**That bound used to read `maxDraw() = aU`, which was true about swaps and silent about the
touch.** Termination ends `aU += vaultTake` while the impairment that opened the collateral
door is still unbooked — the raise writes down only what it raised, and `markYield` refuses
past the Vault claim — so the float ledger could stand well above custody with nothing in
this getter to say so: measured at 51,570.63 against `value(AUM)` of 11,064.63, where
whoever withdrew first took the lot. `maxDraw()` is now the float less the unbooked residual
`M_U - value(AUM)`, which is exactly the write-down `markYield`'s stage 2 would apply to
`aU`, applied at read time. `A_U` is stage 1 of the Vault claim (core-maths section 5.5, stage 2), so
the junior float absorbing first is canon's ordering rather than a new rule. What a moved mark
does reach is the *share price*, which is a value-transfer surface between LPs rather than a
drain. Neither is exercised at milestone 1: no test swaps against the vpAMM, so `rho` never
leaves the price `openVpammPool` opened it at, and the two `report()` tests mark against an
unmoved pool. Milestone 2 step 3 is the first swap against that pool and so the first time
the mark can move, which is when the mark's source — spot, a TWAP, or the
`min(recorded, TWAP)` the exit floor already contemplates — has to be settled.

**What genesis did not establish.** Nothing round-trips: no swap on either leg, no
`recombine`, no redeem, no yield — that is D2's success bar and it is milestone 2
entire. `SUSDSStrategy` is not written and the vault carries one strategy, so the
allocator never chooses between float and yield. `A` is unmeasured. The exit floor,
the async epoch semantics, the cooldown τ, the L-book limit policy and `OracleZk`
are all still absent, exactly as "What this does not prove" says.

## Milestone 2 — the round trip

One fork test is the spec:

1. Start from the milestone-1 genesis state: both pools live, `A_U` funded, `S_G > 0`
2. Deposit USDC → `Core.split` → assert `FT` and `RT` balances against `O_R`
3. Swap RT/FT on the v4 pool; assert the delta
4. Swap FT/cNGN on the Curve pool; assert slippage against `A`
5. `Core.recombine` back to USDC
6. Yearn vault: deposit USDC, `update_debt` into `SUSDSStrategy`, roll time, `report()`, assert NAV rose, redeem
7. Override the aggregator with `vm.mockCall` and assert the re-mark

**Superseded by D19/D22.** As planned in milestone 1: the G-book (D10) needs no contract of
ours; the Issuer's genesis seed leaves them holding the Curve LP token, that balance is `S_G`,
a later Guarantor joins by calling `add_liquidity`, and the Thm-2 unwind is inherited rather
than implemented. None of that survives M2a — the G-book is a Uniswap v4 pool priced by
`SSAMMHook`, `S_G` is a row in that hook's own `shares` ledger, and there is no LP token, no
`get_virtual_price()` and no `add_liquidity` to call. The unwind is `removeLiquidity` on the
hook. Kept as the record of what was planned.

## Open questions the first tests answer

- **Curve NG accepts `fee = 0`.** `deploy_plain_pool` deployed a live pool with `fee = 0`
  at `0x110b17fcB15406B8155A7fc67D4a06f8595e7653` on the pinned fork block; the deployed
  pool's own `fee()` read back `0`, so the factory stored the literal value rather than
  clamping it to a floor. Superseded: PLAN-M2a Task 6 retired the Curve integration
  (D19/D22), and `test_curveAcceptsZeroFee` in `test/Probes.t.sol` went with it — the
  ssAMM's fee is fixed at zero by `ViFiFactory`'s own registration check now, not by a
  rented factory's acceptance of the argument, so there is no live test behind this bullet
  any more.
- **`deploy_new_vault` is permissionless on the Base 3.0.4 factory.** `lp`, an address
  holding no roles, called it directly and got back a vault. Established by
  `test_yearnDeployNewVaultIsPermissionless` in `test/Probes.t.sol`.
- **Yearn's allocator honours a strategy's withdraw limit, so core solvency can gate
  `drawFloat`.** `TokenizedStrategy.withdraw` checks `assets <= _maxWithdraw(owner)` and
  reverts `ERC4626: withdraw more than max` *before* it calls `freeFunds`, and
  `_maxWithdraw` is where `availableWithdrawLimit` is consulted; `freeFunds` has exactly
  one call site, inside `_withdraw`, reachable only through `withdraw`/`redeem`. So the
  ceiling has no bypass, and `Core.drawFloat`'s own bound is the backstop behind it rather
  than the thing being relied on. The mechanism is `availableWithdrawLimit`, not a
  `maxWithdraw` override — `maxWithdraw` is `external` on the TokenizedStrategy singleton
  and cannot be overridden. Established by `test_allocatorCannotDrawCommittedFloat` in
  `test/FloatStrategy.t.sol`.
- **A v4 pool initialises with a static `fee` of `0` and no hook.** `openVpammPool` does it
  with `IHooks(address(0))` and `fee = 0`, and the pool then accepts a full-range position and
  prices it back at `O_R`. Established by `test_genesis_vpammOpensAtPrEqualsOr` in
  `test/Genesis.t.sol`.
- **A Yearn v3 allocation reaches `putFloat`, so the float pair really is rentable.** A vault
  the factory deployed, given roles and a deposit cap and a debt cap, moved an LP's whole
  deposit into the strategy on `update_debt` and the strategy passed it straight to the core:
  `A_U` read the full `100000000000` and the vault kept nothing idle. D11 asserted the shape
  fits; this is the shape being driven. Established by `test_genesis_endToEnd` in
  `test/Genesis.t.sol`.

Two remain open after genesis. Both belong to **milestone 2**, and neither is a question
genesis could have answered:

- **What `A` does the FT/cNGN pair want?** A measurement, not a choice, and `A` only shows
  itself once the pool is traded against. Genesis needs a pool that opens at parity, which
  any sane `A` gives; `SSAMM_A = 100` is the placeholder it uses. Milestone 2 step 4 is the
  first trade against it, so that is where the number comes from.
- **Does the strategy's claim on `nav()` survive a second funder?** `_harvestAndReport`
  returns the *whole* core's NAV as this one strategy's claim. That is exact at milestone 1
  and genesis is what makes it exact — `setFloatStrategy` binds one address once, `A_U` has
  no other source, and every `NAV_LP` term is seeded out of `A_U` — but nothing enforces it
  and no test pins it. Milestone 2 adds `SUSDSStrategy` to the same vault (step 6), which is
  the first time a second strategy exists, so the question has to be answered before that
  lands rather than after.

## What this does not prove

This section describes milestone 1. The current code differs: `MetaVifi` is the core,
`VifiUSDC` is the ERC-7540 vault, `vpAMMHook` guards the vpAMM, and `ssAMMHook` holds the τ
commitment lock.

D9 and D11 close the custody gap the earlier draft carried: the core holds both
positions and books `NAV_LP`, exactly as `Valuations.nav` requires, and the
vault's claim runs through `nav()` rather than through position ownership. There
is no L-book contract to rent or write, because canon puts that custody
core-side.

What remains absent is the limit **policy** — `deltaMaxR`, `removableLiq`,
`depthCapacityUsd`, `partition`. `vifi-v4-hooks` carries these on `LBook`. They
are pure read-only math over pool state, so they belong in a library rather than
a contract, and nothing in either milestone needs them. Deferred, not solved.

The G-book needs nothing at all (D10). A Curve NG pool **is** its own ERC-20, so
the LP balance is `S_G`, `get_virtual_price()` is NAV per unit, fee accrual is
that price rising, and `remove_liquidity` is the balanced unwind — four
properties in **zero owned lines**, against the 370 LoC of hook `vifi-v4-hooks`
needed because v4 forces custody into the hook and Curve does not.

> **Superseded by D19/D22, and worth keeping for the number.** M2a took exactly the path this
> paragraph priced: the G-book is now a Uniswap v4 pool, `S_G` is a row in `SSAMMHook`'s own
> `shares` ledger, and the four inherited properties are implemented rather than rented. The
> estimate held. `vifi-v4-hooks` was cited at 370 LoC; `src/SSAMMHook.sol` measures 616 raw /
> **324 code** by this document's own counting rule. So "zero owned lines" was true of Curve
> and is the real price of leaving it — the reason being the one stated here, that v4 forces
> custody into the hook.

Cooldown τ stays absent: a bare LP token has no lockup, and no rentable vault
supplies one — Yearn's `profit_max_unlock_time` unlocks profit, not principal. τ
is the one Guarantor property that would cost owned lines (~80) if in scope.

Also unproven: the Guarantor lifecycle past genesis seeding (D2), async ERC-7540
epoch semantics — Yearn v3 is synchronous, so the settlement exit floor cannot be
expressed — and oracle integration, since D8 reads Chainlink rather than
`OracleZk`.

## Prior art, and the one thing that is not rentable

`vifi-v4-hooks` rents no vault infrastructure. It writes 1,526 LoC of it —
`VifiUSDC` (708), `RecallVault` (338), `IERC7540` (47) and an AYC adapter layer
(433) — and rents only the yield *venues* beneath: Sky PSM3, ERC-4626, Pendle SY.
Its split is the inverse of this design's.

Those 708 lines are not incidental. `VifiUSDC`'s own doc block defines them as
the async epoch model: deposits mint at `p = N/s`, redemptions are epoch-batched,
"the cutoff fixes quantity never price", fulfilment prices at `p_E = N/s`, and
what the float cannot pay settles pro-rata at the marks with the remainder
queued. Nothing rentable is async — Yearn, MetaMorpho and every ERC-4626 settle
at the live price-per-share, and ERC-7540 implementations exist but not behind a
permissionless factory. So the largest offloadable block in the protocol is the
one that cannot be offloaded. This POC does not rent it; it omits it (D2), and
that omission is the single biggest reason the ~350 versus 5,820 comparison
flatters this design.

Its `SkyPsmAdapter` is 78 LoC against the same PSM3 address recorded above,
which is the best available estimate for `SUSDSStrategy`.

## Conventions

The root `AGENTS.md` governs the production protocol, not this POC. What carries over:
the `0.8.30` pin, SPDX on line 1, Conventional Commits (hook-enforced, and `poc` is **not**
an allowed scope — use the scopeless form), `forge fmt`, `test/` mirroring `src/`, and
`test_<function>_<condition>` naming.

What does not: section and figlet banners, a central `Errors.sol`, `<Contract>Storage.sol`
bases, and NatSpec-on-the-interface-only. Those exist for an audited, upgradeable protocol
under EIP-170 pressure. None of that applies to a few hundred lines of fork-test code, and
the ceremony is part of what this POC is measuring the absence of. Errors are declared on the
contract that reverts with them.

**Core state-setting convention.** Three tiers, and which one an entry point takes is a
decision rather than a default:

1. **Configuration pointers: deployer-gated and once-only.** `setFloatStrategy` and
   `openVpammPool` are callable only by the immutable `deployer`
   recorded at construction, and each may run exactly once. `seedVpamm` takes the deployer
   gate but is deliberately **not** once-only — it is an operation, not a pointer, and every
   call is bounded by `maxDraw()`.
2. **The float pair: gated on the bound strategy, not the deployer.** `putFloat` and
   `drawFloat` carry `onlyFloatStrategy`, which is what makes the Yearn allocator — and not
   an operator — the only thing that can move float in or out.
3. **`split`: gated on the bound router. `unlockCallback`: open to the PoolManager by
   design.** `split` used to be **permissionless**, on the reasoning that minting the two legs
   against `O_R` was the protocol's public entry point. That reasoning went with the
   caller-chosen recipient. M2b Task 2 removed it — canon's core-maths section 1 (the holdings split) routes
   `USD ↔ (Z_R, Z_F) ↔ (X_R, Y_F)` as **vault-side** liquidity, not as a user door, and with
   nothing handed back an open `split` takes a caller's USDC and returns them nothing. So it
   carries `onlyRouter`, a deployer-set once-only pointer built exactly like `setFactory` and
   `setFloatStrategy`; the router composes the mint leg with the forward swap that delivers a
   user their `W_F`. Unset, nothing can mint. `unlockCallback` is gated on the PoolManager,
   the only address that may call it and only ever inside a lock v4 has already established.

   **`onlyRouter` is slated to go, and the removal is not a one-line deletion** (decided
   2026-09-08, mechanism deliberately left open until the impairment waterfall is complete).
   The router is meant to be permissionless — anyone may deploy one — and the obstacle is that
   the coupling runs **both** ways: `expansion` and `contraction` call OUT into the bound
   router mid-body and trust what comes back, which is the other half of what the gate buys.
   `vifi-v4-hooks` carries no router binding at all, by inverting the direction — its router
   performs the swap and hands the core the result. The competing shape, `MetaVifi` reabsorbing
   the `unlockCallback` M2b moved out, is now hard-constrained by the EIP-170 overage recorded
   in the M7 block above.

Read that as a whitelist rather than as a rule with exceptions. The gap the reviews found
was an unguarded **pointer**, not an unguarded entry point in general: three separate
reviews independently flagged the same thing, on `putFloat`/`drawFloat`, on `openSsammPool`
(since deleted with Curve, D19), and on the vpAMM pair. An unguarded pointer is not a POC-scope shortcut, because the POC's
central claim is that the **core** custodies the positions, and a core whose pointers any
address can set custodies nothing.

## Layout

This section describes milestone 1. Today the core is `src/MetaVifi.sol`, the vault is
`src/vault/VifiUSDC.sol`, and the hooks are `src/hooks/vpAMMHook.sol` and
`src/hooks/ssAMMHook.sol` (with the τ commitment lock).

```
src/            Addresses, ChainlinkRateSource, FT, RT, Core, CoreFloatStrategy, interfaces/
test/           ForkFixture, the probes, the genesis suite
DESIGN.md       this file
```

A `TokenizedStrategyBootstrap` used to sit beside `ForkFixture`, and **it is gone.** It
existed because Yearn's `BaseStrategy` delegatecalls a hardcoded singleton address, and the
submodule was pinned to a revision where that address is a Foundry testing placeholder
holding no code on Base — Yearn's own comment says so. A delegatecall to a codeless address
*succeeds* with empty returndata, so the strategy constructed without initialising and then
answered nothing; the fixture papered over it by deploying a `TokenizedStrategy` and
`vm.etch`ing its runtime onto the address. Re-pinning the submodule to the `v3.0.4` tag
removed the need: that tag's constant is the singleton Yearn really deployed, which is
already present at the pinned fork block. The suites that used the bootstrap now exercise
**the same singleton a deployment will** — strictly better evidence than an etched copy, and
one less fixture whose nonce arithmetic every other deployment had to be positioned against.

The repository's existing `foundry.toml` needs one change, not none: `src = "src"`,
`test = "test"`, `libs = ["lib"]`, and its remappings already cover `@forge-std/`,
`@openzeppelin/` and `@uniswap/v4-core/` — the last unnarrowed, which matters because
`LiquidityAmounts` lives under `lib/v4-core/test/utils/`. What it did not cover is that
Yearn's `tokenized-strategy` is written against OpenZeppelin v4 (`Math.Rounding.Down`,
renamed `.Floor` in v5) while first-party code is on v5.6.1, so `@openzeppelin/` is
additionally remapped **in the `lib/tokenized-strategy/` context only**, onto that
submodule's own pinned v4.9.5. A context remapping is what keeps the two versions from
being a choice: Yearn's sources see theirs, ours see ours, and neither is patched.

`make poc-test` runs the suite against `--fork-url $RPC_BASE`, refusing to start if that
variable is unset: the 49 tests that inherit `ForkFixture` select the pinned fork
themselves and would fail loudly without it, so a run without the guard would be a green
report on nothing.

**The suite needs an archive-capable RPC, and it is not CI-wired.** `RPC_BASE` must be an
**archive** endpoint: `FORK_BLOCK` is 50753601, and a public node serves it only until the
block falls out of that endpoint's state-retention window, after which the whole suite
fails. The repo's committed gates cannot run this branch as they stand — `buildspecs/pr.yml`
and `buildspecs/coverage.yml` both hardcode `RPC_BASE: https://mainnet.base.org` under a
comment reading "nothing forks in tests today", which was true when it was written and is
false now that 49 of the 55 tests fork; and `pr.yml` additionally sets
`FORGE_SNAPSHOT_CHECK: "true"` against a `snapshots/` directory this branch deleted along
with the rest of the parent protocol (D1). None of that is fixed here. Running the POC suite
is a local operation with an archive `RPC_BASE` set, and wiring it to a gate — a keyed RPC
secret, and a decision about the snapshot check — is work this milestone did not do.
