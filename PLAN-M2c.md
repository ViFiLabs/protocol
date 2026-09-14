# M2c — the yield venue and the backing invariant

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Put the protocol's idle dollars to work in approved yielding collateral, book the yield where canon puts it, and assert the backing invariant that makes the whole ledger honest.

**Architecture:** `MetaVifi` stops holding USDC idle. A `SusdsAdapter` swaps it into sUSDS through Sky's PSM3 and back out on demand, exact-out, in one transaction. The buckets do not move: `A_U` stays the allocatable-float ledger and `sU` stays per-currency escrow — what changes is that the *assets backing them* sit in AYC rather than in an idle balance. Recognized yield is marked into `S_U` per canon's P4 row.

**Tech Stack:** Foundry, Solidity 0.8.30, Sky PSM3 + sUSDS, Base mainnet fork.

**Spec:** [`DESIGN-custody.md`](DESIGN-custody.md) — D23, D24, amended below.

## Spec amendments this plan makes

| # | Amendment | Why |
|---|---|---|
| D23a | **D23 as written is wrong and is corrected here.** `A_U` does **not** become "USDC deployed into AYC venues". It stays the allocatable-float *ledger*; AYC is how the assets backing every bucket are held | Canon `:91`: `A_U` is *"the singleton's allocatable float — undeployed USD, the only pot vifiUSDC redemptions draw on"*. Canon `:89`: *"Buckets are accounting, not earmarked assets: the asset side is a pooled mix of USDC and approved yielding collateral (AYC), and each bucket's backing is a pro-rata claim on that pool."* D23 conflated a bucket with its backing. The user's intent — idle dollars earn — is unchanged |
| D31 | The backing invariant is **`M_U = A_U + Σ sU ≤ value(USDC) + value(AYC)`** | Canon's own singleton row (`:154`). It generalises the `aU + Σ sU == usdc.balanceOf(core)` equality M2b asserted: once assets earn, the asset side may **exceed** the buckets, and the inequality is the direction that must hold |
| D32 | **Yield is recognized into `sU`, split pro-rata by `sU`.** Positive branch only; `y < 0` fails closed | Canon §5.5 (`:425`): recognized yield lands as headroom, `E_U' = E_U + y`, `S_U' = S_U + y`, cross-VFE split ∝ `E_U`, and *"Vault LPs own this stream"*. In this POC `E_U = S_U` (no `Q_U`/`B_U`/`H_U`), so ∝ `E_U` is ∝ `sU`. The impairment branch is a five-stage waterfall — slack, then `A_U`→`H_U`→`Q_U`→`C_U`, then forced realization, then Beta, then Fiat — far beyond this POC, so a negative mark **reverts** rather than mis-books |

## Global Constraints

- Solidity pinned `0.8.30`; SPDX MIT on line 1 of every file.
- **Style is `DESIGN.md`'s "Conventions" section, NOT the repo's `CLAUDE.md`/`AGENTS.md`.** No section banners, no figlet headers, no central `Errors.sol`, no storage-base split. Errors declared on the contract that reverts with them.
- Verified Base addresses live in `src/Addresses.sol`, each with the evidence that identified it; never a literal elsewhere.
- **Ledgers, never balances.** `MetaVifi` makes zero `balanceOf` calls and that must stay true. The adapter is the one place a rented protocol's balance is read, and it is read through the venue's own preview, not a raw `balanceOf` of the core.
- Fork tests inherit `ForkFixture` and pin `Addresses.FORK_BLOCK`. **Every task closes on a FULL `forge test` run, not `--match-contract`.**
- FRE-PI ordering; no bare `vm.expectRevert()` — pin the selector.
- `forge fmt` clean; Conventional Commits, **scopeless**. Do not push.

**Baseline at plan start: 158 tests across 13 suites.**

## Verified facts, so nobody rediscovers them

Probed live on the pinned fork:

- `PSM3.previewSwapExactIn(USDC, sUSDS, 1000e6)` → `902213588000000000000`.
- `PSM3.previewSwapExactOut(sUSDS, USDC, 1000e6)` → `902213589000000000000` — **one wei more**. The round trip costs 1 wei of sUSDS, rounded against the caller, which is the correct direction and the reason exact-out is the withdrawal primitive.
- `Addresses.PSM3` and `Addresses.SUSDS` already exist and are pinned by fork assertions.
- `univifi/src/ayc/SkyPsmAdapter.sol` is a sibling implementation of this exact integration. **Read it for the shape, do not copy it** — D20's reasoning applies: a lifted adapter measured as owned surface tells us nothing a fresh one does.

