# M2d — the round trip

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A user can enter the currency with USDC and leave with USDC, through one router across both v4 pools.

**Architecture:** Canon's P1 and P2. Entry mints both legs into the parked books, swaps the minted R *forward* through the vpAMM, and hands the user all the fiat. Exit is the reverse and is harder: the user's fiat splits between buying R from the pool and exercising it, and the optimal split is a quadratic. The vpAMM leg is vault-side on both routes — canon reserves the parked↔pool door to the protocol — so `MetaVifi` owns it and the router chains the user-facing ssAMM hop.

**Tech Stack:** Foundry, Solidity 0.8.30, Uniswap v4, Base mainnet fork.

**Spec:** [`DESIGN-custody.md`](DESIGN-custody.md) — D27 amended below, D29.

## Spec amendments this plan makes

| # | Amendment | Why |
|---|---|---|
| D27a | **D27 is refined.** The router owns the **ssAMM** hop; the **vpAMM** leg belongs to `MetaVifi` and is part of the mint and the exit, not a router swap | D27 was written when `split` handed both legs to a caller. M2b ended that: R is protocol-internal and *"the parked books are the only door to the pool"* (`core-maths.md:87`). Canon's P1 swaps the minted R *forward through the pool* as a vault-side move (`:299`), and P2's swap leg buys R *from* the pool the same way. A router holding protocol R at any point would reintroduce the third R location Prop 9 forbids |
| D27b | `split` is **superseded by `expand`** as the entry point, and stays as its mint leg | `split` is half an operation — M2b recorded that its value-neutrality holds only at `P_R == O_R` because canon's mint is not meant to stand alone. `expand` is the whole row, and it is where the composed value property actually holds |

## Global Constraints

- Solidity pinned `0.8.30`; SPDX MIT on line 1 of every file.
- **Style is `DESIGN.md`'s "Conventions" section, NOT the repo's `CLAUDE.md`/`AGENTS.md`.** No section banners, no figlet headers, no central `Errors.sol`, no storage-base split. Errors declared on the contract that reverts with them.
- **Ledgers, never balances**, for anything that marks. `MetaVifi` makes no `balanceOf` call that feeds a mark; the one balance read it has (`_fund`) routes rather than marks.
- Verified Base addresses only from `src/Addresses.sol`; fork tests inherit `ForkFixture` and pin `Addresses.FORK_BLOCK`.
- FRE-PI ordering; no bare `vm.expectRevert()` — pin the selector.
- **Every task closes on a FULL `forge test` run**, no `--match-contract`.
- `forge fmt` clean; Conventional Commits, **scopeless**. Do not push.

**Baseline at plan start: 193 tests across 15 suites.**

## This POC's simplifications, stated once

`γ = 0` (no fee, so `Δ_U = Δ^in_U` and `Q_U = B_U = 0`) and `λ = 1` (pinned at milestone 1, so `Δ_R = Δ_U`). Both are already true of the code; naming them here stops a reader deriving canon's fee terms and finding them missing.

## Carried into this milestone

- **Slippage comes from `amountOutMinimum`.** `sqrtPriceLimitX96` is inert against these pools — `Pool.swap`'s zero early-return precedes both price-limit checks — and that is documented on the hook. A route that relied on the price limit would have no slippage protection at all.
- **An unpriceable ssAMM quote is *no route*, not a failure.** `SsammMath` reverts `DidNotConverge` at extreme skew and `OutOfDomain` on unrepresentable pairs, and the hook lets both bubble through v4's `WrappedError` intact so a caller can tell them from a defect.
- **`SwapAmountTooSmall` rejects genuine dust** by design. The router must not present dust to the ssAMM.
- **`MetaVifi.setRouter` must be bound** before `split` — and now `expand` — can run at all.
- **Capability gap, still open:** nothing can top up an existing currency's vpAMM position. Canon's balanced push (P7) needs it. Out of scope here; note it if a route wants it.

## File Structure

| File | Responsibility |
|---|---|
| `src/ExitMath.sol` (new) | Definition 7's optimal-redemption root, pure |
| `src/MetaVifi.sol` | `expand` (P1) and `contract` (P2) — the mint, the vault-side vpAMM leg, the exercise |
| `src/ViFiRouter.sol` (new) | The two user routes, chaining the ssAMM hop |
| `test/ExitMath.t.sol` (new) | Pure + differential |
| `test/Router.t.sol` (new) | The round trip |

