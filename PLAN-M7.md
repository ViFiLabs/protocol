# M7 — Theorem 2, through the collateral-driven door

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:subagent-driven-development.

**Goal:** Terminate a VFE exactly — balanced unwind, locked rate, and the three-claim partition —
reachable from the one door the POC can actually reach, and pay out `B_U` and the user claim.

**Spec:** `core-maths.md` §10 (Theorem 2, `:848`-`:858`), §5.5's stage 3 (`:429`), Definition 4
(`:170`, the valuation functions), Proposition 1's coverage identity, and the escrow identity
(`:147`).

## Scope, and the one place it is deliberately narrow

Canon has **three doors** into Theorem 2 (`:848`): the governance judgment on an exogenously
strained VFE, the §8.1 liquidity-driven recall plan, and the mandatory collateral-driven stage of
the loss ladder. **This milestone builds the third and only the third.** The POC has no
governance tier, no epoch, and no Allocator, so the other two have no caller.

**The narrow guard, and why it is narrow on purpose.** Canon's trigger is a VFE that *"must dip
past its liquid capacity into the `Δ^max_R` reserve"*. How much a VFE must raise is stage 3a's
pro-rata split across every VFE's liquid capacity, ordered weakest-first by ascending `δ` — and
that gauge is **M8**, not this milestone. So M7's guard fires when the impairment residual
exceeds *this VFE's own* liquid capacity. That is **exact for a single VFE and conservative for
several**: it can refuse a termination the pro-rata split would have required, never authorize
one it would not. M8 replaces the predicate, not the machinery.

Also out of scope, and each for a stated reason:

| not here | why |
|---|---|
| stages 4 (`B_U`) and 5 (Fiat, pro-rata) | they consume terminated VFEs; M8 |
| stage 3a's protocol-wide forced realization | needs the `z*+r*` gauge and `δ` ordering; M8 |
| RBAC on `terminate` / the claims | user-deferred, standing since M4 |
| the governance and recall doors | no caller exists in the POC |

## What already exists — do NOT rebuild these

Canon is explicit that this stage *"introduces no new primitive — it is a composition of P8,
Theorem 2, and the write-down rows"*. The composition parts are already here:

| Theorem 2 needs | already in `src/MetaVifi.sol` |
|---|---|
| Step 2's **balanced** unwind (preserves `k` and `ρ`, so legs realize at mark) | `_pullVpamm` — proportional decrease at the live price |
| the `Δ^max_R` reserve boundary | `residualDepth(id)` = `X_R − Δ^max_R` |
| P8 realization with proceeds landing in `H_U` | `removeDepth` — read it before writing `terminate` |
| `V_R(X_R)+V_F(Y_F)` and `V_R(Z_R)+V_F(Z_F)` | `_marks` |
| `D = P_R + ρ` | `dMark(id)`; `V_F(F_a) = F_a/D` per Definition 4 |
| `W_F` | computed inside `residualDepth` as `sF − yF − zF` |
| the exercise leg | `_burn(c, ftAmount, rtAmount)` |

## Global Constraints

- Solidity `0.8.30`; SPDX MIT line 1; named imports, absolute remapped paths.
- No `.env`; prefix runs `RPC_BASE=https://mainnet.base.org forge test`. Full suite at close,
  never `--match-contract`. Baseline **381 passing / 28 suites**, fmt clean, HEAD `61733ef`.
- **Never a bare `vm.expectRevert()`** — pin the selector AND the full payload. `vm.expectRevert`
  and `vm.prank` bind to the FIRST call; never arm one against a fixture helper that funds first.
- **Quote canon's row or equation, not its prose.** Three milestones running, briefs written from
  canon's paragraphs were wrong where its equations were right.
- Verify docblock claims against source and cite `file:line`. My own plans have cited `:608` for
  an identity that lives at `:147` — check me, do not copy me.
- `C_U` is **derived** (`S_U − S_R`, `:72`/`:100`/`:149`), never a stored field. Four milestones
  have now paid for that ruling; do not add a `cU`.

---

### Task 1: `terminate(id)` — the flag, the rate lock, the unwind, the partition

**Files:** `src/MetaVifi.sol`, `test/Termination.t.sol` (new).

The core of the milestone, and it comes first: the flag is only settable here, so every
later task's tests need this to exist. **Read `removeDepth` first** — this is its
unbounded sibling.

- [ ] Add to `Currency`: `bool terminated` and `uint256 lockedD`. **Append only** — AGENTS.md §2
      makes storage declarations append-only, and `registerCurrency` takes `Currency memory`.
- [ ] **`lockedD` is `D`, not the oracle print.** Canon's prose at `:848` says "the vFiat rate is
      locked ... the last accepted rate", but Definition 4 (`:170`) defines the user claim as
      `V_F(W_F) = W_F/D` with `D = P_R + ρ`, and Theorem 2 Step 2 settles that claim "at the
      **locked** rate against escrowed USD". After a full unwind `X_R = Y_F = 0`, so `ρ` and
      `P_R` are both unreadable and `D` MUST have been snapshotted or the claim cannot be
      computed at all. Say this in the field's docblock, citing `:170` and `:848` — it is an
      interpretation of terse prose against an explicit equation, not a quotation.
