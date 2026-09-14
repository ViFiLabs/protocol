# M6 — the impairment waterfall, stages 1 and 2

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:subagent-driven-development.

**Goal:** Replace `markYield`'s blanket refusal of a negative mark with canon's absorption order,
as far as the order can honestly be taken today.

**Spec:** `core-maths.md` §5.5, the signed-mark paragraph at `:429`, and the escrow identity at
`:147`.

## Scope, and why it stops where it does

Canon's waterfall has five stages. **This milestone builds 1 and 2, and nothing beyond.**

| stage | what it is | here? |
|---|---|---|
| 1 | **Slack** absorbs first — the loss nets against unrecognised gain `value(AUM) − M_U` with **no bucket entry at all** | **yes** |
| 2 | **The Vault claim** absorbs the residual: `A_U → H_U → Q_U → C_U` **last**, per-VFE spread `∝ E_U` | **yes** |
| 3 | **Forced realization** of vault *position* equity, P8 mechanics across all VFEs — and the collateral-driven door into Theorem 2 | no |
| 4 | **Beta** (`B_U`) | no |
| 5 | **Fiat** — `V_F(W_F)` settles pro-rata at locked rates | no |

**Stage 4 cannot be built before stage 3.** Canon: *"Only past **all realized vault equity** the
residual reaches Beta"* — and "realized vault equity" is stage 3's output. Taking `B_U` while
vault positions remain unrealized inverts the three-tier seniority (**Vault junior → Beta →
Fiat**) that the whole section exists to enforce. Stage 5 is explicitly *"a payment rule, not a
bucket decrement"* and belongs with termination.

So when stage 2 is exhausted, this milestone **refuses by name** — because what comes next is
stage 3, which needs Theorem 2. That refusal is the honest posture, not a gap: it is strictly
better than today's, which refuses a loss of any size.

## Where we are starting from

`markYield` currently reverts on **any** impairment:

```solidity
if (live < marked) revert YieldImpairment(marked, live);
```

So there is no stage 1 at all — a loss smaller than the unrecognised gain, which canon says
should book *nothing*, today blocks the whole mark. Every bucket the waterfall needs already
exists: `A_U` and `H_U` from M3, `Q_U` from M5, and `C_U` derived.

## Global Constraints

- Solidity `0.8.30`; SPDX MIT line 1; named imports, absolute remapped paths.
- No `.env`; prefix runs `RPC_BASE=https://mainnet.base.org forge test`. Full suite at close,
  never `--match-contract`. Baseline **366 passing / 27 suites**, fmt clean, HEAD `00e1ef7`.
- **Never a bare `vm.expectRevert()`** — pin the selector AND full payload. `vm.expectRevert`
  and `vm.prank` bind to the FIRST call; never arm one against a fixture helper that funds first.
- **Quote the stage row, not the paragraph.** Three milestones running, plans written from
  canon's prose were wrong where its rows were right.
- Verify docblock claims against source and cite `file:line`. My own plans have cited `:608` for
  an identity that lives at `:147` — check me, do not copy me.

---

### Task 1: stage 1, slack

**Files:** `src/MetaVifi.sol`, `test/Impairment.t.sol` (new).

- [ ] **Slack is `value(AUM) − M_U`**, where `M_U = A_U + Σ(S_U + Q_U + B_U + H_U)` (`:147`) and
      `value(AUM)` is idle USDC plus `aycValue()`. The backing bound already asserts exactly this
      pairing — see `test/Ayc.t.sol`'s `_assertBackingCoversBuckets`; reuse its shape rather than
      inventing a second definition.
- [ ] **A loss within slack books NOTHING** — canon: *"nothing booked was destroyed, so nothing
      books"*. No bucket moves, and the watermark simply does not advance. This is the whole of
      stage 1.
- [ ] Replace the blanket `YieldImpairment` revert with the signed path. `markYield`'s positive
      branch must be untouched — all 366 existing tests pass unchanged, and if one does not,
      STOP and report rather than adjusting it.
- [ ] Tests: a loss strictly inside slack moves no bucket and leaves `navL` unchanged; one
      exactly equal to slack is the boundary and still books nothing; `M_U ≤ value(AUM)` holds
      throughout.
- [ ] Commit: `feat(ayc): stage 1, slack absorbs the mark`

---

### Task 2: stage 2, the Vault claim

**Files:** `src/MetaVifi.sol`, `test/Impairment.t.sol`.

**The order is `A_U → H_U → Q_U → C_U`, and `C_U` is LAST for a reason canon states outright:**
*"a collateral event degrades repricing capacity only as a final resort."* Getting the order
wrong is the defect this task exists to prevent, so test the order itself, not just the total.

- [ ] **The per-stage rows, verbatim (`:429`)** — note each satisfies `ΔE_U = −y`:
      - `A_U` — *"a float write-down outside `E_U`"*; the singleton float, no per-VFE spread.
      - `H_U` — `(0,0,0,0,−y | 0,−y)`
      - `Q_U` — `(0,0,−y,0,0 | 0,−y)`
      - `C_U` — `(−y,0,0,0,0 | −y,−y)`
- [ ] **The `C_U` stage decrements `S_U`, not a `C_U` field**, and canon's row says so: the `S_U`
      column carries `−y` and the `C_U` column follows. That is D43's derived identity paying
      off again — decrementing the supply moves the purse for free.
- [ ] **It is bounded by `C_U ≥ 0`.** `_headroom` reverts `HeadroomNegative` below zero, so this
      rung can absorb at most `S_U − S_R`. Past that, stage 2 is exhausted.
- [ ] **`H_U`, `Q_U` and `C_U` spread per-VFE `∝ E_U`** — the four-term `E_U`, matching the fix
      at `00e1ef7`. `A_U` needs no spread; it is the singleton float.
- [ ] **When stage 2 is exhausted, revert by name** with a distinct error carrying the residual —
      *not* `YieldImpairment`, which meant "any loss at all". The new name should say that the
      loss has reached stage 3, which is unbuilt.
- [ ] Tests: each rung drains fully before the next is touched (assert the order, with a loss
      sized to stop mid-rung); `C_U` is untouched while `A_U`, `H_U` or `Q_U` have anything left;
      the per-VFE spread is `∝ E_U` across two currencies with **unequal** escrows; the exhaustion
      revert pins selector and payload.
- [ ] **Mutation-test the ordering**: swap `Q_U` and `C_U`, confirm a test dies, restore
      byte-identically. An order that is only asserted in a comment is not enforced.
- [ ] Commit: `feat(ayc): stage 2, the vault claim absorbs`

---

### Task 3: record

**Files:** `DESIGN-custody.md`, `DESIGN.md`.

- [ ] Record the waterfall's shape, what landed, and **why 3–5 did not** — stage 4's dependency
      on stage 3 is the load-bearing part, and the reason is seniority rather than effort.
- [ ] Correct the standing claim that the impairment waterfall is wholly absent (D44, and the
      "what it still does not do" list in `DESIGN.md`).
- [ ] Note that `_bookFriction` has always been a one-rung special case of stage 2 — venue
      friction charged to `A_U` — and is now the general rule's first rung.
- [ ] Recount; re-derive the ratio, do not preserve it.
- [ ] Commit: `docs: record the impairment waterfall`