---

### Task 1: The exit root

**Files:** Create `src/ExitMath.sol`, `test/ExitMath.t.sol`

Canon Definition 7 — the physical root of `a x² + b x + c = 0` with `a = P_R`, `b = −[(Y_F + Δ^exit_F) + P_R X_R]`, `c = Δ^exit_F X_R`:

```
x(Δ^exit_F) = [ (Δ^exit_F + Y_F + P_R·X_R) − √( (Δ^exit_F + Y_F + P_R·X_R)² − 4·P_R·X_R·Δ^exit_F ) ] / (2·P_R)
```

- [ ] **Step 1: Write the failing tests.** The properties that can each fail independently:
  - `x(0) = 0` — committing nothing buys nothing.
  - **Monotone:** more exit fiat buys strictly more R.
  - **Bounded by the pool:** `x < X_R` always. The pool cannot be emptied, and a root that reaches `X_R` divides by zero in the swap leg.
  - **The split is exact:** `Y_F·x/(X_R − x) + x·P_R == Δ^exit_F` to within rounding — this is the definition it solves, and the assertion that catches a wrong root rather than merely an imprecise one.
- [ ] **Step 2: Run and watch them fail.**
- [ ] **Step 3: Implement.** `Math.sqrt`, `Math.mulDiv` on every product that could overflow at WAD scale. **Round the root DOWN** — it is what the user receives, so the residue stays with the pool.
- [ ] **Step 4: Add the differential**, the same shape `SsammMath` uses: solve the quadratic in `mpmath` at 50 digits via `vm.ffi` and assert agreement. Reuse `test/differential/`'s harness rather than writing a second one.
- [ ] **Step 5: Prove the discriminant guard.** Feed it inputs that would make the discriminant negative and confirm it reverts by name rather than underflowing. If no such input exists, say why with the algebra rather than asserting it.
- [ ] **Step 6: Commit** — `feat: Definition 7's optimal redemption root`

---

### Task 2: `expand` — canon's P1

**Files:** Modify `src/MetaVifi.sol`, create/extend `test/Router.t.sol`

**Interfaces:** `function expand(bytes32 id, uint256 usdcIn, address to) external onlyRouter returns (uint256 ftOut)`

Canon `:299`: mint `Δ_R = Δ_U·λ` and `Δ_F = Δ_U·O_R`, swap the minted R forward through the vpAMM for `Δ^swap_F = Y_F·Δ_R/(X_R + Δ_R)`, and the user receives `Δ_F + Δ^swap_F`.

- [ ] **Step 1: Write the failing test.**

```solidity
/// @dev The whole of canon's P1, which `split` is only the mint leg of. The user receives
/// BOTH the directly-minted fiat and what the swapped R fetched -- and the R itself never
/// leaves, because the parked books are the only door to the pool.
function test_expand_paysBothLegsAndKeepsTheR() public {
    bytes32 id = _createNgn();
    uint256 out = _expand(id, 10_000e6, user);
    assertEq(meta.currency(id).ft.balanceOf(user), out, "the user holds W_F");
    assertEq(meta.currency(id).rt.balanceOf(user), 0, "and no R, ever");
    assertGt(out, _directMintOnly(id, 10_000e6), "more than the mint leg alone: the swap leg paid too");
}
```

- [ ] **Step 2: Run and watch it fail.**
- [ ] **Step 3: Implement.** Reuse `split`'s mint as the first leg rather than duplicating it. The forward swap moves R from `zR` into the pool and fiat out of the pool into `zF`; both ledgers must follow, or the parked marks go stale and `navL` is wrong.
- [ ] **Step 4: Assert `S_R = X_R + Z_R` still holds** after an expansion, over real balances. It is Prop 9's foundation and this is the first operation that moves R between the two locations.
- [ ] **Step 5: Prove the swap leg is load-bearing.** Skip it and pay only `Δ_F`; confirm the test fails by the swap leg's amount.
- [ ] **Step 6: Full suite. Commit** — `feat: expand, canon's P1 entry`

---

### Task 3: `contract` — canon's P2

**Files:** Modify `src/MetaVifi.sol`, `test/Router.t.sol`

**Interfaces:** `function contract_(bytes32 id, uint256 ftIn, address to) external onlyRouter returns (uint256 usdcOut)`

