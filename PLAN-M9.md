# M9 — collapse the redundant surface

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:subagent-driven-development.

**Goal:** Remove the duplicated and unconsumed code the M8-close audit found, so the renaming
exercise that follows names a surface worth naming.

**Spec:** none. This milestone changes NO behaviour. Its authority is the two audit reports at
`.superpowers/sdd/PLAN-M9/audit-mv.md` and `audit-rest.md`, and canon is relevant only where a
docblock cites it.

## What this is, and the order it belongs in

The audit found **~121 recoverable code lines** across 18 duplication findings, 5 thin wrappers,
and 17 over-exposed functions — about **7.4% of owned surface**, moving the comparable-scope
ratio from **1.82x to ~1.93x**. It also wrote down **27 layer pairs whose names hide what
distinguishes them**, which is the input the renaming exercise was actually missing.

Collapse comes before renaming because there is no sense naming a function about to be deleted,
or naming both halves of a pair about to merge. It comes before extraction because it pays down
bytes and may change how much extraction is left to do.

## THE GATE, and it is the whole safety argument

**This milestone changes no behaviour, so the test suite must not change.** 439 tests pass at
the start and 439 pass at the end, with **NO edits to any file under `test/`** except where a
test calls a function that is deliberately removed or renamed by a finding — and every such edit
must be named in the task's report with the finding that forced it.

If a collapse requires a test to change in any other way, the collapse is wrong. Stop and report.

That gate is why this cannot be merged with the renaming pass: renaming necessarily edits tests,
and once tests are moving for one reason you can no longer read them as evidence for the other.

## Global Constraints

- Solidity `0.8.30`; SPDX MIT line 1; named imports, absolute remapped paths.
- No `.env`; prefix runs `RPC_BASE=https://mainnet.base.org forge test`. Full suite at close,
  never `--match-contract`. Baseline **439 passing / 30 suites**, fmt clean, HEAD `479223c`.
- **`MetaVifi` is 26,603 B, 2,027 OVER EIP-170, and the committed PR gate FAILS** — verified:
  `forge build --skip 'test/**' --sizes` (`buildspecs/pr.yml:49`) exits 1. Report the size delta
  at every task close. Every line removed here is a line extraction does not have to move.
- **NO BEHAVIOUR CHANGE.** Not "no intended behaviour change" — none. Where a collapse would
  alter a revert's identity, an event's payload, a rounding direction, or the ORDER of two
  operations under FRE-PI, it is out of scope even if the lines look identical.
- Preserve every docblock's substance when merging two functions' comments. This file is 76%
  comment and much of it records measurements that cost real time to obtain. A merged function
  inherits BOTH docblocks' load-bearing claims or the merge is a loss.
- Verify every canon citation you touch by opening the line. **Ten have been wrong across
  M7-M8** — `:857` for `NAV_LP` (is `:661`), `:231` for I2 (is `:233`), `:294` for Definition 7
  (is `:331`), `:239` for Proposition 2 (is `:240`), `:863` for Theorem 2 Step 3 (is `:864`).
  Seven were mine. Do not copy a citation; open it.
- Intra-repo `file:line` anchors have ROTTED (six found in `ViFiRouter` alone). Where you touch
  one, replace it with a symbol reference (`MetaVifi.expansion`), not a corrected line number —
  names survive the renaming and extraction that follow; line numbers will not.
- Every mutation count from forge's `Suite result` line, and CONFIRM THE SOURCE ACTUALLY CHANGED
  before trusting a count. Four false counts have come from harness bugs in this project.

---

### Task 1: the mechanical duplications

**Files:** `src/MetaVifi.sol`, `src/ViFiRouter.sol`, `src/ViFiFactory.sol`.

Lowest risk, largest return. No judgement calls — these are the same code written twice.

- [ ] **`ViFiRouter`'s four swap sites (audit-rest D1, ~36 lines, the largest single finding).**
      `:163`, `:212`, `:248`, `:284` build the identical `SwapParams` literal, `_priceLimit`,
      `_swap` and `IncompleteFill` assert, differing only in key, sign and swapper. Fold into one
      helper. 57 code lines become 21.
- [ ] **The R-location invariant (audit-mv D2, −11).** FIVE sites, not six — `:246` is the error
      declaration. Note `:761` names its local `rPooled` where the other four use `pooled`; that
      is why a naive scan finds four. One `_assertRLocation(c)`.
- [ ] **The v4 tick preamble (audit-mv D3, −7).** Five sites. The line saving is modest; the
      value is that a sixth writer cannot get it subtly wrong.
