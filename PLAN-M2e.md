# M2e — one hook per pool, rebased on OpenZeppelin's `BaseCustomCurve`

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:subagent-driven-development.

**Goal:** Retire the hand-rolled multi-pool `SSAMMHook` in favour of a single-pool hook derived
from `@openzeppelin/uniswap-hooks`' `BaseCustomCurve`, and make `createCurrency` take a
caller-mined hook address.

**Spec:** `DESIGN-custody.md` — D35 (approved), D30 (**reversed by this plan**), D28, D36.

**Architecture:** `BaseCustomAccounting` stores a single `PoolKey` and binds it one-shot in
`_beforeInitialize`, so one hook instance serves exactly one pool. D30 chose the opposite to keep
`createCurrency` self-contained; the user has reversed that, accepting an off-chain CREATE2 mine
per currency in exchange for fault isolation and less owned surface. Capital efficiency is
unaffected — every ssAMM pairs currency *i*'s FT against its own rwaFiat, so no two pools share
a token and no cross-pool netting was ever available.

## Global Constraints

- Solidity `0.8.30`; SPDX MIT line 1; named imports with absolute remapped paths.
- v4-core is pinned at `d153b04` (post-`v4.0.0`, untagged). `SwapParams` and
  `ModifyLiquidityParams` come from `v4-core/src/types/PoolOperation.sol`.
- `@openzeppelin/uniswap-hooks/` is remapped to `lib/uniswap-hooks/` at **v1.2.1**.
- No `.env` here and a hook forbids reading one. Prefix every run:
  `RPC_BASE=https://mainnet.base.org forge test`. Never `--match-contract` at task close.
- **Never a bare `vm.expectRevert()`** — pin every selector.
- Verify safety claims against source and cite `file:line`. Treat this plan as an argument, not
  ground truth; if the code disagrees, the code wins — report it with numbers.
- Baseline entering M2e: **235 passing / 20 suites**, `forge fmt --check` clean.

---

### Task 1: The rebased hook

**Files:** rewrite `src/SSAMMHook.sol`; update `test/SsammHook.t.sol`.

**Produces:**
```solidity
constructor(IPoolManager poolManager_, uint256 a_)   // A is immutable; NO factory arg
uint256 public immutable amplification;
function reserves() external view returns (uint256 r0, uint256 r1);
function wadScales() external view returns (uint256 scale0, uint256 scale1);
function totalShares() external view returns (uint256);
mapping(address => uint256) public shares;
uint256 public constant MINIMUM_LIQUIDITY = 1000;    // D36, preserved
```

Extend `BaseCustomCurve` and override `_getUnspecifiedAmount`, `_getAmountIn`, `_getAmountOut`,
`_mint`, `_burn`. Keep `SsammMath` exactly as it is — it is already differentially tested and is
not in scope.

**What drops out, and why the saving is larger than D35 estimated:** every
`mapping(PoolId => …)` collapses to a plain field, and `config`, `initializePool`, `setFactory`,
`onlyFactory` and `PoolNotConfigured` all disappear — `A` is a constructor immutable and the
pool key binds itself.

**THE ORDERING TRAP — read this before designing the constructor.** `A` can be immutable, but
the **decimal scales cannot**. They derive from the two legs' `decimals()`, and the FT does not
exist until `createCurrency` runs — while the caller must mine the hook address *before* that.
So constructor args must be computable off-chain ahead of the currency: `(poolManager, a)` only.
Read and store the scales in `_beforeInitialize`, which receives the `PoolKey`.

- [ ] Port `test/SsammHook.t.sol` to the single-pool surface, keeping its `A = 100` / `A = 10`
      differential vectors — those are independently derived from `test/differential/ssamm_math.py`
      and remain the acceptance test for the curve.
- [ ] Preserve D36's `MINIMUM_LIQUIDITY` lock and its three tests.
- [ ] Preserve the D36 Part B competing-`PoolKey` trust-assumption docblock.
- [ ] Report the before/after line count (`692 raw` today) — this is the number D35 exists for.
- [ ] Commit: `refactor: rebase the ssAMM hook on BaseCustomCurve`

---

### Task 2: `createCurrency` takes a mined hook

**Files:** `src/ViFiFactory.sol`; `test/Factory.t.sol`.

**Produces:** `CurrencyParams` gains `address ssammHook`. `ViFiFactory` drops its
`ssammHook` immutable and its `initializePool` call.

- [ ] **Verify the permission bits at the boundary.** The factory must reject a hook whose
      address does not encode the flags `BaseCustomCurve` requires. This replaces the trust the
      immutable singleton previously provided, and is the whole reason (i) is safe. Named error.
- [ ] `_openSsamm` builds the key with the supplied hook and calls `poolManager.initialize`;
      the hook self-binds via `_beforeInitialize`. Do NOT add a hook-deployment path to the
      factory — mining is off-chain by design (option (i)).
- [ ] `_ssammParityPriceX96` reads `wadScales()` off the hook and no longer needs a `PoolId`.
- [ ] Test that a hook already bound to another pool is refused (`AlreadyInitialized` bubbles).
- [ ] Test that a hook with wrong permission bits is refused, selector pinned.
- [ ] Commit: `feat: createCurrency takes a caller-mined hook`

---

### Task 3: Migrate the fixtures

**Files:** the 10 suites that mine or deploy a hook, and the 12 that call `createCurrency`.

Today each fixture mines ONE hook in `setUp` and reuses it for every currency. Now each currency
needs its own. Add a shared `_deployHookFor(uint256 a)` helper per fixture (or lift one into
`ForkFixture`), and call it per currency.

- [ ] **Measure the runtime cost and report it.** `setUp()` runs per test, so mining already
      happens ~235 times inside the current 19.09s CPU / 2.75s wall. The marginal cost is one
      extra mine per *additional* currency in a test. If the suite slows by more than ~2x, stop
      and report rather than pressing on — that is a finding, not a nuisance.
- [ ] `Factory.t.sol` has 41 `createCurrency` call sites and is the bulk of this task.
- [ ] Every suite green, full run, totals reported.
- [ ] Commit: `test: mine a hook per currency`

---

### Task 4: Record and recount

**Files:** `DESIGN-custody.md`, `DESIGN.md`.

- [ ] **Reverse D30 explicitly** with the reasoning: `BaseCustomAccounting` stores one
      `PoolKey`; capital efficiency is unaffected because no two ssAMM pools share a token; the
      cost is an off-chain mine per currency; the gain is fault isolation plus owned surface.
- [ ] Mark D35 landed with the measured line delta. Record that its original 370-vs-652
      evidence was **not like-for-like** — univifi's hook is single-pool because the base forces
      it, so part of our excess was multi-pool keying, a capability, not waste.
- [ ] Record the v4-core move to `d153b04` and that it is **post-`v4.0.0` and untagged**.
- [ ] **Note that D29a's build wall is gone** — `V4Router` now compiles; its pragma and
      value objections stand. Do not act on it; record it as open.
- [ ] Fix `DESIGN.md:4` — it still says milestone 2 is not started.
- [ ] Recount with `find src -name '*.sol'`, re-derive the ratio, do not preserve it.
- [ ] Commit: `docs: record the hook rebase`