- [ ] **The guard, narrow by design.** `terminate(id)` requires that stages 1 and 2 are exhausted
      (a residual remains after the Vault claim, exactly `markYield`'s `ForcedRealizationRequired`
      condition) AND that this VFE's liquid realizable capacity — `residualDepth(id)` plus `zR`,
      valued in USD — is strictly less than that residual. Two named errors, so a refusal says
      which half failed. Do **not** invent a pro-rata share; that is M8.
- [ ] **Snapshot `D` and `W_F` BEFORE anything moves.** `lockedD = dMark(id)`;
      `W_F = ft.totalSupply() − Y_F − Z_F`. Both are unreadable afterwards.
- [ ] **The unwind is `_pullVpamm(c, X_R)` — the WHOLE position.** This is the one place allowed
      past `Δ^max_R`; termination *is* that authorization. Park the proceeds (`zR += rGot`,
      `zF += fGot`). Balanced removal preserves `k` and `ρ`, which is precisely what makes
      "realize at mark" true (Theorem 2 Step 2) — do not swap, do not route.
- [ ] **The protocol exercises only its OWN parked fiat.** Worked through, and these numbers must
      hold in the test: after the pull `S_R = Z_R` and `Z_F = S_F − W_F`, so a full exercise would
      need `Z_R·P_R = S_F > Z_F` whenever `W_F > 0`. Exercisable R is therefore `Z_F/P_R`, which
      makes `requiredF = Z_F` **exactly**; the remaining `W_F/P_R` of R is reserved against the
      user claim. `usdcToHub = (Z_F/P_R)/USDC_TO_WAD`, `sU -=` it, `hU +=` it, and `_burn` both
      legs — `removeDepth`'s LEG 2, unbounded.