- [ ] **`ViFiFactory`'s two price helpers (audit-rest D3, −3)** and **the duplicate
      `USDC_TO_WAD` declaration (audit-rest D5, −1)**.
- [ ] Tests: none new. The suite must pass **unchanged** — that is the deliverable.
- [ ] **Mutation-test each extracted helper**: break it once, confirm the tests that covered the
      original sites still die. A helper that no test kills means the collapse moved code out of
      coverage, which is a silent loss even when behaviour is identical.
- [ ] Commit: `refactor: collapse the duplicated blocks`

---

### Task 2: the judgement calls

**Files:** `src/MetaVifi.sol`, `src/FT.sol`, `src/RT.sol`, new `src/` file if the base is taken.

Each of these is a real decision, not a mechanical move. **Report the reasoning, not just the
diff** — and where the audit's recommendation and your measurement disagree, stop and report.

- [ ] **`_mintVpamm` / `_pushVpamm` (audit-mv D1, −15, the largest MetaVifi finding).** 14 of 22
      lines identical; only the v4 action, the `params[0]` encoding, `nextTokenId()` and the
      zero-liquidity policy differ. The audit proposes an `existingTokenId == 0` sentinel and
      verified `PositionManager.nextTokenId = 1`. **VERIFY THAT YOURSELF** before relying on it —
      if `nextTokenId` can ever be 0, the sentinel silently mints instead of increasing.
      **The zero-liquidity policy difference is NOT incidental**: `_pushVpamm` returns `(0,0)`,
      `_mintVpamm` does not. Preserve both behaviours or the merge changes genesis.
- [ ] **`FT` / `RT` (audit-rest D2, −13).** Byte-identical below the header but for the contract
      name and one docblock sentence. **Do NOT merge into one contract** — `MetaVifi.Currency`
      holds `FT ft; RT rt;` as DISTINCT TYPES, and that distinction is what stops the two legs
      being transposed. A shared base preserves it; one contract does not. The audit measured the
      base at 13 lines against 19 for the merge.
- [ ] **`_escrowTotal` / `_liveEscrowTotal` (audit-mv D5, −6).** These differ by ONE `continue`,
      and that difference is the most load-bearing line in the file — `M_U` must count terminated
      VFEs while every `∝ E_U` split must skip them. If a parameterised form cannot make that
      distinction MORE obvious than two functions do, leave them apart and say so.
- [ ] **`_reserves` / `_marks` (audit-mv D4, −6)** and **the deployer gate plus four one-shot
      setters (audit-mv D6+D7, −8).**
- [ ] The suite passes unchanged.
- [ ] Commit: `refactor: merge the near-duplicate pairs`

---

### Task 3: the over-exposed surface

**Files:** `src/MetaVifi.sol`, and any file whose consumers change.

**Files:** the audit found **47 ABI functions on `MetaVifi` of which 9 have a non-test consumer**.

- [ ] **Remove or downgrade the 5 zero-internal-caller public views on `MetaVifi`** and the 10
      with zero consumers anywhere in the other files. `public` -> `internal`, or delete.
- [ ] **The 8 test-only functions are a JUDGEMENT, not a deletion list.** A view that exists so a
      test can observe an invariant earns its keep — that is how several of this project's
      strongest assertions are written. For each, say whether it is an observability affordance
      worth keeping or surface nobody asked for, and keep the ones that are load-bearing for a
      test that would otherwise be weaker.
- [ ] **`maxDraw` is `aU` under a second selector (audit-mv §4)** — resolve, and say which name
      survives and why.
- [ ] **The 2 functions existing solely for the `MetaVifi`/`ViFiRouter` coupling:** flag but do
      NOT remove. The user has decided that coupling goes, but the mechanism is open and this is
      not the milestone for it.
- [ ] Every removal must show its consumer search: `src/`, `test/`, `script/`.
- [ ] Commit: `refactor: retire the unconsumed surface`

---

### Task 4: record and recount

**Files:** `DESIGN.md`, `DESIGN-custody.md`.

- [ ] Record what collapsed and what was DELIBERATELY NOT collapsed — the `FT`/`RT` type
      distinction and any pair where the audit's recommendation lost to measurement. The
      rejections are the more useful record.
- [ ] Re-measure the EIP-170 figure and say whether the PR gate still fails.
- [ ] **Recount and re-derive the ratio on the CODE-vs-CODE basis** established at M7 — 1,634
      code here against 3,905 there gave 1.82x at M8's close. Use the same rule on both sides;
      do not reintroduce the code-vs-raw mixing.
- [ ] Record that the 27 layer-pair distinctions are now written down and are the renaming
      exercise's input.
- [ ] Commit: `docs: record the collapse`
