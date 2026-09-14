# M10 — library extraction for bytecode budget

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:subagent-driven-development.

**Goal:** Move enough of `MetaVifi` into delegatecalled libraries to buy real headroom, so the
waterfall's remaining stages can be built without the size limit deciding the design.

**Spec:** none. This milestone changes NO behaviour.

## Why, and why now

M9 took `MetaVifi` from 26,603 B to 24,384 and turned the PR gate green — but the margin is
**+192 bytes**, roughly two source lines of five-site duplication. Everything still to build adds
code: stage 4 (`B_U`) needs a Beta rung plus an eligibility-set change, stage 5 needs a payment
rule and a coverage snapshot, and the claim paths follow. Any one of them puts us back over.

The easy levers are gone. `optimizer_runs` was already dropped to 200 as a one-time buyback
(`AGENTS.md` §10). M9's audit is spent: what remains unspent is `aU`'s getter (11 bytes against
77 test sites) and `_bindOnce` (costs eight error selectors that eight tests assert). Extraction
is the last lever, and it is the one the prior art used — `univifi`'s `VARQCore` holds +1,285 B
of headroom via "six delegatecalled-library extractions" (`univifi/AUDIT.md:120`).

## The mechanism, stated because it is the whole milestone

**`internal` library functions are INLINED into the caller and save nothing.** This POC already
has four libraries — `ExitMath`, `GenesisMath`, `SsammMath`, `Addresses` — and every one is
`internal`, which is why each deploys as a 57-byte stub while its code sits inside `MetaVifi`.
They organise the source; they do not reduce it.

The lever is `internal` -> `external`. An `external` library function is **`DELEGATECALL`ed**:
the code lives in a separately deployed contract and the caller holds a call stub. That is
`univifi`'s shape — `TermLib.claimF(VARQCore.VFE storage v, ...)`, external, taking a storage
reference so it mutates the caller's state.

**It is not free.** Each call costs roughly 2,600 gas, and every deploy path, script and test
harness must link the library. Both are why this milestone is worth measuring before committing.

## THE GATE

**No behaviour change.** 440 tests pass at the start and 440 at the end, with **no edits under
`test/`** except where linking genuinely requires a harness change — and every such edit named in
the report with the reason. Extraction is a pure move; if a test's *assertions* change, something
moved that should not have.

Storage references are where refactors of this kind fail silently: a library writing through the
wrong reference corrupts state without reverting. Mutation-test every moved group.

## Global Constraints

- Solidity `0.8.30`; SPDX MIT line 1; named imports, absolute remapped paths.
- `RPC_BASE=https://mainnet.base.org forge test`. Full suite at close, never `--match-contract`.
  Baseline **440 passing / 30 suites**, fmt clean, HEAD `24c4363`. `MetaVifi` 24,384 B, +192.
- **MEASURE, DO NOT PREDICT.** M9 corrected fourteen audit findings by measurement, and the one
  everybody expected to pay — merging `_mintVpamm`/`_pushVpamm` — cost **+441 bytes** because
  `via_ir` was already specialising the originals. Build it, measure it, revert if it loses.
- Report gas as well as size for anything on a hot path. `expansion` and `contraction` run on
  every user swap; `terminate` and `realizeForLoss` run once per incident.
- Verify any canon citation you touch by OPENING the line. Ten have been wrong across M7-M8.
- Where you touch an intra-repo `file:line` anchor, replace it with a symbol reference.
- Mutation counts from forge's `Suite result` line; confirm the source ACTUALLY CHANGED first.
- Follow `CLAUDE.md`.

---

### Task 1: measure the seams — a spike, reverted

**Files:** none committed. This task produces a REPORT, not a diff.

Extract each candidate seam in turn, measure, revert. **Commit nothing but the report.**

