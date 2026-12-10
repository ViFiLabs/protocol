# M10 Task 1 — the extraction seams, measured

> A spike. Every seam below was built, measured and reverted. Nothing here is a prediction.

Baseline: `MetaVifi` **24,384 B**, margin **+192**, 440 passing / 30 suites, HEAD `a07d4bd`,
`optimizer_runs = 200`, `via_ir = true`. Sizes are `forge build --sizes`, `[profile.default]`,
row `MetaVifi` — not `MetaVifiHarness`, which carries +114 B over it and therefore hits the wall
first.

---

## 0. The mechanism, verified before anything else was measured

`ExitMath.optimalR` flipped `internal` -> `external`, nothing else changed:

| | `MetaVifi` | `ExitMath` | `contraction` median |
|---|---:|---:|---:|
| `internal` (HEAD) | 24,384 | 57 | 286,609 |
| `external` | 24,170 | 1,063 | 289,823 |
| **delta** | **-214** | **+1,006** | **+3,214** |

Three facts fall out of that one line and they govern every number below.

1. **The lever is real.** `internal` is inlined and the 57-byte artifact is a stub; `external`
   moves the code to a separate deployment reached by `DELEGATECALL`.
2. **Bytes saved on `MetaVifi` are NOT the library's size, and the gap is enormous.** 1,006 bytes
   of library bought 214 bytes of headroom, because `via_ir` had already inlined *and
   specialised* `optimalR` into its two call sites, and because the stubs replacing them are not
   free. Every seam below shows the same gap; two of them show it so wide that the seam loses.
3. **A `DELEGATECALL` here costs ~2,300-3,300 gas** — `optimalR` itself reports 2,312 avg and the
   call site pays the rest. That matches the plan's ~2,600 estimate.

**The rule of thumb that follows, and it is the whole of the analysis:** a seam pays only when the
bodies it removes are large relative to `(number of call sites) x ~200 B of call-site encoding`.
Small-bodied, many-argument seams (Realization, Airlock) lose. Large-bodied, few-call-site seams
(Depth, Termination, Waterfall) win.

---

## 1. The per-seam table

Gas is the **median** from `forge test --gas-report` over a fixed 14-suite set, so call counts are
identical across variants and the deltas are like-for-like. `expansion` / `contraction` are the
hot path — they run on every user swap.

| seam | `MetaVifi` | bytes saved | library B | gas on its hottest caller | hot-path gas | storage refs |
|---|---:|---:|---:|---|---|---|
| **Depth** — `addDepth`, `removeDepth`, `_removeDepth`, `_pushVpamm`, `_pullVpamm`, `_mintVpamm`, `_reserves` | 22,059 | **-2,325** | 9,742 | `realizeForLoss` +10,033, `addDepth` +3,439, `removeDepth` +2,697 | `contraction` **+3,288** | 1 (written) |
| **Marks** — full, as briefed | 22,631 | **-1,753** | 5,944 | `oR` +3,154, `pR` +3,017 | `expansion` **+3,902**, `contraction` +3,743 | 2 (read-only) |
| **Waterfall** — `_absorbStage`, `markYield`, `_impairmentResidual`, `_vaultClaimTotal`, `_escrowTotal` | 23,232 | **-1,152** | 3,333 | `markYield` +5,664, `realizeForLoss` +4,149, `terminate` +3,491 | **0** | 3 (2 written) |
| **Entry/exit** — `expansion`, `contraction`, `_mint`, `_splitFee` | 23,604 | **-780** | 8,021 | — | `expansion` **+6,151**, `contraction` **+5,918** | 2 (written) |
| **Termination** — `terminate` | 23,831 | **-553** | 8,340 | `terminate` **+791** | **0** | 2 (1 written) |
| **Airlock** — `putFloat`, `drawFloat`, `pushToHub`, `pullFromHub`, `deployHubToHeadroom`, `convertExcessHeadroom`, `_deployToHeadroom`, `rr` | 24,283 | **-101** | 2,466 | `pushToHub` +3,325, `convertExcessHeadroom` +3,238, `putFloat` +3,105 | **0** | 2 (written) |
| **Realization** — `residualDepth`, `liquidCapacity`, `liquidCapacityTotal`, `_realizationNeed`, `_realizationShare`, `realizationShare` | 25,614 | **+1,230** | 5,606 | `residualDepth` +3,123, `liquidCapacity` +2,296 | 0 | 2 (read-only) |

