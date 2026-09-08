# M8 — stage 3a, forced realization across all VFEs

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:subagent-driven-development.

**Goal:** Automate canon's partial realization — the mild half of stage 3 — so an impairment
past the Vault claim pulls depth pro-rata from every VFE before any venue is closed.

**Spec:** `core-maths.md` §5.5's stage 3 (`:429`), and Definition 8's `Δ^max_R` removal bound.

## What this is, and why it comes before stage 4

Canon splits stage 3 in two, and M7 built the second half first:

| | | built? |
|---|---|---|
| **3a** | **partial** unwind, pro-rata across every VFE's liquid realizable capacity, down to each one's `Δ^max_R` floor; proceeds land in `H_U` and absorb through the existing `H_U` row | **this milestone** |
| 3b | **full** unwind of a VFE that "must dip past its liquid capacity into the `Δ^max_R` reserve" — it "is no longer a functioning venue and terminates" | M7, `terminate(id)` |

So today a shortfall that partial realization *could* cover has no automatic path at all:
`markYield` reverts, `terminate` correctly refuses with `LiquidCapacityCovers`, and the only way
to realize depth is `removeDepth` — deployer-gated, sized by a caller rather than by the
residual. Building stage 4 before this would let the ladder reach the Guarantor's rent while the
gentler mechanism that spares it is still manual.

**No new primitive.** Canon: stage 3 "introduces **no new primitive** — it is a composition of
P8, Theorem 2, and the write-down rows". `removeDepth` already performs exactly this pull,
bounded by `residualDepth(id)`, proceeds landing in `H_U`. What is missing is the **driver**.

## Two things this milestone does NOT need, verified against canon before scoping

- **No `δ` ordering.** `:429` makes 3a **"pro-rata across all VFEs' liquid realizable
  capacity"** — an apportionment, not a sequence. `δ` appears only in the next clause, ordering
  **terminations**: "among VFEs at that depth, terminations proceed weakest-first by ascending
  `δ_i`". Since M7 terminates one VFE per explicit call, no ordering is reachable here. `δ`, the
  fee-velocity counter and the epoch window all stay out.
- **No `markYield` restructure.** Stage 3a is a separate entry point, not an inline branch —
  canon calls stage 3 "keeper/Allocator mechanics", `markYield` is permissionless and must stay
  gas-bounded, and M7 already set this precedent with `terminate`. `markYield`'s revert keeps
  its meaning and simply names the new door.

Also out of scope: stage 4 (`B_U`), stage 5 (Fiat), the claim paths, RBAC, the governance and
recall doors, library extraction for EIP-170.

## Global Constraints

- Solidity `0.8.30`; SPDX MIT line 1; named imports, absolute remapped paths.
- No `.env`; prefix runs `RPC_BASE=https://mainnet.base.org forge test`. Full suite at close,
  never `--match-contract`. Baseline **417 passing / 29 suites**, fmt clean, HEAD `25b58ca`.
- **Never a bare `vm.expectRevert()`** — pin the selector AND the full payload. `vm.expectRevert`
  and `vm.prank` bind to the FIRST call; never arm one against a fixture helper that funds first.
- **NO VACUOUS ASSERTIONS.** For every test, name the production change that would make it fail;
  if the answer is "none", the test is wrong. M7 shipped two rounds of `0 == 0` assertions — one
  let a mutation confiscating an entire `B_U` rent pass 19/19, another slept through the
  seniority inversion its own docblock named as its killer. Check the buckets you assert on are
  non-zero in the fixture BEFORE asserting.
- **Every mutation count comes from forge's `Suite result` line**, and you must confirm the
  source ACTUALLY CHANGED before trusting a count. `grep -c '^\[FAIL'` double-counts (it reads
  both the per-test list and the summary). A pattern that matches the wrong number of sites
  produces a green suite indistinguishable from "this guard is dead code" — that happened twice
  in M7 and was caught both times only because someone checked.
- `C_U` is **derived** (`S_U − S_R`), never stored.
- **`MetaVifi` is 1,015 bytes OVER EIP-170** (25,591 B). Not deployable. Do not make it
  materially worse without saying so; report the delta at task close. Library extraction is a
  separate milestone — do not start one.
- Verify every docblock claim against source and cite `file:line`. **Four canon line numbers in
  M7's plans were wrong and agents caught all four** — check me, do not copy me.

---

### Task 1: the gauge — `z* + r*` per VFE

**Files:** `src/MetaVifi.sol`, `test/Realization.t.sol` (new).

The whole milestone rests on this number being right, so it lands and is reviewed alone.

- [ ] **`r*` is removable depth**, already implemented as `residualDepth(id)` = `X_R − Δ^max_R`
      (`src/MetaVifi.sol:2752`). It is in R units, WAD; R is par 1 USD, so USD-raising is a
      `USDC_TO_WAD` division. Reuse it; do not write a second.
- [ ] **`z*` IS NOT `c.zR`, and this is the task's real content.** M7's `terminate` guard uses
      `residualDepth(id) + c.zR`, which **overstates** the parked book's realizable part: the
      exercise leg can only burn R against parked fiat, so at most `Z_F/P_R` of `Z_R` is
      reachable (M7 Task 1 proved this — `requiredF` comes out equal to `Z_F` exactly). Derive
      `z*` from `removeDepth`'s ACTUAL constraint rather than assuming either form, and pin the
      derivation with a test that would fail under the wrong one.
