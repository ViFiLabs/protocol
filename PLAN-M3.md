# M3 — the airlock: splitting `A_U`, `H_U` and `C_U`

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:subagent-driven-development.

**Goal:** Give the POC canon's three USD buckets and the five reallocation passages that move
capital between them, so that committed capital stops being drawable as free float and P5–P8
become expressible.

**Spec:** `core-maths.md` §5.3 (LP ops, `Δ^max_R`/`S^res_R`), §5.4 (airlock, the three
boundaries), §5.8 Definition 10 (genesis), §6 Theorem 1 (the conservation rows).
Protocol-repo counterpart: issue #51 / PR #146, *"reallocate batch over the airlock passages"* —
its **constraints** carry over; its **implementation** does not, because it is hub-funded and
the POC has had no hub.

## Why — the defect this closes, measured

Canon's access invariant (§5.4): *"vifiUSDC redeems from `A_U` only; value committed to a VFE
returns to the float solely via `H_U → A_U`."* The POC violates it by exactly `C_U`. Measured on
the pinned fork, `ζ = 0.5`, provision 100,000, float 200,000:

```
aU after genesis         150,000     maxDraw()      150,000
C_U (ζ·provision)         50,000     free float     100,000
drawFloat(150,000)  ->  aU = 0       ... the purse went with it
```

`maxDraw()` returns `aU`, and the convergence purse is indistinguishable from float inside it, so
the allocator withdrew 50,000 more than was ever free and left the currency live with **zero
repricing capacity**. Three further consequences: `GenesisMath:52` computes `g.cU` and no consumer
reads it; §5.5's impairment order `A_U → H_U → Q_U → C_U` (C_U **last**) has no ordering to
enforce; and `RR`/`RR^max` cannot be computed at all.

**The collapse is NAV-neutral**, which is why 232 tests pass — `C_U` inside `aU` is still counted
exactly once. What is broken is access control, not arithmetic. **That is the single most
important property of this milestone: `navL()` must not move when the split lands.**

## Global Constraints

- Solidity `0.8.30`; SPDX MIT line 1; named imports, absolute remapped paths.
- v4-core pinned at `d153b04`; `@uniswap-hooks/` at v1.2.1.
- No `.env`; prefix runs `RPC_BASE=https://mainnet.base.org forge test`. Never
  `--match-contract` at task close.