Library sizes are as built in this spike, with each library carrying its own inlined copies of the
shared read-only helpers (`_headroom`, `_escrow`, `_priceFrame`, `_reserves`, `pR`, `rho`,
`liquidCapacity`, ...). That duplication costs the library, never `MetaVifi`, which is exactly
why it is the right shape.

### Marks does not behave the way Ruling 2 assumed

The briefed grouping hides which half pays, so it was decomposed:

| Marks variant | `MetaVifi` | bytes saved | hot-path gas |
|---|---:|---:|---|
| **views only** — `_marks`, `_feesOwed`, `navL`, `navLP`, `rho`, `pR`, `dMark`, `oR`, `cU` | 25,154 | **+770 — LOSES** | 0 |
| **plumbing only** — `_priceFrame`, `_positionAmounts`, `_fullRange`, `_lambda`, `_fundedR` | 23,599 | -785 | `expansion` +3,902 |
| **both together** | 22,631 | -1,753 | `expansion` +3,902 |

Ruling 2 is right that Marks is the **safest** seam: every member is a view, nothing writes
through a storage reference, and the silent-corruption class genuinely does not arise. It is not
right that Marks is therefore the cheap one. The half that is safe *and* off the hot path — the
views — **costs 770 bytes**. The half that pays is `_priceFrame` / `_positionAmounts` /
`_lambda` / `_fundedR`, and those are precisely the members `_mintVpamm`, `_pushVpamm`,
`_pullVpamm` and `_mintLegs` call, which is why the full seam bills `expansion` +3,902.

Note also that the three rows are wildly **non-additive**: -785 and +770 sum to +15, and the two
together measure -1,753. Once the plumbing has left, `_marks` and the views stop pulling
`_positionAmounts` back in, and the marginal value of the views flips from +770 to -968. **Task 2
must re-measure after every landing and must never sum this column.**

---

## 2. The recommended stack, built and measured as one

Depth **minus `_reserves`** (so `contraction` keeps its inlined reserve read) + Waterfall +
Termination, all three at once:

| | `MetaVifi` | margin | `expansion` | `contraction` |
|---|---:|---:|---:|---:|
| HEAD | 24,384 | +192 | 266,510 | 295,159 |
| the three seams together | **19,438** | **+5,138** | 266,496 (**-14**) | 295,082 (**-77**) |

**-4,946 bytes, and the hot path does not pay a single unit of gas.** The suite is **440 passing
/ 30 suites with no edit anywhere under `test/`** — Foundry deploys and links the libraries
automatically for tests, so Ruling 4's linking work is real for `foundry.toml` and the deploy
scripts but not for the test harness.

The stack is **super-additive**: the three seams measured alone are -2,325 (with `_reserves`),
-1,152 and -553; together, and with `_reserves` deliberately left behind, they are -4,946. Once
`_pushVpamm`, `_pullVpamm` and `_mintVpamm` have all gone, `_priceFrame`'s last consumer is
`_positionAmounts` and `via_ir` folds the pair.

Gas lands only where it should — on incident and operator paths, never on a user swap:

| path | HEAD | stack | delta |
|---|---:|---:|---:|
| `realizeForLoss` | 473,957 | 483,078 | +9,121 |
| `markYield` | 80,656 | 86,320 | +5,664 |
| `addDepth` | 225,655 | 229,094 | +3,439 |
| `removeDepth` | 206,806 | 209,503 | +2,697 |
| `terminate` | 338,044 | 338,876 | +832 |
| `navL` | 89,270 | 89,108 | -162 |

---

## 3. How much headroom we actually need

Not estimated — **built on pristine HEAD, measured, reverted.**

**Stage 4, the Beta rung.** Canon §5.5 stage (4) (`core-maths.md:429`) is the row `(0, 0, 0, -y, 0 | 0, -y)`: a `B_U`
decrement reached only past all realized vault equity. Implemented as a `BetaRent` member on
`VaultStage`; a `c.bU` arm in each of `_absorbStage`'s two ternaries; the eligibility change; and
the two drive sites in `markYield` and `realizeForLoss`.