- [ ] **Careful: the pull itself supplies `Z_F`.** `removeDepth`'s balanced pull tops up BOTH
      parked books, so the binding constraint is not static across the operation. State plainly
      in the docblock which quantity the gauge measures — capacity BEFORE any pull, or capacity
      including what a pull would supply — and make the tests measure that same thing.
- [ ] Expose it as a view (`liquidCapacity(bytes32 id)` or the name the file's conventions
      prefer), USD-raised, 6dp, plus a total across live VFEs.
- [ ] **Terminated VFEs contribute ZERO.** Their positions are already unwound and their books
      are static (Theorem 2 Step 3). Follow M7's live-set pattern — see `_liveEscrowTotal`
      (`:2068`) — and note that stage 4 will need the opposite, per its docblock's expiry note.
- [ ] Tests: the gauge against a hand-derived figure on a real fork position, not a replay of
      the implementation's own arithmetic; zero for a terminated VFE; zero when `X_R` is at the
      `Δ^max_R` floor; the parked leg bounded by `Z_F/P_R` and not by `Z_R` where they differ.
- [ ] **Mutation: substitute `c.zR` for the derived `z*`** — M7's overstating form — and confirm
      a test dies. If none does, the gauge is untested and the milestone is built on sand.
- [ ] Commit: `feat(ayc): the liquid realizable capacity gauge`

---

### Task 2: `realizeForLoss()` — the pro-rata driver

**Files:** `src/MetaVifi.sol`, `test/Realization.t.sol`.

- [ ] **A separate permissionless entry point**, for the reasons in the scope section. It takes
      no amount: like `markYield`, it computes the residual itself from `M_U − value(AUM)` so a
      caller cannot size the realization.
- [ ] **Refuse when there is nothing to do**, by name: no residual past the Vault claim (the
      same condition `terminate` names `ForcedRealizationNotRequired`), or a zero gauge.
- [ ] **The split is `∝ (z* + r*)`, capped per VFE at its own capacity** — canon's "pro-rata
      across all VFEs' liquid realizable capacity". Reuse `_absorbStage`'s two-pass shape: a
      proportional pass, then a sweep for VFEs that could not carry their share. **Total the
      denominator in its own pass first** — a running total makes the result depend on
      registration order, which `_absorbStage`'s docblock already explains.
- [ ] **Proceeds land in `H_U` and absorb through the existing `H_U` row** — canon says so
      explicitly. Do not invent a new absorption path; realize, then let the `H_U` stage take it.
- [ ] **Stop at the residual.** Realize what the shortfall needs and no more: this is the stage
      that spares venues, so over-realizing is the failure mode, not under-realizing.
- [ ] **A VFE whose share would exceed its capacity is stage 3b's business, not this task's.**
      Cap it here and leave it; `terminate(id)` is the door for that VFE. Name the residual that
      remains so an operator can see which VFEs must close.
- [ ] `markYield`'s `ForcedRealizationRequired` docblock must now name this function as the door
      to try BEFORE `terminate`.
- [ ] Tests: two VFEs with unequal capacity split the realization in proportion, to the unit;
      the total realized equals the residual and not more; a VFE at its `Δ^max_R` floor
      contributes nothing and the sweep moves its share to the other; `M_U ≤ value(AUM)` holds
      after; the R-location invariant holds for every VFE touched.
- [ ] **Mutation: over-realize (ignore the residual cap) and confirm a test dies.** Then swap the
      proportional pass for a first-come-first-served drain and confirm a test dies.
- [ ] Commit: `feat(ayc): stage 3a, realize depth pro-rata`

---

### Task 3: replace M7's narrow termination guard

**Files:** `src/MetaVifi.sol`, `test/Termination.t.sol`.

M7's guard was written to be replaced here, and its plan says so.

- [ ] **Today `terminate` refuses unless THIS VFE's own capacity falls short of the WHOLE
      residual** (`LiquidCapacityCovers`). Canon's real test is narrower: a VFE terminates when
      it "must dip past its liquid capacity" to cover **its pro-rata share**. Replace the
      predicate with the share Task 2 computes.
- [ ] **This makes termination reachable in cases M7 refused**, which is the point — M7's guard
      was deliberately conservative for several VFEs. Say so in the docblock, and keep a test
      that pins the old boundary so the loosening is visible rather than silent.
- [ ] **Do NOT touch the machinery** — the unwind, the rate lock, the partition and the
      refusals are all reviewed and correct. Only the predicate moves.
- [ ] Tests: a VFE whose share exceeds its capacity may terminate while one whose share does not
      still may not; the M7 boundary case, pinned by name.
- [ ] Commit: `feat(vfe): terminate on the pro-rata share, not the whole residual`

---

### Task 4: record and recount

**Files:** `DESIGN-custody.md`, `DESIGN.md`.

- [ ] Record stage 3a, and that stage 3 is now complete in both halves.
- [ ] Record what is still deferred and why: `δ` ordering (only reachable when one pass must
      terminate several VFEs — M7 terminates one per call), stages 4 and 5, the claim paths.
- [ ] Correct the standing claim that stage 3 is "the collateral door only" — it now has both
      the partial and the full path.
- [ ] Re-measure the EIP-170 figure and update it. It was 25,591 / −1,015 at `25b58ca`.
- [ ] **Recount and RE-DERIVE the ratio on the code-vs-code basis** — 1,563 code here against
      3,905 there at M7, published as **1.88x** like-for-like. Use the same rule on both sides;
      do not reintroduce the code-vs-raw mixing M7 Task 3 found and corrected.
- [ ] Commit: `docs: record stage 3a`