- [ ] **THE PARTITION, AND THE ONE QUANTITY THAT IS EASY TO GET WRONG** (`:848`: "the Vault's
      share collapsing through the hub to the float, the rent and the user claim held static
      awaiting collection"):
      - the vault takes `qU + hU + _headroom(c)`, moved to `aU`; then `qU = 0`, `hU = 0`
      - `bU` — untouched, static
      - `sU` keeps `S_R`, which is `_headroom`'s own definition of what is left
- [ ] **DO NOT set `sU = V_F(W_F)`.** It is the obvious move and it is wrong: `S_R = W_F/P_R`
      after the unwind (Prop 1 coverage) while `V_F(W_F) = W_F/D`, and `D = P_R + ρ > P_R`, so
      it would put `S_U < S_R` — `C_U < 0`, contradicting `:72`. `_headroom` REVERTS there, and
      `navL()` calls `_headroom` on every registered currency, so one terminated VFE would brick
      `navL` protocol-wide. Canon rules it out directly (`:429`): "the senior `V_F(W_F)` and the
      **spent `C_U`** are never part of the absorbing quantity" — at this door stage 2 has
      already drained `C_U` to 0, so `_headroom(c)` is 0 here and the vault takes `qU + hU`.
      **Assert `_headroom(c) == 0` at entry** rather than assuming it.
- [ ] The surplus `S_R − V_F(W_F) = V_R(Z_R)` is deliberately NOT taken now. Canon: the parked
      `Z_R` "cancels in the final partition at its mark `V_R(Z_R)`" — it releases progressively
      as Task 3's claims burn R. Say so in the docblock; a reader will otherwise read the
      leftover as a bug.
- [ ] **Verify `rho(id)`/`dMark(id)` still read after the pool is emptied** — `_marks` and
      `navL` call them. v4 keeps `sqrtPriceX96` in `slot0` after liquidity leaves, so this
      should hold; pin it with a test rather than assume it, and if it does NOT hold, STOP and
      report rather than working around it.
- [ ] **The conservation test is the milestone's real gate:** `E_U` before termination equals
      `ΔA_U + B_U + S_R` after, to the unit modulo documented flooring. That is Theorem 2
      Step 1 — "the buckets sum to exactly the claims".
- [ ] Emit a termination event carrying `id`, `lockedD`, `W_F`, and the vault's take.
- [ ] Tests: the guard's two refusals, selector and payload pinned; the position is empty after;
      `_headroom` is 0 and `cU(id)` does not revert; the conservation identity;
      `M_U ≤ value(AUM)` across the whole operation; the R-location invariant
      (`rt.totalSupply() == pooled + zR`) still holds with `pooled == 0`.
- [ ] **Mutation-test the partition**: set `sU = W_F/lockedD` instead of leaving `S_R`, confirm a
      test dies (it should surface as `HeadroomNegative`), restore byte-identically. That pins
      the quantity canon corrected in review on 2026-07-07.
- [ ] Commit: `feat(vfe): terminate exactly, per Theorem 2`

---

### Task 2: the refusals, and keeping impairment off senior claims

**Files:** `src/MetaVifi.sol`, `test/Termination.t.sol`.

Wide but mechanical. Every test here drives a real `terminate` from Task 1.

- [ ] **Every mutating path refuses a terminated VFE**, with one named error carrying the id:
      `expansion` (`:474`), `contraction` (`:573`), `pushToHub` (`:692`), `pullFromHub` (`:718`),
      `addDepth` (`:794`), `removeDepth` (`:866`), `deployHubToHeadroom` (`:937`),
      `convertExcessHeadroom` (`:972`). A terminated VFE is not a venue; canon calls it "no
      longer a functioning venue".
- [ ] **`markYield` is the exception and must NOT refuse** — it is protocol-wide, not per-VFE.
      Instead: **`_absorbStage` and its `eTotal` pass must SKIP terminated VFEs.** Their
      remaining `S_U` and `B_U` are senior claims held static awaiting collection (Theorem 2
      Step 3), not vault equity; spreading an impairment across them would take Beta and Fiat
      money at stage 2 and invert the whole seniority. Stages 4 and 5 are where those become
      reachable, and they are M8.
- [ ] **`M_U` must still COUNT terminated VFEs.** The backing bound `M_U ≤ value(AUM)` (`:154`)
      asks whether custody holds the USDC behind every booked claim, and a terminated VFE's
      claims are still booked and still owed. So `_escrow` stays as it is and the *skip* lives in
      the spread, not in the escrow definition. **These are two different uses of the same sum —
      confuse them and the bound silently stops covering the claims it exists to cover.**
- [ ] Tests: each refusal, selector and payload pinned; a terminated VFE takes no share of an
      impairment while a live one absorbs the whole of it; `M_U ≤ value(AUM)` still holds with a
      terminated VFE in the registry; `navL()` does not revert with one present.
- [ ] **Mutation-test the skip**: let `_absorbStage` spread onto terminated VFEs, confirm a test
      dies, restore byte-identically.
- [ ] Commit: `feat(vfe): refuse a terminated VFE, and hold its claims senior`

---

### Task 3: the claims — `claimFiat` and `claimBeta`

**Files:** `src/MetaVifi.sol`, `test/Termination.t.sol`.

The payout paths promised on PR #150. Note `Q_U` is **not** one of them — it sits inside
`NAV_LP` (`:660`) and already left with the vault's collapse in Task 2.

- [ ] **`claimFiat(id, amount, to)`** — the terminated analogue of `contraction`, and it must not
      touch a pool: canon settles this claim "against escrowed USD — *not* through the pool", so
      there is no swap, no `ExitMath`, no quadratic.
      - `usdcOut = (amount/lockedD)` floored to 6dp; `sU -= usdcOut`
      - burn `amount` of FT, and `rBurn = zR·amount/ft.totalSupply()` of RT, `zR -= rBurn`
      - read `ft.totalSupply()` BEFORE the burn, and do the `mulDiv` before it too
- [ ] **Only `D` needs locking, not `P_R`.** Burning R *proportionally* to the fiat claimed keeps
      the R-location invariant without a second snapshot. Assert the invariant after each claim.
- [ ] **Each claim releases the vault's share of `V_R(Z_R)` to `A_U`.** Task 1 deliberately left
      `sU = S_R > V_F(W_F)`; the surplus is the parked book's mark, which is vault money
      (`NAV_LP`). Burning `rBurn` of R drops `S_R` by `rBurn/USDC_TO_WAD` while the user is paid
      only `usdcOut`, so `release = rBurn/USDC_TO_WAD − usdcOut` moves to `aU`. That keeps
      `C_U == 0` at every step — assert it after each claim, which is also what proves the
      release is neither over- nor under-paid.
- [ ] **`claimBeta(id)` pays `bU` to the ssAMM hook**, because `:686` is blunt that "`B_U`
      accrues only to `S_G`" and the hook is where `S_G` lives. If `totalShares() == 0`, `β`
      folded to `α` at booking (`:546`) so `bU` must already be 0 — assert that rather than
      inventing a recipient.
- [ ] Both claims require `terminated`; both revert by name otherwise, payload pinned.
- [ ] Tests: a full drain of `W_F` across two claimants leaves `sU == 0` and `zR == 0` to the
      unit; a partial claim leaves the rest claimable; `claimBeta` moves exactly `bU` and zeroes
      it; claiming twice reverts; the R-location invariant and `C_U == 0` hold after every claim;
      the total released to `aU` across a full drain equals `V_R(Z_R)` as marked at termination.
- [ ] Commit: `feat(vfe): the fiat and beta claim paths`

---

### Task 4: record and recount

**Files:** `DESIGN-custody.md`, `DESIGN.md`.

- [ ] Record termination's shape, that only the collateral door is built, and **why the guard is
      narrow** — the pro-rata gauge, not effort. Say plainly that the guard is conservative for
      several VFEs.
- [ ] Correct every standing claim that termination is wholly absent, and the `Q_U`/`B_U` payout
      note on PR #150 — `Q_U` rides the vault collapse, only `B_U` has its own path.
- [ ] Record the `lockedD` interpretation (Definition 4 against `:848`'s prose) so the next
      reader does not re-derive it.
- [ ] Recount; re-derive the ratio, do not preserve it.
- [ ] Commit: `docs: record exact termination`
