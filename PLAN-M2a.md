# M2a — the ssAMM on Uniswap v4

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Move the G-book off Curve and onto a Uniswap v4 pool priced by a stableswap hook we own, with the Issuer's claim recorded as `S_G` on that hook.

**Architecture:** One hook contract serves every currency, keyed by `PoolId` (D30). It holds the FT/fiat reserves itself and prices swaps through `beforeSwap` with `beforeSwapReturnDelta` — the v4 custom-curve pattern — so the pool has no tick liquidity at all. `ViFiFactory` takes the hook as an immutable and opens each currency's ssAMM against it.

**Tech Stack:** Foundry, Solidity 0.8.30, Uniswap v4 (`v4-core`, `v4-periphery`), Base mainnet fork.

**Spec:** [`DESIGN-custody.md`](DESIGN-custody.md) — D19–D22, D28, D30.

## Global Constraints

- Solidity pinned `0.8.30`; SPDX MIT on line 1 of every file. A file that must deploy a concrete `PoolManager` floats `^0.8.26` instead — v4-core pins it exactly and no single compiler satisfies both.
- **Style is `DESIGN.md`'s "Conventions" section, NOT the repo's `CLAUDE.md`/`AGENTS.md`.** No section banners, no figlet headers, no central `Errors.sol`, no `<Contract>Storage.sol` split. Errors are declared on the contract that reverts with them. This deviation is deliberate and has governed every POC commit.
- Verified Base addresses live in `src/Addresses.sol`; never a literal elsewhere.
- Fork tests inherit `ForkFixture` and pin `Addresses.FORK_BLOCK`. Run with `RPC_BASE=https://mainnet.base.org` inline and always `--match-contract` — the public endpoint is rate-limited.
- `A^ss = 100`, `f^ss = 0`. Both are per-currency registry params (`ssammA`, `ssammFee`); the hook stores `A` per `PoolId`.
- `forge fmt` clean; Conventional Commits, **scopeless** (a scoped commit is rejected by the hook).
- No bare `vm.expectRevert()` — pin the selector. This plan's predecessor shipped one twice that passed with its guard deleted because an unrelated revert fired first.
- Do not push.

## File Structure

| File | Responsibility |
|---|---|
| `src/SsammMath.sol` (new) | The stableswap invariant, pure. `D` from reserves, and `y` from `x` and `D`. No v4, no tokens, no decimals — WAD in, WAD out. |
| `src/SSAMMHook.sol` (new) | The v4 hook. Permissions, per-`PoolId` reserves and `A`, the `S_G` share ledger, liquidity in/out, and `beforeSwap` pricing against its own reserves. |
| `src/ViFiFactory.sol` | Opens the ssAMM as a v4 pool against the hook instead of deploying a Curve pool; `seedCurrency` deposits into the hook. |
| `test/SsammMath.t.sol` (new) | Pure unit + differential tests. No RPC. |
| `test/SsammHook.t.sol` (new) | Fork tests: permissions, liquidity, swaps both directions. |
| `test/Factory.t.sol` | Updated for the v4 ssAMM. |
| `src/interfaces/ICurvePool.sol`, `ICurveNGFactory.sol` | Deleted in Task 6. |

---

### Task 1: The stableswap invariant, pure

**Files:**
- Create: `src/SsammMath.sol`
- Test: `test/SsammMath.t.sol`

**Interfaces:**
- Produces:
  - `function d(uint256 x, uint256 y, uint256 a) internal pure returns (uint256)`
  - `function y(uint256 x, uint256 dInv, uint256 a) internal pure returns (uint256)`
  - `error DidNotConverge();`

Both take and return WAD. Two coins only — the ssAMM is always a pair, so do not generalise to `n`.

The invariant, for `n = 2` with amplification `A`:

```
A·n^n·S + D = A·D·n^n + D^(n+1) / (n^n · P)
```
with `S = x + y`, `P = x·y`, `n = 2`. Solve `D` by Newton from `S`, and `y` by Newton from `x` and `D`.

- [ ] **Step 1: Write the failing tests**