- **Never a bare `vm.expectRevert()`** — pin every selector.
- **RBAC is deliberately out of scope** (user's direction). Gate new passages the way the
  existing surface does (`onlyFactory` / deployer / `onlyFloatStrategy`) and do not invent an
  Allocator or Curator role. Canon's Allocator-gating and Curator caps are a later milestone.
- Verify safety claims against source, cite `file:line`. Treat this plan as an argument, not
  ground truth; if canon or the code disagrees, they win — report with numbers.
- Baseline: **232 passing / 20 suites**, fmt clean, HEAD `9939c5f`.

## The five passages, and canon's row for each

| # | passage | canon row | task |
|---|---|---|---|
| 1 | `A_U ↔ H_U` float ↔ hub | float leg `(0,0,0,0,±d \| 0,±d)`, `M_U`-neutral | T1 |
| 2 | `H_U → XYZ` add depth | **P7** `(+u,0,0,-u \| 0)` | T2 |
| 3 | `XYZ → H_U` remove depth | **P8** `(-r,0,0,+r \| 0)` | T2 |
| 4 | `H_U → C_U` deploy | **P6** `(+d,0,0,0,-d \| +d,0)`, `E_U`-neutral | T3 |
| 5 | `C_U → H_U` convert | **P5** `(-e,0,0,0,+e \| -e,0)`, `E_U`-neutral | T3 |

P7/P8 and P6/P5 are landed as symmetric pairs. P7 without P8 would let depth only grow, leaving
`S^res_R` never exercised; P6 without P5 would let the purse only fill.

---

### Task 1: `A_U ↔ H_U`, and the access invariant

**Files:** `src/MetaVifi.sol`, `src/GenesisMath.sol` (docs only), `test/Airlock.t.sol` (new),
`test/FloatStrategy.t.sol`.

**Produces:** `Currency.hU`; `function pushToHub(bytes32 id, uint256 amount)` and
`function pullFromHub(bytes32 id, uint256 amount)`.

- [ ] Add `uint256 hU` to the `Currency` struct. It is **per-VFE**, not a singleton: canon's
      `NAV_LP = Q_U + C_U + H_U + V_P + V_F(Z_F) + V_R(Z_R)` (`:660`) places it inside each VFE's
      `NAV_LP`, hence inside `E_U`.
- [ ] `registerCurrency` routes the genesis buffer `ζ·provision` **out of `aU` and into `c.hU`**
      instead of leaving it in the float. Canon `:562` is explicit that the buffer arrives *"by
      the float-leg and P6 rows"*, so this is the first half of a composite Task 3 completes.
- [ ] **`navL()` gains `+ c.hU` per currency.** D26a's note that *"`C_U` never leaves `aU` so it
      is already counted as float"* becomes obsolete and must be corrected in the same change.
- [ ] **THE HEADLINE TEST — `test_split_doesNotMoveNavL`:** `navL()` before and after the split
      must be **identical**, because the dollars change ledger and not location. Assert it across
      genesis and a round trip. If `navL` moves, the split has invented or destroyed value.
- [ ] **The regression test for the defect above.** Reproduce the measurement in Why: with
      `ζ = 0.5`, provision 100,000, float 200,000, assert `maxDraw()` now returns **100,000, not
      150,000**, and that `drawFloat(maxDraw())` leaves `c.hU` untouched. `maxDraw()` itself needs
      no change — it already returns `aU`, and becomes correct once the buffer leaves.
- [ ] Assert the singleton bound still holds: `M_U = aU + Σ(sU + hU) ≤ value(USDC) + value(AYC)`
      (D31). Adding a bucket must not break it.
- [ ] Commit: `feat: the A_U <-> H_U airlock boundary`

**Known intermediate state, and it is deliberate:** at the end of T1 genesis leaves
`H_U = ζ·provision, C_U = 0`. Canon's Definition 10 (`:566`) says the genesis state is
`H_U = 0` with the buffer already in `C_U`. T3 closes that gap. Record it in the ledger rather
than treating it as a defect.

---

### Task 2: `H_U ↔ XYZ` — P7 and P8

**Files:** `src/MetaVifi.sol`, `test/Airlock.t.sol`.

**Produces:** `function addDepth(bytes32 id, uint256 usdcFromHub)` (P7) and
`function removeDepth(bytes32 id, uint256 rOut)` (P8).

Canon §5.3: balanced slices at the live `ρ`, through the parked layer. With
`λ_L = Δ_R/X_R` and `f = Y_F·λ_L`, add sets `X_R' = X_R+Δ_R, Y_F' = Y_F+f`; remove is the reverse.

- [ ] **The routing discipline is not optional** (`:377`): *"the parked books `(Z_R, Z_F)` are
      the only door to the pool"*. Both passages move through `zR`/`zF`, never directly.
- [ ] **P7 mints against hub dollars**, so `hU` falls and the position rises. `_mintVpamm` today
      is genesis-only and called once; this is the first top-up, so expect to need
      `INCREASE_LIQUIDITY` rather than `MINT_POSITION` on the existing `tokenId`.
- [ ] **P8's bound is the whole point.** `Δ_R ≤ S^res_R`, i.e. the pool retains at least
      `Δ^max_R = x(W_F)` — the redemption depth consumed if the entire circulating supply
      contracted. `ExitMath.optimalR` already computes that root; reuse it, do not re-derive.
      Named error on violation, selector pinned.
- [ ] **Both preserve `ρ` and `P_R`.** Assert both before/after, within protocol-favouring
      rounding. A move that shifts the price is not a reallocation.
- [ ] Canon `:608`: P7/P8 *"reclassify capital within the VFE; their parked↔pool transfer legs
      move no supply at all"*. So `S_R` and `S_F` must be **unchanged** by both. Assert it —
      this is the property that catches a mint or burn sneaking into a relocation.
- [ ] `test_addDepth_thenRemoveDepth_returnsToTheStart` — the round trip, within rounding.
- [ ] Mutation-test the `S^res_R` bound: remove it, confirm a test dies, restore byte-identically.
- [ ] Commit: `feat: P7 and P8, the hub <-> pool depth passages`

---

### Task 3: `H_U ↔ C_U` — P6 and P5

**Files:** `src/MetaVifi.sol`, `test/Airlock.t.sol`.

**Produces:** `Currency.cU`; `function deployHubToHeadroom(bytes32 id, uint256 d)` (P6) and
`function convertExcessHeadroom(bytes32 id)` (P5).

- [ ] Add `uint256 cU`. `navL()` gains `+ c.cU`; the headline no-move test must still hold.
- [ ] **P6:** `S_U += d, H_U -= d`. `E_U`-neutral.
- [ ] **P5:** when `RR > RR^max`, harvest `e = C_U − (RR^max − 1)·S_R` to `H_U`. `RR = S_U/S_R`
      is now computable for the first time. `RR^max` is a constructor immutable — it is a
      governance parameter and RBAC is out of scope.
- [ ] **Complete genesis.** `registerCurrency` now composes float-leg **then P6**, so the genesis
      state matches canon Definition 10 exactly: `H_U = 0`, `C_U = ζ·provision`. Assert it.
      This is what closes T1's known intermediate.
- [ ] `GenesisMath.g.cU` finally has a consumer. Assert `c.cU == g.cU` after genesis — the dead
      computation flagged in Why becomes live, and that assertion is the proof.
- [ ] Both rows are `E_U`-neutral: assert `sU + hU + cU` is invariant across P5 and P6.
- [ ] Commit: `feat: P5 and P6, the hub <-> headroom passages`

---

### Task 4: Record and recount

**Files:** `DESIGN-custody.md`, `DESIGN.md`.

- [ ] Record the split, with the **measured** defect it closes (the 150,000/100,000 figures).
- [ ] **Correct D32 and D26a.** D32 says *"the float **is** this protocol's convergence purse"*
      and D26a says `C_U` is *"already counted as float"*. Both were true and are now false.
- [ ] Note that canon's impairment order `A_U → H_U → Q_U → C_U` becomes *expressible* here but
      is still unimplemented, and that `Q_U` remains absent (`γ = 0`, no fees).
- [ ] Recount with `find src -name '*.sol'`; re-derive the ratio, do not preserve it. Expect it
      to move **against** us — this milestone buys canon fidelity with owned lines, like every
      milestone before M2e.
- [ ] Commit: `docs: record the airlock split`
