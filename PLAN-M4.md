# M4 — the funding rule λ

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:subagent-driven-development.

**Goal:** Unpin `λ` from 1 and implement canon's funding rule, so issuance reprices against the
oracle and the `(1−λ)` premium funds the convergence purse.

**Spec:** `core-maths.md` §4 (`:214-243`), Theorem 1 rows **P1** (`:597`) and **P7** (`:603`),
the FSM (`:612`).

## Why this is small, and why it was not possible before

`λ` is a repricing dial on the **R leg only**: `Δ_R = Δ_U·λ` with `λ = FR^n`, `FR = P_R/O_R`,
and the active rule `n = 1` (`:236`), i.e. **`λ = P_R/O_R`**. Devaluation (`P_R < O_R`, `FR < 1`)
throttles R so fiat-per-R climbs back toward the oracle, and the buyer's above-par slice
`Δ_U(1−λ)` is the purse's income.

**It was blocked on `C_U`, which M3 built.** The premium had nowhere to land while the float
*was* the purse (D32), so `λ = 1` made the slice identically zero — self-consistent rather than
a hole, since I1 requires `λ = 1` exactly at `FR = 1`.

**Two things make the change cheap, both already true:**

1. **`C_U` is DERIVED (`S_U − S_R`), so the premium books itself.** `ΔS_U = +u` against
   `ΔS_R = +u·λ` gives `ΔC_U = u(1−λ)` **by construction, at any λ** — `MetaVifi.sol:595` already
   says so. **No new accounting is needed anywhere.**
2. **`navL()` already reads `_headroom(c)`**, so the premium reaches NAV with no valuation change.

**There is no state machine to build.** Canon `:612` says the five states are *"keyed on the flux
direction and the headroom"* — derived from `FR` and `C_U`, never stored. `s4` **is** the
expression `FR > 1 && C_U ≤ ε·S_R`.

## Global Constraints

- Solidity `0.8.30`; SPDX MIT line 1; named imports, absolute remapped paths.
- No `.env`; prefix runs `RPC_BASE=https://mainnet.base.org forge test`. Never
  `--match-contract` at task close.
- **Never a bare `vm.expectRevert()`** — pin every selector. `vm.prank` is consumed by the FIRST
  call, so hoist view-call arguments into locals.
- **Quote the Theorem 1 table row, not the surrounding prose.** Four M3 briefs were wrong because
  they reasoned from canon's paragraphs; the tables are the specification.
- **RBAC is out of scope.** `n` is Curator-set in canon; here it is fixed at 1 and documented.
- Baseline: **301 passing / 24 suites**, fmt clean, HEAD `49f3d1d`.

---

### Task 1: the funding rule, and I1

**Files:** `src/MetaVifi.sol`, `test/Lambda.t.sol` (new).

**Produces:** `function lambda(bytes32 id) public view returns (uint256)` — WAD.

- [ ] `FR = P_R / O_R` where `P_R = S_F/S_R` (as `contraction` computes it) and `O_R` is the
      entry's own rate source. `λ = FR` (`n = 1`). Guard `S_R == 0` by name.
- [ ] **I1 (`:229`): `(λ − 1)(FR − 1) ≥ 0`, and `λ = 1` exactly at `FR = 1`.** `λ = FR`
      satisfies it identically; assert it as a **fuzz** property over the rate, because it is
      the invariant that keeps devaluation growing the purse and strengthening spending it —
      canon `:236`: *"no admissible rule can make `FR < 1` shrink the buffer."*
- [ ] **Change exactly one line in `_mintLegs` (`:1121`): `rtOut = wad` becomes
      `rtOut = mulDiv(wad, lambda, 1e18)`.**
- [ ] **DO NOT SCALE THE FIAT LEG.** P1's row (`:597`) carries `λ` on `ΔS_R` alone; `ΔS_F` is
      `Δ_U·O_R` regardless. Scaling both is the obvious wrong turn and would break `P_R`.
- [ ] Both callers inherit it automatically — `_mintLegs` is reached from `_mint` (P1
      expansion, `:1101`) and `addDepth` (P7, `:645`), which is exactly the pair canon says the
      rule governs (`:236`).
- [ ] Tests: `λ = 1` at parity; `λ < 1` when the oracle rises above `P_R`; `λ > 1` when it falls
      below; and **`C_U` moves by exactly `Δ_U(1−λ)`** across an expansion — the property the
      whole rule exists for. Drive the rate with a controlled source, as `Contraction.t.sol` does.
- [ ] **The M2d NAV identity must still hold at `λ ≠ 1`.** `test_expansion_raisesNavLByTheDollars…`
      asserts `navL` rises by `usdcIn − ΔNAV_U`; Proposition 8 is λ-independent, so it should pass
      untouched. If it does not, STOP and report — that is a real conflict, not a fixture.
- [ ] Commit: `feat: the funding rule, unpinned from 1`

---

### Task 2: I2, the budget and the split

**Files:** `src/MetaVifi.sol`, `test/Lambda.t.sol`.

I2 (`:231`) is the only genuinely new machinery, and it exists because at `FR > 1` the rule mints
**extra** R per dollar — a subsidy paid out of `C_U`. Unguarded, one large trade drives the purse
negative.

- [ ] **The s4 clamp:** `λ = 1` whenever `FR > 1` **and** `C_U ≤ ε·S_R`. Fold into `lambda(id)`.
      `ε` is *"a rounding tolerance, not a trigger"* (`:236`) — pick a small constant and say so.
- [ ] **The split:** when `Δ_U > C_U/(λ−1)`, the trade executes in two legs —
      `Δ^cap_U = C_U/(λ−1)` at the **frozen** λ, spending the buffer to **exactly zero**, and the
      remainder at `λ = 1`. Applies to **both** `expansion` and `addDepth` (`:236`: *"governs all
      λ-paying issuance — P1 expansions and P7 deploys alike"*).
- [ ] **The property to assert, not the mechanism: `C_U` never goes negative**, and a
      boundary-crossing trade lands it at exactly zero. Fuzz the trade size across the boundary.
- [ ] Canon `:236`: *"the pause cannot re-arm below `RR = 1` (a floor, not a band)."* Encode the
      floor; do not implement the superseded symmetric-band form the same line warns against.
- [ ] Mutation-test the split: remove it, confirm a test dies on a negative/underflowed purse,
      restore byte-identically.
- [ ] Commit: `feat: I2, the funding budget and its split`

---

### Task 3: record and recount

**Files:** `DESIGN-custody.md`, `DESIGN.md`.

- [ ] Record that `λ` is live, that it needed **no new accounting** because `C_U` is derived
      (D43), and that the "FSM" is derived from `FR` and `C_U` rather than stored.
- [ ] Correct the standing claim that `λ` is pinned — it appears in `_mintLegs`' docblock and in
      several `@dev` notes that reason from `λ = 1` (`:607`, `:624`). Several are load-bearing
      simplifications that stop being true.
- [ ] Recount; re-derive the ratio, do not preserve it.
- [ ] Commit: `docs: record the funding rule`