```solidity
/// @dev At equal reserves the invariant degenerates: D is exactly the sum,
/// for every A. This is the one point with a closed form, so it pins the
/// solver against arithmetic rather than against itself.
function test_d_atBalancedReservesIsTheSum() public pure {
    assertEq(SsammMath.d(1000e18, 1000e18, 100), 2000e18, "D == x + y at parity");
    assertEq(SsammMath.d(1e18, 1e18, 1), 2e18, "and it does not depend on A");
}

/// @dev The round trip: y(x, d(x,y)) must return the y we started from.
function test_y_invertsD() public pure {
    uint256 dd = SsammMath.d(900e18, 1100e18, 100);
    assertApproxEqAbs(SsammMath.y(900e18, dd, 100), 1100e18, 1e6, "y inverts D");
}

/// @dev A swap moves reserves along the curve, so D is conserved. This is the
/// property the hook depends on and the one a wrong solver breaks.
function test_d_isConservedAcrossTheCurve() public pure {
    uint256 dd = SsammMath.d(1000e18, 1000e18, 100);
    uint256 y1 = SsammMath.y(1200e18, dd, 100);
    assertApproxEqRel(SsammMath.d(1200e18, y1, 100), dd, 1e12, "D conserved");
}

/// @dev Higher A is a flatter curve, so the same trade costs less slippage.
/// Asserted as an ordering, which a constant-product implementation fails.
function test_higherAmplificationIsFlatter() public pure {
    uint256 dLo = SsammMath.d(1000e18, 1000e18, 10);
    uint256 dHi = SsammMath.d(1000e18, 1000e18, 1000);
    uint256 outLo = 1000e18 - SsammMath.y(1100e18, dLo, 10);
    uint256 outHi = 1000e18 - SsammMath.y(1100e18, dHi, 1000);
    assertGt(outHi, outLo, "A=1000 gives more out than A=10 for the same in");
}
```

- [ ] **Step 2: Run and watch them fail**

```bash
forge test --match-contract SsammMathTest -vv
```
Expected: FAIL — `src/SsammMath.sol` does not exist.

- [ ] **Step 3: Implement**

Newton on `D`, seeded at `S`, iterating

```
D_{k+1} = (Ann·S + 2·D_P) · D_k / ((Ann - 1)·D_k + 3·D_P)
```
with `D_P = D_k^3 / (4·x·y)` and `Ann = A·4`. Converge to 1 wei, cap the iterations, and revert `DidNotConverge` on the cap rather than returning a half-solved value. Solve `y` the same way from the quadratic in `y`.

Use `Math.mulDiv` for every product that could overflow at WAD scale.

- [ ] **Step 4: Run and confirm green**

- [ ] **Step 5: Prove the convergence guard**

Drop the iteration cap to 1, confirm `test_y_invertsD` fails with `DidNotConverge`, restore, confirm green. A solver that silently returns an unconverged value is the failure mode this guard exists for.

- [ ] **Step 6: Add the differential test**

The repo already runs FFI differential tests against `mpmath` (`buildspecs` pins it). Add one: generate reserve pairs, compute `D` and `y` in Python at 50 digits, and assert the Solidity result agrees to 1e-12 relative. This is the layer that catches fixed-point drift.

- [ ] **Step 7: Commit** — `feat: the ssAMM stableswap invariant`

---

### Task 2: The hook — permissions, reserves and shares

**Files:**
- Create: `src/SSAMMHook.sol`
- Test: `test/SsammHook.t.sol`

**Interfaces:**
- Consumes: `SsammMath` (Task 1).
- Produces:
  - `constructor(IPoolManager pm)`
  - `function getHookPermissions() public pure returns (Hooks.Permissions memory)`
  - `function initializePool(PoolKey calldata key, uint256 a) external` — records `A`; callable once per pool
  - `function addLiquidity(PoolKey calldata key, uint256 amount0, uint256 amount1) external returns (uint256 shares)`
  - `function removeLiquidity(PoolKey calldata key, uint256 shares) external returns (uint256 amount0, uint256 amount1)`
  - `function reserves(PoolId id) external view returns (uint256 r0, uint256 r1)`
  - `function totalShares(PoolId id) external view returns (uint256)`
  - `mapping(PoolId => mapping(address => uint256)) public shares`
  - `error NotPoolManager(); error PoolNotConfigured(); error PoolAlreadyConfigured(); error NoLiquidityToAdd(); error TickLiquidityUnsupported();`

**Permissions:** `beforeInitialize` false, `beforeAddLiquidity` **true**, `beforeSwap` **true**, `beforeSwapReturnDelta` **true**; everything else false. `beforeAddLiquidity` exists solely to revert `TickLiquidityUnsupported` — this pool has no tick liquidity, and a position minted into it would be silently unpriceable.

