# M5 — `γ` fees and the `α`/`β` split

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:subagent-driven-development.

**Goal:** Implement canon's fee — one rate `γ`, split `α`/`β` between the vault and the
Guarantor — and make the factory refuse fees on the downstream AMMs, which measurement showed
are incompatible with the exit.

**Spec:** `core-maths.md` — Theorem 1 rows **P1** (`:597`, terms at `:303`) and **P2** (`:357`,
terms at `:351`), the bucket definitions (`:89`), the claimant partition (Prop 9, `:671`), `β`'s
destination and its domain guard (`:546`), and Remark 4's fee placement (`:371`).

## Why this shape, and not per-venue fees

Measured in `test/FeeParity.t.sol`, and the reason this milestone exists:

- **A vpAMM fee breaks the exit outright.** `ExitMath.optimalR` solves canon's Definition 7
  against a fee-free constant product, so a fee-bearing pool makes the exercise leg come up
  short — `ExerciseShortfall(available 666,311.28, required 666,411.49)`, a **100.21** gap
  where the fee-free path costs **1 raw unit**. Canon says why in as many words (`:371`):
  *"the swap and the quadratic are fee-free physics"*, and `:348` places the fee instead as a
  **terminal skim on the USDC leg**.
- **An ssAMM fee is structurally fine but pays only the Guarantor**, and cannot be applied
  through the rented base anyway: `BaseCustomCurve._beforeSwap` computes `swapFeeAmount` and
  uses it **only in the `HookSwap` event** — never in `settle`, `take`, or the returned delta.
  Verified: `f^ss` at 30 bps produced a byte-identical swap output.

So venue fees cannot express `α`/`β`: one leg is unusable and the other is `β`-only. `γ` is the
placement canon specifies and the only one the exit tolerates.

## Global Constraints

- Solidity `0.8.30`; SPDX MIT line 1; named imports, absolute remapped paths.
- No `.env`; prefix runs `RPC_BASE=https://mainnet.base.org forge test`. Never
  `--match-contract` at task close.
- **Never a bare `vm.expectRevert()`** — pin every selector, and pin the **full payload** when
  the error carries arguments. `vm.prank` is consumed by the FIRST call: hoist view arguments
  into locals, and never arm a revert against a fixture helper that funds or approves first.
- **Quote the Theorem 1 table row, not the surrounding prose.** Four M3 briefs were wrong from
  reasoning out of canon's paragraphs.
- RBAC stays out of scope. `γ` and `α` are per-currency constructor-time parameters.
- Baseline: **336 passing / 26 suites**, fmt clean, HEAD `18b93fe`.

---

### Task 1: the factory refuses downstream AMM fees

**Files:** `src/ViFiFactory.sol`, `test/Factory.t.sol`.

Small, and it encodes the measurement so nobody re-discovers it the hard way.

- [ ] `ssammFee` is already refused (`SsammFeeUnsupported`, `:140`). **`vpammFee` is not** — it
      passes straight into the `PoolKey` at `:348` with no check. Add the mirror rejection, with
      a named error and a docblock citing the measured `ExerciseShortfall` figures and Remark 4.
- [ ] Both errors' docblocks must say **why**, not merely that it is unsupported: the vpAMM fee
      invalidates Definition 7's root; the ssAMM fee would be `β`-only and the rented base
      discards it regardless.
- [ ] Tests: each rejection, selector **and payload** pinned.
- [ ] Commit: `feat(core): refuse fees on the downstream AMMs`

---

### Task 2: `γ`, `Q_U`, `B_U`, and P1's entry fee

**Files:** `src/MetaVifi.sol`, `src/ViFiFactory.sol`, `test/Fees.t.sol` (new).

**Produces:** `Currency.gamma`, `Currency.alphaBps`, `Currency.qU`, `Currency.bU`; params
`gamma` and `alphaBps` on `CurrencyParams`.

- [ ] **`Q_U` and `B_U` are STORED buckets**, unlike `C_U`, which is the derived identity
      `S_U − S_R` (D43). Nothing derives them; both are written on every fee-bearing operation.