- [ ] **The candidate seams**, from the M9 call-graph analysis (`docs/rename/` holds the
      description tables):
      - **Marks** — `_marks`, `_feesOwed`, `navL`, `navLP`, `rho`, `pR`, `dMark`, `oR`, `cU`,
        `lambda`, `_lambda`, `_fundedR`, `_rangeAndPrice`, `_positionAmounts`
      - **Realization** — `realizeForLoss`, `realizationShare`, `_realizationShare`,
        `_realizationNeed`, `liquidCapacity`, `liquidCapacityTotal`, `residualDepth`
      - **Waterfall** — `_absorbStage`, `markYield`, `_impairmentResidual`, `_vaultClaimTotal`,
        `_escrowTotal`
      - **Termination** — `terminate`
      - **Depth** — `addDepth`, `removeDepth`, `_removeDepth`, `_pushVpamm`, `_pullVpamm`,
        `_reserves`, `_mintVpamm`
      - **Airlock** — `putFloat`, `drawFloat`, `maxDraw`, `pushToHub`, `pullFromHub`,
        `deployHubToHeadroom`, `convertExcessHeadroom`, `_deployToHeadroom`, `rr`
- [ ] **Marks first — it is the cheapest and the safest.** Every member is a view, so the library
      can take VALUES rather than storage references, which removes the whole class of
      silent-corruption risk. If Marks alone buys enough, the other seams stay inline.
- [ ] **These stay on `MetaVifi` whatever the numbers say** — measured at 4+ distinct callers
      each, so a domain-scoped move would falsify them: `_currency` (19 callers), `notTerminated`
      (8), `_headroom` (7), `_escrow`, `aycValue`, `liquidCapacity`. Confirm the counts yourself
      before relying on them; mine were wrong once already by counting comments as calls.
- [ ] **Entry/exit is expected to LOSE and should be measured anyway.** `expansion` and
      `contraction` are the hot path, so they pay the DELEGATECALL tax on every user swap. Report
      its gas cost even if the byte saving looks attractive.
- [ ] For each seam report: **bytes saved on `MetaVifi`**, bytes in the new library, gas delta on
      its hottest caller, how many storage references it needs, and whether any member cannot
      move (a modifier cannot; an inherited override cannot).
- [ ] **Report how much headroom we actually need.** Estimate stage 4 and stage 5 from canon:
      stage 4 is a Beta rung in `_absorbStage` plus an eligibility change; stage 5 is a payment
      rule plus a coverage snapshot. A milestone that buys 300 bytes solves nothing.
- [ ] Commit: `docs: measure the extraction seams` — the report only.

---

### Task 2: extract the seams that pay

**Files:** `src/MetaVifi.sol`, new `src/lib/*.sol`, `foundry.toml`, deploy scripts, test harnesses.

Scoped by Task 1's numbers. **Largest saver first, stopping when the headroom target is met** —
every seam past that point costs gas and deploy complexity for nothing.

- [ ] **Deploy-time linking is real work, not a footnote.** An external library must be deployed
      and its address linked into `MetaVifi`'s bytecode. `foundry.toml` needs a `libraries` entry;
      every script and every test harness that deploys `MetaVifi` needs the same. Do this FIRST
      for one library and confirm the suite is green before extracting a second.
- [ ] **Storage references are the risk.** A library function taking `MetaVifi.Currency storage c`
      mutates the caller's state directly. Getting the reference wrong corrupts silently rather
      than reverting. For each moved group, mutation-test that the tests covering its original
      call sites still die.
- [ ] Preserve docblock substance on everything that moves. `MetaVifi` is ~76% comment and much
      of it records measurements that cost real time.
- [ ] Report the final size, margin, and the gas delta on `expansion`, `contraction`, `terminate`
      and `markYield`.
- [ ] Commit one per seam: `refactor: extract <seam> to a delegatecalled library`

---

### Task 3: record and recount

**Files:** `DESIGN.md`, `DESIGN-custody.md`.

- [ ] Record which seams paid and which were measured and rejected. **The rejections are the more
      useful record** — M9's most valuable finding was that the obvious merge cost bytes.
- [ ] Record the deployment consequence plainly: the POC now requires linked libraries, which is
      a real cost against the "rent everything" thesis and should be stated rather than buried.
- [ ] Re-measure size and the PR gate. Record the new headroom against what stages 4-5 need.
- [ ] **Recount and re-derive the ratio on the CODE-vs-CODE basis.** M9 closed at 1,586 code here
      against 3,905 there = **1.86x**. Extraction MOVES code rather than removing it, so the
      ratio should barely move — if yours does, say why.
- [ ] Commit: `docs: record the library extraction`