There is no `BaseHook` in the vendored `v4-periphery` (D28) — implement `IHooks` directly and guard every callback with `msg.sender == address(poolManager)`.

- [ ] **Step 1: Write the failing tests**

Mine the hook address with `HookMiner` from `lib/v4-periphery/test/shared/HookMiner.sol`, deploy at that salt, and assert:

```solidity
function test_hookAddressEncodesItsPermissions() public view {
    uint160 flags = uint160(Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
        | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG);
    assertEq(uint160(address(hook)) & Hooks.ALL_HOOK_MASK, flags, "address bits are the permissions");
}

function test_addLiquidity_firstDepositMintsSharesAndTakesBothLegs() public { ... }
function test_addLiquidity_revertsOnAZeroLeg() public { ... }          // NoLiquidityToAdd
function test_removeLiquidity_returnsThePairProRata() public { ... }
function test_modifyLiquidityThroughThePoolManager_reverts() public { ... }  // TickLiquidityUnsupported
function test_callbacks_revertForAnyoneButThePoolManager() public { ... }    // NotPoolManager
```

The first-deposit share rule is `shares = amount0Wad + amount1Wad` (the balanced-reserve `D`), and every later deposit is pro-rata on `D`. State that in NatSpec.

- [ ] **Step 2: Run and watch them fail.**

- [ ] **Step 3: Implement.** Reserves are stored in **token units** per `PoolId`, normalised to WAD only when handed to `SsammMath` — FT is 18d, fiat is 6d, and conflating them is the decimal bug this plan has already hit twice.

- [ ] **Step 4: Run and confirm green.**

- [ ] **Step 5: Prove the guards.** Delete each of `NotPoolManager` and `TickLiquidityUnsupported` in turn, confirm the named test fails for the reason it names, restore.

- [ ] **Step 6: Commit** — `feat: the ssAMM hook's reserves and share ledger`

---

### Task 3: The hook — pricing swaps against its own reserves

**Files:**
- Modify: `src/SSAMMHook.sol`, `test/SsammHook.t.sol`

**Interfaces:**
- Produces: `function beforeSwap(address, PoolKey calldata, IPoolManager.SwapParams calldata, bytes calldata) external returns (bytes4, BeforeSwapDelta, uint24)`

- [ ] **Step 1: Write the failing tests**

```solidity
/// @dev A swap at parity through a flat curve returns near 1:1, and both
/// reserves move by the amounts traded. Asserting the reserves as well as the
/// output is what separates "the hook priced it" from "the pool did".
function test_swap_exactInputPricesOnTheCurve() public { ... }
function test_swap_bothDirections() public { ... }
function test_swap_conservesD() public { ... }
function test_swap_revertsWhenThePoolHasNoReserves() public { ... }   // PoolNotConfigured
```

- [ ] **Step 2: Run and watch them fail.**

- [ ] **Step 3: Implement the custom-curve settlement.**

For an exact-input swap the hook takes the input as ERC-6909 claims and pays the output from its own:

```solidity
poolManager.mint(address(this), inputCurrency.toId(), amountIn);
poolManager.burn(address(this), outputCurrency.toId(), amountOut);
return (IHooks.beforeSwap.selector,
        toBeforeSwapDelta(int128(int256(amountIn)), -int128(int256(amountOut))), 0);
```

Sign convention is the thing to get right: the **specified** delta is positive for the amount the swapper owes, the **unspecified** negative for what they receive. Handle `amountSpecified < 0` (exact input) and `> 0` (exact output) explicitly, or revert on the direction you do not implement rather than mispricing it silently.

Fee is `f^ss = 0`, so no fee term — but read `A` from storage per pool, never a constant.

- [ ] **Step 4: Run and confirm green.**

- [ ] **Step 5: Prove the pricing is the hook's.** Replace the `SsammMath` call with a constant-product quote, confirm `test_swap_exactInputPricesOnTheCurve` and `test_swap_conservesD` both fail, restore. If either still passes, the test is measuring the pool rather than the curve.

- [ ] **Step 6: Commit** — `feat: the ssAMM hook prices swaps on the stableswap curve`

---

### Task 4: createCurrency opens the ssAMM as a v4 pool

**Files:**
- Modify: `src/ViFiFactory.sol`, `test/Factory.t.sol`

**Interfaces:**
- Produces: `ViFiFactory` gains `IHooks public immutable ssammHook` as a constructor argument.

- [ ] **Step 1: Write the failing test**