The user commits `Δ^exit_F`; `ExitMath` splits it into the swap leg that buys `x` R from the pool and the exercise leg `x·P_R` that redeems it for `x` USDC at par.

- [ ] **Step 1: Write the failing test.** The property that matters is **the exit does not reprice the currency** — canon's whole reason for the optimal split is that a departing holder must not punish the remaining ones:

```solidity
function test_contract_exitsAtThePrevailingRate() public {
    bytes32 id = _createNgn();
    uint256 before = meta.pR(id);
    _contract(id, ftIn, user);
    assertApproxEqRel(meta.pR(id), before, 1e15, "the exit did not move P_R");
}
```

- [ ] **Step 2: Run and watch it fail.**
- [ ] **Step 3: Implement.** Burn the committed fiat, buy `x` from the pool, exercise at par for `x` USDC. **The USDC may not be idle** — pull it through `_fund` so the payment works with the float deployed in AYC, and book the friction as `drawFloat` does.
- [ ] **Step 4: Assert the round trip.** Expand then contract the whole position and assert the user is down by no more than the pools' spread and rounding — and say what that figure actually is rather than fitting a tolerance to it.
- [ ] **Step 5: Assert `S_R = X_R + Z_R`** again. Contraction moves R the other way and burns it.
- [ ] **Step 6: Full suite. Commit** — `feat: contract, canon's P2 exit`

---

### Task 4: The router

**Files:** Create `src/ViFiRouter.sol`, `test/Router.t.sol`

**Interfaces:** `usdcToFiat(bytes32 id, uint256 usdcIn, uint256 minFiatOut, address to)` and `fiatToUsdc(bytes32 id, uint256 fiatIn, uint256 minUsdcOut, address to)`.

Per D29 it extends `v4-periphery`'s abstract `V4Router`, which already carries the swap plumbing, delta resolution and action decoding.

- [ ] **Step 1: Write the failing tests** — the full round trip USDC → rwaFiat → USDC, and that each direction refuses when its minimum is not met.
- [ ] **Step 2: Run and watch them fail.**
- [ ] **Step 3: Implement.** `usdcToFiat` calls `expand` then swaps the FT to rwaFiat on the ssAMM; `fiatToUsdc` swaps rwaFiat to FT then calls `contract_`. **Slippage is `amountOutMinimum` on the ssAMM hop plus the `min…Out` argument on the whole route** — never `sqrtPriceLimitX96`, which is inert here.
- [ ] **Step 4: Handle no-route honestly.** An ssAMM leg that cannot be priced reverts `DidNotConverge`/`OutOfDomain` through v4's `WrappedError`. Let it bubble with its selector intact; do not catch it into a generic failure, and do not present dust the hook will refuse.
- [ ] **Step 5: Bind it.** `MetaVifi.setRouter` is deployer-gated and once-only, and until it is set nothing can mint. The fixture must bind it.
- [ ] **Step 6: Prove the slippage bound binds.** Set a minimum one unit above what the route returns and confirm the named revert.
- [ ] **Step 7: Full suite. Commit** — `feat: the router, both directions`

---

### Task 5: Record what changed

**Files:** Modify `DESIGN-custody.md`, `DESIGN.md`

- [ ] **Step 1: Record D27a and D27b**, and mark M2d done in the milestone table.
- [ ] **Step 2: Recount** with `DESIGN.md`'s own rule. Last: 2,412 raw / 1,021 code, ~3.1x at comparable scope. Report the real number and re-derive the ratio; do not preserve it.
- [ ] **Step 3: State what the POC now does end to end** — a user enters and exits, both books priced by rented or owned v4 pools, the float earning in AYC — and what it still does not: no fees, no `λ` funding rule, no impairment waterfall, no async redemption, no G-book valuation.
- [ ] **Step 4: Commit** — `docs: record the round trip`

## Self-review notes

- Task 1 is pure and has no v4 dependency, so it can be written and differentially tested without a fork — the same shape that made `SsammMath` cheap to get right.
- Tasks 2 and 3 both move R between `Z_R` and `X_R`, which is why each re-asserts `S_R = X_R + Z_R` rather than trusting the other.
- The router is last because it composes what Tasks 2 and 3 build; writing it first would mean mocking them.
- `expand` supersedes `split` as the entry point but does not delete it: `split` remains the mint leg, and its tests remain the mint's coverage.