**Measured: 24,384 -> 25,062 = +678 B.** One rung is 3.5x the entire current margin.

**Stage 5, the payment rule and the coverage snapshot.** Canon §5.5 stage (5) (`core-maths.md:429`): "Only past the
entire rent claim, the Fiat stage — a *payment rule*, not a bucket decrement: `V_F(W_F)` claims
settle pro-rata from remaining custody at the locked rates." Implemented on top of stage 4 as a
`fiatCoverage` storage word; a `_fiatClaimTotal()` summing `V_F(W_F)` across the book at each
entry's settlement rate; the snapshot replacing `markYield`'s terminal `Core__ForcedRealizationRequired`
revert; and one `claimFiat(id, wF)` payment path.

**Measured: 24,384 -> 25,826 cumulative = +1,442 B, so stage 5 is +764 B marginal.**

That skeleton is deliberately the floor rather than the shape we would ship: no events on either
new rung (the event-surface check requires them declared on `IMetaVifi`), one **global** coverage
word where canon's partition is per-VFE, no weakest-first-by-ascending-`δ` ordering for the
termination cascade §5.5(3) mandates, and no `claimRent` or vault-claim collection at all.

### The target

| | B |
|---|---:|
| stages 4 + 5, measured skeleton | 1,442 |
| production shape of those two — events on both rungs, per-VFE coverage, weakest-first ordering | ~700 |
| the two remaining claim paths (Beta rent, vault claim), each `claimFiat`-shaped, measured at 764 for the first | ~700 |
| working margin, so the change after this one is an engineering decision and not a size negotiation | ~600 |
| **target** | **~3,450** |

**Call it +3,500 B of headroom — `MetaVifi` at or under ~21,100 B — with +2,500 the hard floor.**
Below 2,500, stage 5's production form alone re-opens the negotiation, and `MetaVifiHarness`'s
+114 B means the test build fails before the production one does.

A milestone that stops at Waterfall alone (-1,152) does **not** clear it. The recommended stack
clears it with 1,600 B to spare.

---

## 4. Extraction order

1. **Waterfall** (-1,152, zero hot-path gas, 3 storage refs). First, because Ruling 4 wants one
   library deployed, linked and green before a second is cut, and this is the seam whose failure
   mode is cheapest to discover: nothing on the hot path, and `markYield` / `realizeForLoss` /
   `terminate` are all directly covered.
2. **Depth, minus `_reserves`** (the largest saver). Leaving `_reserves` on `MetaVifi` is what
   keeps `contraction` at zero; moving it costs +3,288 gas per exit for a fraction of the bytes.
3. **Termination** (-553 for +791 gas on a once-per-incident path — the best gas-per-byte in the
   set). Land it third and re-measure: this is where the stack reaches -4,946.
4. **Stop.** The target is met. Marks-full is the only seam left that pays at all, and it costs
   `expansion` +3,902 for -1,753 B we do not need.

**Rejected, with the numbers:** Realization (**+1,230**, grows the contract), Marks-views-only
(**+770**, grows the contract), Airlock (-101 B for ~3,000 gas on every operator call — 7 stubs
for a tenth of a rung), Entry/exit (-780 B for **+6,151 gas on `expansion` and +5,918 on
`contraction`**, i.e. paying ~6k gas per user swap, forever, for a sixth of one seam).

---

## 5. What cannot move, and what makes seams lose

- **Modifiers cannot move.** `notTerminated`, `onlyRouter`, `onlyDeployer`, `onlyFloatStrategy`,
  `onlyFactory` all stay and keep gating the external entry point; only the body delegates.
- **A delegatecalled library cannot read the caller's immutables.** `usdc`, `poolManager`,
  `positionManager`, `deployer` and `rrMax` are `immutable`, baked into `MetaVifi`'s own
  bytecode, and unreachable from library code running in its storage context. Every extracted
  signature therefore carries 1–4 extra words, and **this is the dominant reason the small-bodied
  seams lose**: Realization's members are a handful of lines each but need four of them at six
  call sites, so the encoding exceeds the bodies removed.
- **`aU` cannot be passed as a storage reference.** Solidity takes storage pointers only to
  reference types, so every seam that mutates the float must return the new value for `MetaVifi`
  to write back (`(y, aU) = WaterfallLib.markYield(...)`). This is a live silent-corruption
  surface of exactly the class Ruling 2 wanted to avoid: a library that computes correctly but
  whose return is not threaded compiles, passes type-checking, and loses money. Every such call
  site needs a mutation test.