```solidity
function test_createCurrency_opensTheSsammAsAV4Pool() public {
    bytes32 id = _createNgn();
    MetaVifi.Currency memory c = meta.currency(id);
    // ssammPool is now a PoolId, not a Curve pool address
    (uint256 r0, uint256 r1) = hook.reserves(c.ssammPoolId);
    assertEq(r0 + r1, 0, "opened empty — seedCurrency funds it");
    assertEq(hook.amplification(c.ssammPoolId), SSAMM_A, "A^ss recorded per pool");
}
```

The registry field changes from `address ssammPool` to `PoolId ssammPoolId`. Update the `Currency` struct, `registerCurrency`, and every reader.

- [ ] **Step 2: Run and watch it fail.**

- [ ] **Step 3: Implement.** `_openSsamm` stops calling `ICurveNGFactory.deploy_plain_pool` and instead builds the `PoolKey` for FT/fiat with `hooks: ssammHook`, sorts the two currencies by address as `_openVpamm` already does, calls `poolManager.initialize`, and calls `hook.initializePool(key, p.ssammA)`.

The ssAMM's `sqrtPriceX96` at initialise is the parity price adjusted for the decimal gap between FT (18d) and fiat (6d) — it is **not** `1 << 96`. Derive it; do not copy the vpAMM's helper, which prices against a rate.

- [ ] **Step 4: Run and confirm green** — including every pre-existing Factory test.

- [ ] **Step 5: Commit** — `feat: createCurrency opens the ssAMM on Uniswap v4`

---

### Task 5: seedCurrency deposits into the hook

**Files:**
- Modify: `src/ViFiFactory.sol`, `test/Factory.t.sol`

- [ ] **Step 1: Write the failing test**

```solidity
function test_seedCurrency_givesTheIssuerGenesisGuarantorShares() public {
    bytes32 id = _createNgn();
    ...
    assertGt(hook.shares(c.ssammPoolId, ISSUER), 0, "S_G > 0 from birth");
    assertEq(hook.shares(c.ssammPoolId, ISSUER), hook.totalShares(c.ssammPoolId),
             "the Issuer is the whole G-book at genesis");
}
```

Keep the existing value-parity assertion — it is what catches a dropped `1e12` scaling — and keep `ZeroRwaLeg`.

- [ ] **Step 2: Run and watch it fail.**

- [ ] **Step 3: Implement.** Pull the Issuer's `W_F` of FT and `W_F / 1e12` of fiat, approve the hook, call `hook.addLiquidity`, and credit the resulting shares to the Issuer — the hook's `addLiquidity` should credit `msg.sender`, so either the factory forwards them or the hook takes an explicit `to`. Pick one and say why in NatSpec.

Curve's `add_liquidity`, `coins(0)` read-back and `min_mint_amount` reasoning all go with this change; the front-run comment they justified goes too, but **check whether the same window exists against the v4 pool** before deleting the reasoning — a hook whose first deposit anyone can front-run has the same problem in a different venue.

- [ ] **Step 4: Run and confirm green.**

- [ ] **Step 5: Commit** — `feat: seedCurrency funds the G-book through the hook`

---

### Task 6: Retire Curve

**Files:**
- Delete: `src/interfaces/ICurvePool.sol`, `src/interfaces/ICurveNGFactory.sol`
- Modify: `src/Addresses.sol`, `DESIGN.md`, `DESIGN-custody.md`

- [ ] **Step 1: Delete the two interfaces and the `CURVE_NG_FACTORY` constant**, plus any fork assertion pinning Curve's surface.
- [ ] **Step 2: Build and run the full suite.** Anything still referencing them is a migration an earlier task missed.
- [ ] **Step 3: Update the rented-address evidence table** in `DESIGN.md` — Curve leaves the rented set, and the "five protocols" claim in both design docs becomes four.
- [ ] **Step 4: Commit** — `refactor: retire the Curve stableswap integration`

---

## Self-review notes

- Task 4 changes `Currency.ssammPool` (an address) to `ssammPoolId` (a `PoolId`). Tasks 5 and 6 and every existing reader consume the new field; nothing consumes the old one after Task 4.
- Task 1's `SsammMath` is consumed by Tasks 2 and 3 only. It never sees a token or a decimal.
- `GenesisMath` is untouched by all six tasks. Definition 10 does not change because the venue did.
- The `S_G` ledger arrives in Task 2 and is credited in Task 5 — D22's reversal of D13 lands there, and `seedCurrency` stops being the only place the Issuer's claim exists.