## File Structure

| File | Responsibility |
|---|---|
| `src/SusdsAdapter.sol` (new) | The AYC venue. `deposit`, `withdrawExact`, `valuationInUSDC`. Core-gated. Knows PSM3 and sUSDS; knows nothing about buckets. |
| `src/MetaVifi.sol` | Routes idle dollars into the adapter, pulls exact dollars back, marks yield |
| `test/SusdsAdapter.t.sol` (new) | The venue in isolation |
| `test/Ayc.t.sol` (new) | The backing invariant and the yield mark |

---

### Task 1: The AYC venue

**Files:** Create `src/SusdsAdapter.sol`, `test/SusdsAdapter.t.sol`

**Interfaces:**
- Produces: `constructor(address core_)`; `function deposit(uint256 usdcIn) external onlyCore`; `function withdrawExact(uint256 usdcOut, address to) external onlyCore`; `function valuationInUSDC() external view returns (uint256)`; `error NotCore(); error ZeroCore();`

- [ ] **Step 1: Write the failing tests**

```solidity
/// @dev A round trip must not lose more than the venue's own rounding. PSM3 prices
/// exact-out one wei of sUSDS above exact-in for the same USDC, against the caller,
/// so a deposit-then-withdraw of the same amount is payable and the residue is dust.
function test_roundTrip_returnsWhatWentIn() public { ... }

/// @dev `valuationInUSDC` is REALIZABLE, not notional: it previews the whole position
/// back through the venue that would actually pay it. A notional mark would price
/// tokens the protocol could not convert.
function test_valuation_isTheRealizablePreview() public { ... }

/// @dev It must round DOWN. This mark feeds the vault's NAV, so an over-report is a
/// share price that pays departing holders with money that is not there.
function test_valuation_roundsDownAgainstItself() public { ... }

function test_deposit_revertsForAnyoneButTheCore() public { ... }   // NotCore
function test_withdrawExact_revertsForAnyoneButTheCore() public { ... }
```

- [ ] **Step 2: Run and watch them fail.**
- [ ] **Step 3: Implement.** Deposit via `swapExactIn` with `minAmountOut` = the live preview — PSM3 is 1:1 and fee-free, so that is a zero-slippage floor rather than a loosened bound. Withdraw via `swapExactOut` so the core receives *exactly* what it asked for. Value via `previewSwapExactIn` on the whole sUSDS position.
- [ ] **Step 4: Run and confirm green.**
- [ ] **Step 5: Prove both guards by mutation** — delete each, watch the named test fail for its named reason, restore.
- [ ] **Step 6: Commit** — `feat: the sUSDS yield venue`

---

### Task 2: The core deploys its dollars, and the backing invariant

**Files:** Modify `src/MetaVifi.sol`, create `test/Ayc.t.sol`

**Interfaces:** `MetaVifi` gains `SusdsAdapter public adapter` bound once by the deployer (the house pattern — `setFactory`/`setRouter` are the templates), plus `function deployIdle(uint256 amount) external onlyDeployer` and `function aycValue() public view returns (uint256)`.

- [ ] **Step 1: Write the failing test — canon's singleton row**

```solidity
/// @dev core-maths.md:154 — `M_U = A_U + Σ E_U(i) ≤ value(USDC + AYC)`. M2b asserted the
/// EQUALITY against an idle balance; once the assets earn, the asset side may exceed the
/// buckets and only the inequality holds. The direction is the whole point: buckets above
/// backing is the protocol owing more than it holds.
function test_backing_coversEveryBucket() public {
    bytes32 id = _createNgn();
    meta.deployIdle(meta.aU() / 2);
    uint256 mU = meta.aU() + meta.currency(id).sU;
    assertLe(mU, IERC20(Addresses.USDC).balanceOf(address(meta)) + meta.aycValue(), "M_U <= value(AUM)");
}
```