- **`maxDraw()`** is `return aU;` — a stub costs more than the body. Same for `oR` and `cU`.
- **`MetaVifiHarness.exposed_mint` calls `_mint`**, so extracting entry/exit is the one seam that
  genuinely forces a `test/` edit. It was made transiently, measured, and reverted; the seam is
  rejected anyway.

### The protected set, recounted

Counts taken from `MetaVifi.sol` with comment lines stripped first — the file is ~76% comment and
a naive grep counts docblock mentions as calls.

| member | plan's count | measured | verdict |
|---|---:|---:|---|
| `_currency` | 19 | **19** | confirmed |
| `notTerminated` | 8 | **8** | confirmed (and a modifier, so it could not move regardless) |
| `_headroom` | 7 | **7** | confirmed |
| `aycValue` | 4+ | **6** | confirmed |
| `liquidCapacity` | 4+ | **4** | confirmed |
| `_escrow` | 4+ | **3** | **correction** — `_escrowTotal`, `_absorbStage`, `markYield` |

`_escrow` has three callers, not four or more. The conclusion is unchanged: those three sit in two
different seams, so a domain-scoped move would still falsify it, and it stays on `MetaVifi`.

---

## 6. Concerns

1. **Seams are not additive and the interaction is large.** Marks-views is +770 standing alone and
   -968 marginal once the plumbing has gone; the recommended stack is -4,946 against a -4,030 sum
   of its parts. Task 2 must re-measure after every single landing.
2. **The `aU` write-back is the real silent-corruption surface**, not the storage references. The
   references are typed and the compiler checks them; a dropped return value is invisible.
3. **Every library must be deployed and address-linked into `MetaVifi`'s bytecode** —
   `foundry.toml` `libraries`, plus every deploy script. Foundry does this automatically for
   tests, which is why 440 passed with no `test/` change, and that convenience will hide a broken
   deploy path until someone runs one. Ruling 4's "one library, green, first" should mean green
   *through a deploy script*, not only through the suite.
4. **Pre-existing, not caused by this spike:**
   `Realization.t.sol::test_liquidCapacity_takesTheFiatBudgetArmDownToRhosResolution` (renamed
   from `...neverSelectsDefinition8sBoundOverTheFiatBudget` when it was fixed) **failed
   under `--isolate` on pristine HEAD `a07d4bd`** (and therefore under `--gas-report`, which
   implies it). AGENTS.md §11 says the suite runs `--isolate`; it does not here. It failed
   identically in every variant, so no delta in this report is affected, but it is a real gap
   between the committed convention and the committed test.
5. **Canon citation correction.** The brief cites `core-maths.md:864` for stage 4's eligibility
   change. Line 864 is Theorem 2's *Step 3 — seniority* (the junior-first ordering `C_U` -> vault
   equity -> `B_U` -> `V_F(W_F)`), which supports where the Beta rung sits but says nothing about
   which books it reaches. The eligibility claim is supported instead by §10's "the escrow
   partitions into its three claims — the Vault's share collapsing through the hub to the float,
   the rent and the user claim **held static awaiting collection**" (`core-maths.md:848`): a
   terminated book still carries a live `B_U`, while `_escrowTotal({liveOnly: true})` skips it.
   The substance of the brief is right; the anchor is wrong.
6. **The duplication is the correct shape but the scale of it should be stated.** Each library
   inlines its own copy of the shared read-only helpers (`_headroom`, `_escrow`, `_priceFrame`,
   `_reserves`, `pR`, `rho`, `liquidCapacity`, ...). The three libraries in the recommended stack
   measure **9,742 + 3,333 + 8,340 = 21,415 B of deployed code to remove 4,946 B from
   `MetaVifi`** — a 4.3:1 ratio. Every one of those bytes is deployment gas paid once against an
   EIP-170 limit none of them is near, and `MetaVifi` pays nothing for them, which is the trade
   we want. But a Task 2 that tries to shrink it by making the shared helper library itself
   `external` would chain a second `DELEGATECALL` per helper, and must not be done without
   re-measuring — that is precisely the shape that made Realization lose.