- [ ] **P1's terms, verbatim (`:303`):** `E_U' = E_U + Δ^in_U`, `Q_U' = Q_U + α·Δ^in_U·γ`,
      `B_U' = B_U + β·Δ^in_U·γ`, with `Δ_U = Δ^in_U(1−γ)` driving the mint. **The fee is on the
      GROSS input**, and only the net reaches `_mintLegs`.
- [ ] **`α + β = 1`** (`:107`). Store `alphaBps` and derive `β`; do not store both, or they can
      disagree. Reject `alphaBps > 10_000` by name.
- [ ] **`navL()` gains `Q_U` and NOT `B_U`.** Canon `:660` puts `Q_U` inside `NAV_LP`;
      Proposition 9 makes Beta a **separate claimant** `π_U`, and `:686` is blunt: *"`B_U`
      accrues only to `S_G`"*. Booking `B_U` into `navL` would credit vault LPs with the
      Guarantor's rent.
- [ ] **`β` folds to `α` when `S_G = 0`** — canon's own domain guard (`:546`): *"with no active
      shares the PFP is empty and `β` folds to `α`"*. `S_G` is the ssAMM hook's `totalShares`,
      which is `public`; extend `ISsammHook` to read it. Without this, rent accrues to a book
      with no holder.
- [ ] **The backing bound extends.** It is asserted today as `aU + Σ(sU + hU)` against
      `idle + aycValue` (`Ayc.t.sol:444`). Canon's escrow is four-term — `E_U = S_U + Q_U + B_U
      + H_U` (`:608`) — so it becomes `aU + Σ(sU + hU + qU + bU)`. Update the assertion and say
      why in its docblock.
- [ ] Tests: the split lands `α` in `Q_U` and `β` in `B_U` to the unit; `navL` rises by the
      `Q_U` share and **not** the `B_U` share; `γ = 0` reproduces today's numbers exactly.
- [ ] Commit: `feat(core): gamma on entry, split alpha/beta`

---

### Task 3: P2's terminal skim

**Files:** `src/MetaVifi.sol`, `test/Fees.t.sol`.

- [ ] **P2's terms, verbatim (`:351`):** `E_U' = E_U − Δ^out_U`, `Q_U' = Q_U + α·Δ_U·γ`,
      `B_U' = B_U + β·Δ_U·γ`, with `Δ^out_U = Δ_U(1−γ)` (`:348`).
- [ ] **THE ASYMMETRY IS REAL AND DELIBERATE — do not "fix" it.** P1 charges on `Δ^in_U`, the
      gross USDC in; P2 charges on `Δ_U`, the **redeemed** USD, *after* the quadratic has run.
      That is exactly what keeps `ExitMath` fee-free, and it is why a venue fee cannot substitute.
- [ ] The skim is terminal: it comes off the USDC **after** `_fund`, so the venue draw and its
      friction are sized on the gross amount.
- [ ] Test the round trip end to end at a non-zero `γ`: the user's cost, the `Q_U`/`B_U` split,
      and that `navL` moves by the vault's share alone.
- [ ] Mutation-test the placement: charge P2's fee **before** the quadratic instead of after,
      confirm `ExerciseShortfall` or a changed root, restore byte-identically. That pins the
      terminal placement as load-bearing rather than stylistic.
- [ ] Commit: `feat(core): gamma as P2's terminal skim`

---

### Task 4: record and recount

**Files:** `DESIGN-custody.md`, `DESIGN.md`.

- [ ] Record `γ`/`α`/`β`, that `α`/`β` is a **claimant** split and not a per-venue rate, and the
      measured reason venue fees were rejected.
- [ ] Record that `Q_U` and `B_U` are stored while `C_U` is derived, and why that asymmetry is
      correct rather than an inconsistency.
- [ ] Correct every standing claim that `γ = 0` — `navL`'s docblock (D26a) and several `@dev`
      notes reason from a fee-free protocol.
- [ ] Recount; re-derive the ratio, do not preserve it. Expect it to move against us.
- [ ] Commit: `docs: record the fee split`