- [ ] **Step 2: Run and watch it fail** — `aycValue` does not exist.
- [ ] **Step 3: Implement.** `deployIdle` moves USDC into the adapter; `drawFloat` and any exact-USDC payer pull from the adapter when the idle balance is short. **`maxDraw` still bounds by `aU`** — the ledger, not the balance — because that is what the bucket says is allocatable.
- [ ] **Step 4: The invariant is not a one-shot.** Assert it after genesis, after a `split`, after `deployIdle`, and after a `drawFloat` that has to reach into the adapter. An invariant asserted once is a snapshot; this one has to survive every path that moves money.
- [ ] **Step 5: Prove it can fail.** Mutate `aycValue` to return zero and confirm the invariant test fails once dollars are deployed. If it still passes, nothing was deployed and the test is measuring an empty adapter.
- [ ] **Step 6: Full suite. Commit** — `feat: the core deploys its idle dollars into AYC`

---

### Task 3: The yield mark

**Files:** Modify `src/MetaVifi.sol`, `test/Ayc.t.sol`

**Interfaces:** `function markYield() external returns (uint256 y)`; `error YieldImpairment(uint256 marked, uint256 now_);`

Canon §5.5: recognized yield is `Δ valuationInUSDC` since the last mark, it lands as headroom (`S_U' = S_U + y`), the cross-VFE split is ∝ `E_U`, and **vault LPs own the stream**. In this POC `E_U = S_U`, so the split is ∝ `sU`.

- [ ] **Step 1: Write the failing tests**

```solidity
/// @dev Yield is real value and must reach the vault. Without a mark, sUSDS appreciation
/// is invisible: `navL` reads ledgers, and no ledger moves on its own. Parking the float
/// would then earn a return no depositor ever sees.
function test_markYield_raisesNavByTheAppreciation() public { ... }

/// @dev Split pro-rata by `sU`, canon's ∝ E_U with E_U = S_U here. Two currencies with
/// UNEQUAL escrow, so a mark that credited only the first, or split evenly, lands on a
/// different number than either.
function test_markYield_splitsProRataByEscrow() public { ... }

/// @dev The impairment branch is not built. A negative mark must REFUSE, not silently
/// under-book: canon's y < 0 path is a five-stage seniority waterfall, and approximating
/// it would put losses on the wrong claimant.
function test_markYield_refusesAnImpairment() public { ... }   // YieldImpairment
```

- [ ] **Step 2: Run and watch them fail.**
- [ ] **Step 3: Implement.** Track the last-marked valuation; `y = now − marked`; credit `sU` pro-rata; store the new mark. Warp time in the test to make sUSDS actually appreciate — `vm.warp` past a real interval on the fork, so the yield is the venue's own and not a mock's.
- [ ] **Step 4: Prove the pro-rata split.** Mutate it to credit `currencyIds[0]` alone and confirm only the two-currency test fails. A single-currency test cannot tell a split from a return of the first element — this project has shipped that exact blind spot twice.
- [ ] **Step 5: Full suite. Commit** — `feat: recognize AYC yield as headroom`

---

### Task 4: Record what changed

**Files:** Modify `DESIGN-custody.md`, `DESIGN.md`

- [ ] **Step 1: Record D23a, D31 and D32.** D23a is a **correction to a shipped decision**, so say plainly that D23 was wrong and why, rather than quietly restating it.
- [ ] **Step 2: Update the milestone table** and the rented-protocol count — PSM3 and sUSDS were already rented and already counted; nothing new is rented here, and that is worth stating because it is the first milestone since M1 that adds no venue.
- [ ] **Step 3: Recount the owned surface** with `DESIGN.md`'s own rule and update the thesis arithmetic. Last count: 2,107 raw / 920 code, a 3.3x reduction at comparable scope.
- [ ] **Step 4: Commit** — `docs: record the yield venue and the backing invariant`

## Self-review notes

- Task 1 knows nothing about buckets and Task 2 knows nothing about PSM3. That boundary is what lets the venue be swapped for Morpho or another AYC without touching the ledger.
- `sU` was written-but-unread after M2b. Task 3 gives it a second reader and Task 2 gives it a first: the backing invariant.
- Canon's impairment waterfall is deliberately unbuilt. The named revert is the honest posture — sUSDS's price per share is non-decreasing in normal operation, so the branch should be unreachable, and a POC that approximated a seniority waterfall would be worse than one that refuses.
- Carried into M2d: the router must supply slippage through `amountOutMinimum` (`sqrtPriceLimitX96` is inert against these pools), must treat an unpriceable ssAMM quote as no route, and must be bound to `MetaVifi.setRouter` before `split` can run at all.
