# VARQ on Uniswap v4 — genesis and swap target

> **Historical.** This is the build plan as executed for #214. It is kept as a record and is not
> being worked from. Its decisions land across the PRs that split #214 into a stack (parts 2 to 6).
> Where this plan and `DESIGN-varq-v4-surface.md` differ, the design document is the record. One
> known difference: D110 was amended on 2026-09-27, and swap exits now draw the idle shortfall
> from the AYC venue, where this plan says no swap path funds from the venue.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development
> (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking. Also REQUIRED: superpowers:test-driven-development.

**Goal:** Make USDC ↔ rwaFiat a two-hop v4 path an unmodified Universal Router can walk in one
unlock, and move every other PoolManager touch behind VifiKeeper, so MetaVifi never unlocks.

**Architecture:** Two lock openers (Universal Router, VifiKeeper). MetaVifi's `expansion` and
`contraction` become permissionless, lock-assuming functions that swap the vpAMM as the caller
and collect payment through `IVARQCallback`. A per-currency `VARQHook` exposes them as a fee-0,
liquidity-free v4 pool. `vpAMMHook` admits only MetaVifi to the vpAMM, which MetaVifi now owns
directly (no PositionManager). ssAMMHook stops unlocking and takes liquidity only from MetaVifi,
keyed to owners VifiKeeper names, with canon's τ two-step exit.

**Tech Stack:** Foundry, Solidity 0.8.30, Uniswap v4 (v4-core, v4-periphery @ `363226d`),
OpenZeppelin uniswap-hooks (`BaseHook`, `BaseCustomCurve`), OZ AccessManager, Base mainnet fork.

**Spec:** [`DESIGN-varq-v4-surface.md`](DESIGN-varq-v4-surface.md), decisions D104–D119. Read it
first; every task cites the decision it implements.

**Stacking:** branch `feat/varq-v4-surface`, worktree `.claude/worktrees/varq-v4-surface`, based
on `origin/main` @ `f93f5a1`. The PR targets `main`. One PR, one commit per task, merge commit.

## Global Constraints

- **Size gate.** Every deployable stays under 24,576 B (`forge build --sizes`). Record MetaVifi's
  size before and after each task in the commit body. If MetaVifi breaches, move the body into a
  library (`VARQLib`, `AirlockLib`, `TerminationLib`, `OtcLib`) rather than trimming NatSpec.
- **Tests.** `RPC_BASE=https://mainnet.base.org RPC_BASE_SEPOLIA=https://sepolia.base.org forge test --isolate --threads 1`.
  `mainnet.base.org` drops connections: a suite whose `setUp()` fails reports one failure and
  hides the rest, so re-run that suite alone (`--match-path test/X.t.sol`) before believing it.
- **Errors live in `src/MetaVifi.sol`** (or on the new contract that throws them), not a shared
  `Errors.sol`. Follow the file, not AGENTS.md §2.
- **Events have one admitted site**, `src/interfaces/IMetaVifi.sol`, enforced by
  `python3 tooling/check_event_surface.py`. New events go there; other contracts `emit IMetaVifi.X`.
- **Role matrix.** Every new or changed state-changing external must be registered in
  `test/GovernanceGates.t.sol` (mapped to a role, or in the deliberately ungated set).
- **Lock rule (D104).** No `PoolManager.unlock` and no `unlockCallback` outside `VifiKeeper`
  (tests excepted). No function may have an "InLock" twin. Grep-check at every task end:
  `grep -rn "unlock(" src | grep -v VifiKeeper` must be empty.
- **NatSpec** leads with what the function does and why, in plain prose, then canon refs. Keep the
  existing file's voice. No em-dashes in new prose.
- **Canon.** A formula that contradicts core-maths or the tech spec stops the task: report, do not
  edit code on its basis (workspace CLAUDE.md).
- **Commits.** Conventional Commits, allowed scopes `core`, `vfe`, `vpamm`, `ssamm`, `guarantor`,
  `governance`. Breaking changes carry `!`. Stage explicit paths; never `git add -A`. End each
  message with the session attribution line the harness supplies.
- **Fork facts** (verified on-chain at `Addresses.FORK_BLOCK` = 50753601, Base):
  UniversalRouter `0x6fF5693b99212Da76ad316178A184AB56D299b43`,
  V4Quoter `0x0d5e0f971ed27fbff6c2837bf31316121532048d`,
  Permit2 `0x000000000022D473030F116dDEE9F6B43aC78BA3`; both routers report
  `poolManager() == Addresses.POOL_MANAGER`.

## Review Focus

1. **The hook takes the swapper's input from the PoolManager before the router settles.** A
   v4 router settles input after the swap; `VARQHook` takes USDC (or FT) out of the PoolManager
   during `beforeSwap`. On Base the PoolManager holds far more USDC than any swap, but on a thin
   chain the take can fail. Expected: the e2e test proves the default Universal Router action
   order works on the fork, and a second test settles first (`SETTLE` before `SWAP_EXACT_IN`) so
   integrators on thin chains have a documented, tested order. (Task 8)
2. **Reentrancy through the pay-in callback.** A callback that re-enters `expansion` or
   `contraction` could satisfy the outer balance check with the inner call's funds. Expected: both
   carry `nonReentrant` (OZ `ReentrancyGuardTransient`), and a reentrant callback mock reverts.
   (Task 2)
3. **Short payment in the callback.** A caller that pays less than `amountOwed`, or pays in the
   wrong token, must revert `UnderPaid`, not leave the core short. (Task 2)
4. **Rival pools.** Anyone can initialize a pool naming `VARQHook` or `vpAMMHook` with other
   tokens. Expected: `VARQHook` binds one key once and refuses any other; `vpAMMHook` refuses
   every swap and add from anyone but MetaVifi on any key, so a rival pool naming it is inert.
   (Tasks 3, 4)
5. **Quoting.** A quoter simulates the same `beforeSwap` path. Expected: the V4Quoter's exact-in
   quote for both directions equals the executed output to the wei, and exact-out quotes revert
   `NotImplemented`. (Task 8)

---

### Task 0: Baseline

**Files:** none.

- [ ] **Step 1: Build and record sizes**

Run: `forge build --sizes 2>&1 | grep -E "MetaVifi|ViFiFactory|ssAMMHook|ViFiRouter|Lib"`
Record each size in the Task 1 commit body.

- [ ] **Step 2: Run the suite and record the baseline**

Run: `RPC_BASE=https://mainnet.base.org RPC_BASE_SEPOLIA=https://sepolia.base.org forge test --isolate --threads 1 2>&1 | tail -5`
Expected: all pass except known Sepolia RPC flakes. Record "N passed, M suites" in the Task 1
commit body. Re-run any suite whose `setUp()` failed alone.

---

### Task 1: VifiKeeper, and every depth change inside its lock (D104, D109, D112, D113, D114)

MetaVifi owns the vpAMM position directly and never unlocks. VifiKeeper opens the lock for
genesis, depth and termination and holds the only `unlockCallback`.

**Files:**
- Create: `src/VifiKeeper.sol`
- Modify: `src/VifiGovernance.sol` (add `KEEPER_ROLE`, `bindKeeper`, remap selectors)
- Modify: `src/MetaVifi.sol` (drop `positionManager` immutable and constructor arg, drop
  `Currency.tokenId`, drop `notMidLock`/`_notMidLock`/`V4_LOCK_SLOT`/`ReadUnderLock`, re-gate
  `declareTermination` and `enforceTermination`)
- Modify: `src/lib/AirlockLib.sol` (`mintvpAMM`, `pushvpAMM`, `_pullvpAMM` on
  `PoolManager.modifyLiquidity`)
- Modify: `src/lib/CoreLib.sol` (`positionAmounts`, `reserves`, `residualDepth` drop the
  PositionManager argument; owner `address(this)`, salt `0`)
- Modify: `src/lib/TerminationLib.sol` (drop the PositionManager argument)
- Modify: `src/interfaces/IMetaVifi.sol` (add `TerminationDeclared`)
- Modify: `script/helpers/Deploy.sol` (`metaVifi` drops PositionManager; add `keeper`, `bindKeeper`)
- Modify: `test/ForkFixture.sol` (`_deployGovernedCore`/`_deployGovernedHarness` drop
  PositionManager; add `_deployKeeper`), `test/MetaVifiHarness.sol`, and every test that calls
  `createCurrency`, `addDepth`, `removeDepth`, `realizeForLoss`, `declareTermination` or
  `enforceTermination` (list: `grep -rln "createCurrency(\|addDepth(\|removeDepth(\|realizeForLoss(\|declareTermination(\|enforceTermination(" test`)
- Create: `test/VifiKeeper.t.sol`

**Interfaces:**
- Produces:
  - `contract VifiKeeper is IUnlockCallback` with
    `constructor(address _governance, IPoolManager _poolManager, MetaVifi _metaVifi, ViFiFactory _factory)`;
    `createCurrency(ViFiFactory.CurrencyParams calldata p) returns (bytes32 id)` (Curator);
    `addDepth(bytes32 id, uint256 usdcFromHub) returns (uint256 rPooled, uint256 fPooled)` (Allocator);
    `removeDepth(bytes32 id, uint256 rOut) returns (uint256 rExercised, uint256 usdcToHub)` (Allocator);
    `realizeForLoss() returns (uint256 realized, uint256 unmet)` (anyone);
    `declareTermination(bytes32 id) returns (uint256 vaultTake)` (Curator);
    `enforceTermination(bytes32 id) returns (MetaVifi.ThetaOutcome outcome, uint256 vaultTake)` (anyone).
    Each entry opens exactly one lock and makes exactly one core or factory call inside it.
  - `VifiGovernance.KEEPER_ROLE == 5`; `bindKeeper(address keeper)` (Admin, once): grants
    `KEEPER_ROLE` to `keeper` and binds keeper selectors.
  - `IMetaVifi.TerminationDeclared(bytes32 indexed id, address indexed curator)`.
  - Role table after this task:

    | Target.selector | Role |
    |---|---|
    | `ViFiFactory.createCurrency` | `KEEPER_ROLE` (was Curator) |
    | `MetaVifi.addDepth`, `removeDepth` | `KEEPER_ROLE` (was Allocator) |
    | `MetaVifi.declareTermination`, `enforceTermination` | `KEEPER_ROLE` |
    | `VifiKeeper.createCurrency` | `CURATOR_ROLE` |
    | `VifiKeeper.addDepth`, `removeDepth` | `ALLOCATOR_ROLE` |
    | `VifiKeeper.realizeForLoss`, `enforceTermination` | ungated |
    | `VifiKeeper.declareTermination` | ungated in AccessManager; checks `isCurator(msg.sender)` itself |
    | `MetaVifi.realizeForLoss` | ungated (needs someone's lock) |

- [ ] **Step 1: Write the failing keeper tests** in `test/VifiKeeper.t.sol` (extends `ForkFixture`):

```solidity
function test_createCurrency_opensOneLockAndMintsThePositionAsTheCore() public {
    bytes32 id = keeper.createCurrency(_params("NGN"));
    MetaVifi.Currency memory c = core.currency(id);
    (uint128 liq,,) = IPoolManager(Addresses.POOL_MANAGER).getPositionInfo(
        c.vpammKey.toId(), address(core), TickMath.minUsableTick(c.vpammKey.tickSpacing),
        TickMath.maxUsableTick(c.vpammKey.tickSpacing), bytes32(0)
    );
    assertGt(liq, 0, "MetaVifi owns the vpAMM position");
}

function test_createCurrency_refusesANonCurator() public {
    vm.prank(makeAddr("stranger"));
    vm.expectRevert(abi.encodeWithSelector(VifiKeeper.NotAuthorized.selector, makeAddr("stranger"), VifiKeeper.createCurrency.selector));
    keeper.createCurrency(_params("NGN"));
}

function test_coreDepthRefusesAnyoneButTheKeeper() public {
    bytes32 id = keeper.createCurrency(_params("NGN"));
    vm.expectRevert(abi.encodeWithSelector(MetaVifi.NotAuthorized.selector, address(this), MetaVifi.addDepth.selector));
    core.addDepth(id, 1e6); // this test holds Allocator but not KEEPER_ROLE
}

function test_addDepth_throughTheKeeperMovesHubIntoThePosition() public { /* push hub, keeper.addDepth, assert liquidity rose and H_U fell by usdcFromHub */ }

function test_unlockCallback_refusesAnyoneButThePoolManager() public {
    vm.expectRevert(VifiKeeper.NotPoolManager.selector);
    keeper.unlockCallback(abi.encode(uint8(0), bytes("")));
}

function test_enforceTermination_cannotRunInsideAnotherLock() public {
    // An outsider that already holds a lock calls keeper.enforceTermination; PoolManager.unlock
    // reverts AlreadyUnlocked, so the θ read can never follow a swap in the same lock (D114, #189).
    bytes32 id = keeper.createCurrency(_params("NGN"));
    LockHolder holder = new LockHolder(IPoolManager(Addresses.POOL_MANAGER));
    vm.expectRevert(); // AlreadyUnlocked, bubbled through the holder's callback
    holder.run(address(keeper), abi.encodeCall(VifiKeeper.enforceTermination, (id)));
}

function test_declareTermination_namesTheCurator() public {
    bytes32 id = keeper.createCurrency(_params("NGN"));
    core.cosignTermination(id); // this test holds Guardian
    vm.expectEmit(address(keeper));
    emit IMetaVifi.TerminationDeclared(id, address(this));
    keeper.declareTermination(id);
    assertTrue(core.currency(id).terminated);
}
```

`LockHolder` goes in `test/LockHolder.sol`: a contract implementing `IUnlockCallback` whose
`run(target, data)` unlocks and, in the callback, calls `target` with `data` and bubbles any revert.

- [ ] **Step 2: Run to verify they fail**

Run: `RPC_BASE=https://mainnet.base.org forge test --isolate --threads 1 --match-path test/VifiKeeper.t.sol`
Expected: compile failure (`VifiKeeper` does not exist).

- [ ] **Step 3: Implement `VifiKeeper`**

```solidity
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IVifiGovernance} from "src/interfaces/IVifiGovernance.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";

/// @notice The one contract that opens PoolManager locks for ViFi's non-swap work: genesis,
/// depth, realization and termination. Each entry opens one lock and makes one call inside it,
/// so MetaVifi and the hooks never unlock (D104). Swaps are opened by the Universal Router.
contract VifiKeeper is IUnlockCallback {
    enum Op {
        CreateCurrency,
        AddDepth,
        RemoveDepth,
        RealizeForLoss,
        DeclareTermination,
        EnforceTermination
    }

    error NotPoolManager();
    error NotAuthorized(address caller, bytes4 selector);
    error NotCurator(address caller);

    IPoolManager public immutable poolManager;
    MetaVifi public immutable metaVifi;
    ViFiFactory public immutable factory;
    address internal immutable i_governance;

    constructor(address _governance, IPoolManager _poolManager, MetaVifi _metaVifi, ViFiFactory _factory) {
        i_governance = _governance;
        poolManager = _poolManager;
        metaVifi = _metaVifi;
        factory = _factory;
    }

    modifier onlyGovernance() {
        _onlyGovernance();
        _;
    }

    function createCurrency(ViFiFactory.CurrencyParams calldata p) external onlyGovernance returns (bytes32 id) {
        id = abi.decode(_run(Op.CreateCurrency, abi.encode(p)), (bytes32));
    }

    function addDepth(bytes32 id, uint256 usdcFromHub)
        external
        onlyGovernance
        returns (uint256 rPooled, uint256 fPooled)
    {
        (rPooled, fPooled) = abi.decode(_run(Op.AddDepth, abi.encode(id, usdcFromHub)), (uint256, uint256));
    }

    function removeDepth(bytes32 id, uint256 rOut)
        external
        onlyGovernance
        returns (uint256 rExercised, uint256 usdcToHub)
    {
        (rExercised, usdcToHub) = abi.decode(_run(Op.RemoveDepth, abi.encode(id, rOut)), (uint256, uint256));
    }

    function realizeForLoss() external returns (uint256 realized, uint256 unmet) {
        (realized, unmet) = abi.decode(_run(Op.RealizeForLoss, ""), (uint256, uint256));
    }

    function declareTermination(bytes32 id) external returns (uint256 vaultTake) {
        if (!IVifiGovernance(i_governance).isCurator(msg.sender)) revert NotCurator(msg.sender);
        emit IMetaVifi.TerminationDeclared(id, msg.sender);
        vaultTake = abi.decode(_run(Op.DeclareTermination, abi.encode(id)), (uint256));
    }

    function enforceTermination(bytes32 id) external returns (MetaVifi.ThetaOutcome outcome, uint256 vaultTake) {
        (outcome, vaultTake) =
            abi.decode(_run(Op.EnforceTermination, abi.encode(id)), (MetaVifi.ThetaOutcome, uint256));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        (Op op, bytes memory args) = abi.decode(data, (Op, bytes));
        if (op == Op.CreateCurrency) {
            return abi.encode(factory.createCurrency(abi.decode(args, (ViFiFactory.CurrencyParams))));
        }
        if (op == Op.AddDepth) {
            (bytes32 id, uint256 usdcFromHub) = abi.decode(args, (bytes32, uint256));
            (uint256 r, uint256 f) = metaVifi.addDepth(id, usdcFromHub);
            return abi.encode(r, f);
        }
        if (op == Op.RemoveDepth) {
            (bytes32 id, uint256 rOut) = abi.decode(args, (bytes32, uint256));
            (uint256 r, uint256 u) = metaVifi.removeDepth(id, rOut);
            return abi.encode(r, u);
        }
        if (op == Op.RealizeForLoss) {
            (uint256 realized, uint256 unmet) = metaVifi.realizeForLoss();
            return abi.encode(realized, unmet);
        }
        if (op == Op.DeclareTermination) return abi.encode(metaVifi.declareTermination(abi.decode(args, (bytes32))));
        (MetaVifi.ThetaOutcome outcome, uint256 vaultTake) = metaVifi.enforceTermination(abi.decode(args, (bytes32)));
        return abi.encode(outcome, vaultTake);
    }

    function _run(Op op, bytes memory args) internal returns (bytes memory) {
        return poolManager.unlock(abi.encode(op, args));
    }

    function _onlyGovernance() internal view {
        (bool immediate,) = IAccessManager(i_governance).canCall(msg.sender, address(this), msg.sig);
        if (!immediate) revert NotAuthorized(msg.sender, msg.sig);
    }
}
```

Adjust return types to the core's actual signatures (`addDepth`, `removeDepth`, `realizeForLoss`
on main); read them first. Add the figlet banner and section banners per AGENTS.md §4.

- [ ] **Step 4: Move the position into the PoolManager**

In `AirlockLib`, replace every `positionManager.modifyLiquidities(...)` with a direct call made
from the core's context (these are external library functions, so `address(this)` is MetaVifi):

```solidity
function _modify(IPoolManager poolManager, PoolKey memory key, int256 liquidityDelta)
    private
    returns (BalanceDelta delta)
{
    (int24 lower, int24 upper) = CoreLib.fullRange(key.tickSpacing);
    // The factory refuses a nonzero vpAMM fee, so feesAccrued is always zero and callerDelta is principal.
    (delta,) = poolManager.modifyLiquidity(
        key, ModifyLiquidityParams({tickLower: lower, tickUpper: upper, liquidityDelta: liquidityDelta, salt: bytes32(0)}), ""
    );
}

function _pay(IPoolManager poolManager, V4Currency leg, uint256 amount) private {
    if (amount == 0) return;
    poolManager.sync(leg);
    IERC20(V4Currency.unwrap(leg)).safeTransfer(address(poolManager), amount);
    poolManager.settle();
}
```

`mintvpAMM` and `pushvpAMM` call `_modify(+liq)`, then `_pay` each leg by `-delta.amountN()`.
`mintvpAMM` returns `(uint128 liq, uint256 paid0, uint256 paid1)` (no tokenId). `_pullvpAMM` calls
`_modify(-liq)` and `poolManager.take(leg, address(this), delta.amountN())` for each leg. Keep
the existing liquidity sizing (`getLiquidityForAmounts`, `SqrtPriceMath`) unchanged. Drop the
`Actions`/`IPositionManager` imports.

`CoreLib.positionAmounts` reads
`poolManager.getPositionInfo(pid, address(this), lower, upper, bytes32(0))`. Remove the
`IPositionManager` parameter from `positionAmounts`, `reserves`, `residualDepth`, and from
`TerminationLib.terminate` and every caller.

In MetaVifi: remove `IPositionManager internal immutable positionManager`, the constructor
parameter `positionManager_`, the `Currency.tokenId` field and `c.tokenId = tokenId` in
`registerCurrency`. Update `ViFiFactory.createCurrency`'s struct literal (drop `tokenId`).

- [ ] **Step 5: Re-gate the termination doors**

`declareTermination`: replace `onlyCuratorWithGuardianCosign(id)` with `onlyGovernance` plus the
cosign check it already performs (`cosignedAtOf[id] != 0`, same error). Delete
`_onlyCuratorWithGuardianCosign` if nothing else reads it.
`enforceTermination`: replace `notMidLock` with `onlyGovernance`. Delete `notMidLock`,
`_notMidLock`, `V4_LOCK_SLOT` and `ReadUnderLock`. Update their NatSpec to cite D113/D114.
Move `Termination.t.sol`'s #189 tests (`ReadUnderLock`) to assert the new guarantee: the keeper's
unlock reverts inside another lock (Step 1's `test_enforceTermination_cannotRunInsideAnotherLock`).

- [ ] **Step 6: Governance wiring**

In `VifiGovernance`: `uint64 public constant KEEPER_ROLE = 5;`. In `bindMetaVifi`, move
`addDepth`/`removeDepth` from the Allocator array to a new keeper array with `declareTermination`
and `enforceTermination`, bound to `KEEPER_ROLE`. In `bindFactory`, bind `createCurrency` to
`KEEPER_ROLE`. Add:

```solidity
bool public keeperBound;

function bindKeeper(address keeper) external onlyAuthorized {
    if (keeperBound) revert AlreadyBound();
    if (keeper.code.length == 0) revert TargetHasNoCode(keeper);
    keeperBound = true;
    _grantRole(KEEPER_ROLE, keeper, 0, 0);
    bytes4[] memory curatorSelectors = new bytes4[](1);
    curatorSelectors[0] = VifiKeeper.createCurrency.selector;
    _bind(keeper, curatorSelectors, CURATOR_ROLE);
    bytes4[] memory allocatorSelectors = new bytes4[](2);
    allocatorSelectors[0] = VifiKeeper.addDepth.selector;
    allocatorSelectors[1] = VifiKeeper.removeDepth.selector;
    _bind(keeper, allocatorSelectors, ALLOCATOR_ROLE);
}
```

`KEEPER_ROLE`'s admin stays `ADMIN_ROLE` (AccessManager's default). Check `VifiGovernance`
imports `VifiKeeper` without a cycle (VifiKeeper imports only `IVifiGovernance`).

- [ ] **Step 7: Fixture and ports**

`ForkFixture`: drop `Addresses.POSITION_MANAGER` from both core constructors; add

```solidity
VifiKeeper internal keeper;

function _deployKeeper(MetaVifi core, ViFiFactory factory) internal returns (VifiKeeper k) {
    k = new VifiKeeper(address(governance), IPoolManager(Addresses.POOL_MANAGER), core, factory);
    governance.bindKeeper(address(k));
    keeper = k;
}
```

Port every listed test: `factory.createCurrency(p)` → `keeper.createCurrency(p)`;
`core.addDepth`/`removeDepth` → `keeper.addDepth`/`removeDepth`; `core.realizeForLoss()` →
`keeper.realizeForLoss()`; `core.declareTermination` → `keeper.declareTermination`;
`core.enforceTermination` → `keeper.enforceTermination`. Where a test prank-calls the core as
the Allocator, prank the keeper call instead. Update `test/GovernanceGates.t.sol`'s matrix to the
role table above. `PositionFees.t.sol` asserts position reads: re-point them at
`(address(core), salt 0)`.

- [ ] **Step 8: Run the whole suite**

Run the Global Constraints test command. Expected: baseline count plus the new keeper tests, all
passing. Then `grep -rn "unlock(\|IPositionManager\|POSITION_MANAGER" src` shows only
`VifiKeeper.sol` (and `Addresses.sol` constants, which stay for scripts).

- [ ] **Step 9: Commit**

```bash
git add src/VifiKeeper.sol src/VifiGovernance.sol src/MetaVifi.sol src/ViFiFactory.sol src/lib/AirlockLib.sol src/lib/CoreLib.sol src/lib/TerminationLib.sol src/interfaces/IMetaVifi.sol script/helpers/Deploy.sol test/
git commit -m "feat(core)!: open every depth lock from VifiKeeper, and hold the vpAMM position directly"
```

---

### Task 2: Permissionless swap core, paid through a callback (D105, D106, D110, D111, D119)

**Files:**
- Create: `src/interfaces/IVARQCallback.sol`, `src/lib/VARQLib.sol`, `src/lib/VARQMath.sol`
- Modify: `src/MetaVifi.sol` (`expansion`, `contraction`, `_mint`; remove `onlyRouter`, `router`,
  `setRouter`, `IRouterSwap`, `IRouterSwapExactOut`, their errors; add `nonReentrant`)
- Modify: `src/lib/OtcLib.sol` (stop moving tokens; return `filled`)
- Modify: `src/VifiGovernance.sol` (drop `setRouter` from the Admin selectors)
- Delete: `src/ViFiRouter.sol`, `test/Router.t.sol`, `script/01_Router.s.sol` (script replaced in
  Task 7)
- Create: `test/TestSwapper.sol` (test-only), `test/VARQ.t.sol`
- Modify: every test using `ViFiRouter` or calling `expansion`/`contraction` directly (`Route`,
  `Expansion`, `Contraction`, `Mint`, `Pause`, `PositionFees`, `Lambda`, `Fees`, `FeeParity`,
  `Realization`, `Termination`, `Otc`, `AddCurrency`)

**Interfaces:**
- Consumes: Task 1's keeper and fixture.
- Produces:

```solidity
interface IVARQCallback {
    /// Called on msg.sender by MetaVifi.expansion/contraction. Must transfer `amountOwed` of
    /// `token` to MetaVifi before returning.
    function varqCallback(bytes32 id, address token, uint256 amountOwed, bytes calldata data) external;
}

// MetaVifi
function expansion(bytes32 id, int256 amountSpecified, address recipient, bytes calldata data)
    external returns (uint256 usdcIn, uint256 ftOut);
function contraction(bytes32 id, int256 amountSpecified, address recipient, bytes calldata data)
    external returns (uint256 ftIn, uint256 usdcOut);
error UnderPaid(address token, uint256 received, uint256 owed);
error InsufficientIdle(uint256 idle, uint256 owed);
error ZeroAmount();

// VARQMath
error NotImplemented();
function usdcInForFtOut(uint256 ftOut) internal pure returns (uint256);   // reverts NotImplemented
function ftInForUsdcOut(uint256 usdcOut) internal pure returns (uint256); // reverts NotImplemented

// VARQLib (external library, runs in MetaVifi's context)
function swapRForF(IPoolManager poolManager, MetaVifi.Currency storage c, uint256 rIn) external returns (uint256 fOut);
function swapFForRExactOut(IPoolManager poolManager, MetaVifi.Currency storage c, uint256 rOut, uint256 maxFIn) external returns (uint256 fIn);

// OtcLib
function tryForward(..., bytes32 ccy, uint256 usdIn) external returns (uint256 filled, uint256 ftOut);
function tryReverse(..., bytes32 ccy, uint256 fiatIn) external returns (uint256 filled, uint256 usdcOut);
```

- [ ] **Step 1: Write the failing tests** in `test/VARQ.t.sol`. `CallbackCaller` (in the same
file) unlocks, calls the core inside its lock, and pays in `varqCallback` by plain
`IERC20.transfer`; variants pay short, pay the wrong token, or re-enter.

```solidity
function test_expansion_exactInPaysThroughTheCallbackAndDeliversFt() public {
    uint256 ftOut = caller.expand(id, -int256(1_000e6), alice);
    assertEq(IERC20(address(core.currency(id).ft)).balanceOf(alice), ftOut);
    assertEq(IERC20(Addresses.USDC).balanceOf(address(caller)), 0, "the callback paid all of it");
}

function test_expansion_outsideALockReverts() public {
    vm.expectRevert(IPoolManager.ManagerLocked.selector);
    core.expansion(id, -int256(1_000e6), alice, "");
}

function test_expansion_shortPaymentReverts() public {
    shortCaller.setShortBy(1);
    vm.expectRevert(); // UnderPaid(USDC, 1_000e6 - 1, 1_000e6), bubbled through the unlock
    shortCaller.expand(id, -int256(1_000e6), alice);
}

function test_expansion_reentrantCallbackReverts() public {
    vm.expectRevert(); // ReentrancyGuardReentrantCall
    reentrantCaller.expand(id, -int256(1_000e6), alice);
}

function test_expansion_exactOutIsNotImplemented() public {
    vm.expectRevert(); // VARQMath.NotImplemented
    caller.expand(id, int256(1e18), alice);
}

function test_contraction_leftoverFtSweepsToZF() public {
    uint256 ftIn = _expandFor(alice, 1_000e6);
    uint256 zFBefore = core.currency(id).zF;
    (uint256 usdcOut) = caller.contract_(id, -int256(ftIn), alice);
    MetaVifi.Currency memory c = core.currency(id);
    assertGe(c.zF, zFBefore, "dust stays in the parked book, never refunded");
    assertEq(IERC20(address(c.ft)).balanceOf(alice), 0, "no FT refund to the recipient");
    assertGt(usdcOut, 0);
}

function test_contraction_paysFromIdleOnlyAndRevertsWhenShort() public {
    // Deploy all idle USDC to the venue, then a contraction must revert InsufficientIdle
    // instead of withdrawing from the venue mid-swap (D110).
}

function test_otcPartialFill_sendsTheRemainderThroughExpansion() public {
    // Set an OTC premium so tryForward fills only part; assert one FT output equal to the OTC
    // fill plus the expansion of (usdcIn - filled), and no USDC returned to the caller (D119).
}

function test_rtNeverLeavesTheCoreOrThePool() public {
    caller.expand(id, -int256(1_000e6), alice);
    MetaVifi.Currency memory c = core.currency(id);
    assertEq(c.rt.totalSupply(), c.rt.balanceOf(Addresses.POOL_MANAGER) + c.rt.balanceOf(address(core)));
}
```

- [ ] **Step 2: Run to verify they fail** (compile failure on the new signature).

- [ ] **Step 3: Implement `VARQLib`**

```solidity
library VARQLib {
    using SafeERC20 for IERC20;

    error IncompleteFill(uint256 filled, uint256 requested);
    error MaxFInExceeded(uint256 fIn, uint256 maxFIn);

    /// Exact-in R for F on the vpAMM, as MetaVifi, inside the caller's lock. Pays the R it just
    /// minted into the PoolManager and takes the F back to the core, so its own balances net to
    /// zero before it returns.
    function swapRForF(IPoolManager poolManager, MetaVifi.Currency storage c, uint256 rIn)
        external
        returns (uint256 fOut)
    {
        bool zeroForOne = !c.ftIsCurrency0;
        BalanceDelta d = poolManager.swap(
            c.vpammKey,
            SwapParams({zeroForOne: zeroForOne, amountSpecified: -int256(rIn), sqrtPriceLimitX96: _limit(zeroForOne)}),
            ""
        );
        (int128 rLeg, int128 fLeg) = zeroForOne ? (d.amount0(), d.amount1()) : (d.amount1(), d.amount0());
        if (uint256(uint128(-rLeg)) != rIn) revert IncompleteFill(uint256(uint128(-rLeg)), rIn);
        fOut = uint256(uint128(fLeg));
        _pay(poolManager, address(c.rt), rIn);
        poolManager.take(V4Currency.wrap(address(c.ft)), address(this), fOut);
    }

    /// Exact-out: buys exactly rOut of R with at most maxFIn of F.
    function swapFForRExactOut(IPoolManager poolManager, MetaVifi.Currency storage c, uint256 rOut, uint256 maxFIn)
        external
        returns (uint256 fIn)
    {
        bool zeroForOne = c.ftIsCurrency0;
        BalanceDelta d = poolManager.swap(
            c.vpammKey,
            SwapParams({zeroForOne: zeroForOne, amountSpecified: int256(rOut), sqrtPriceLimitX96: _limit(zeroForOne)}),
            ""
        );
        (int128 fLeg, int128 rLeg) = zeroForOne ? (d.amount0(), d.amount1()) : (d.amount1(), d.amount0());
        if (uint256(uint128(rLeg)) != rOut) revert IncompleteFill(uint256(uint128(rLeg)), rOut);
        fIn = uint256(uint128(-fLeg));
        if (fIn > maxFIn) revert MaxFInExceeded(fIn, maxFIn);
        _pay(poolManager, address(c.ft), fIn);
        poolManager.take(V4Currency.wrap(address(c.rt)), address(this), rOut);
    }

    function _pay(IPoolManager poolManager, address token, uint256 amount) private {
        poolManager.sync(V4Currency.wrap(token));
        IERC20(token).safeTransfer(address(poolManager), amount);
        poolManager.settle();
    }

    function _limit(bool zeroForOne) private pure returns (uint160) {
        return zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
    }
}
```

Carry over `ViFiRouter`'s NatSpec on why the fill is asserted (`Pool.swap` books short fills at
the price limit) and why the price limit is not slippage control.

- [ ] **Step 4: Rewrite `expansion` and `contraction`**

`MetaVifi` inherits OZ `ReentrancyGuardTransient` (`@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol`).

```solidity
function expansion(bytes32 id, int256 amountSpecified, address recipient, bytes calldata data)
    external
    nonReentrant
    notTerminated(id)
    whenNotPaused(id)
    returns (uint256 usdcIn, uint256 ftOut)
{
    if (amountSpecified == 0) revert ZeroAmount();
    if (amountSpecified > 0) VARQMath.usdcInForFtOut(uint256(amountSpecified)); // reverts NotImplemented (D106)
    usdcIn = uint256(-amountSpecified);
    uint256 rest = usdcIn;
    {
        (uint256 filled, uint256 otcFt) = OtcLib.tryForward(otcOf, rentPerShare, currencies, id, usdcIn);
        rest -= filled; // D119: the remainder goes through expansion, never back to the caller
        ftOut = otcFt;
    }
    Currency storage c = _currency(id);
    if (rest > 0) {
        (uint256 mintedF, uint256 mintedR,) = _mint(id, rest);
        uint256 swapF = VARQLib.swapRForF(poolManager, c, mintedR);
        c.zR -= mintedR;
        c.zF += swapF;
        uint256 out = mintedF + swapF;
        c.zF -= out;
        ftOut += out;
    }
    _collect(usdc, id, usdcIn, data);
    IERC20(address(c.ft)).safeTransfer(recipient, ftOut);
    _assertRLocation(c);
}
```

`_mint` stops pulling USDC (`usdc.safeTransferFrom(msg.sender, ...)` is removed; `_collect` pays
it in). `_collect`:

```solidity
function _collect(IERC20 token, bytes32 id, uint256 owed, bytes calldata data) internal {
    uint256 before = token.balanceOf(address(this));
    IVARQCallback(msg.sender).varqCallback(id, address(token), owed, data);
    uint256 received = token.balanceOf(address(this)) - before;
    if (received < owed) revert UnderPaid(address(token), received, owed);
}
```

`contraction`: `ftIn = uint256(-amountSpecified)`; OTC reverse first (`filled`, `otcUsdc`); the
remainder `ftIn - filled` runs today's body with these changes: `_collect(ft, id, ftIn, data)`
replaces `safeTransferFrom(msg.sender, ...)` and runs before the vpAMM swap (the core needs the F
to pay the PoolManager); `VARQLib.swapFForRExactOut(poolManager, c, optR, rest)` replaces the
router call; `refund` becomes `c.zF += dust` with no transfer (D111); the payout is
`_payIdle(recipient, usdcOut + otcUsdc)`:

```solidity
function _payIdle(address recipient, uint256 amount) internal {
    uint256 idle = usdc.balanceOf(address(this));
    if (idle < amount) revert InsufficientIdle(idle, amount);
    usdc.safeTransfer(recipient, amount);
}
```

No `_fund` in either swap path (D110). `_fund` stays for `drawFloat`, `claimFiat`, `claimRent`.

- [ ] **Step 5: `OtcLib` stops moving tokens**

`tryForward` and `tryReverse` keep their pricing, caps, fee split and floor checks, but drop
`safeTransferFrom`, the refund transfer and the output transfer, and return `(filled, out)`. Move
`_assertFiatLocation` out: the forward leg's FT leaves at the core's single output transfer, so
assert the FT location in `expansion` after that transfer (supply unchanged by OTC; held balance
fell by exactly `otcFt` plus the minted-and-delivered expansion share). If that assertion cannot
be expressed cleanly at the core, keep a narrower one in OtcLib (supply unchanged) and record why.
`OtcFilled` keeps its fields; `msg.sender` there is now the caller (the hook in Task 3).

- [ ] **Step 6: `TestSwapper`** (`test/TestSwapper.sol`, test-only) keeps `ViFiRouter`'s
external signatures so the port is a type swap:
`usdcToFiat(bytes32 id, uint256 usdcIn, uint256 minFiatOut, address to) returns (uint256)` and
`fiatToUsdc(bytes32 id, uint256 fiatIn, uint256 minUsdcOut, address to) returns (uint256)`. It
pulls the input from the caller, unlocks, calls `core.expansion`/`contraction` inside its lock
(paying in `varqCallback` by transfer), then swaps the ssAMM hop with `poolManager.swap`,
settling and taking with the same sign-driven `_settle`/`_take` `ViFiRouter` used. In Task 3 its
hop one becomes a `poolManager.swap` on the VARQ pool.

- [ ] **Step 7: Delete the router and port the tests.** Delete `src/ViFiRouter.sol`,
`test/Router.t.sol`. Replace `ViFiRouter` with `TestSwapper` in every listed test. Tests that
called `core.expansion(id, usdcIn, to)` pranked as the router now go through `CallbackCaller`.
Tests asserting `Δ^ref_F` refunds assert the Z_F sweep instead. Tests asserting OTC refunds
assert the composite fill instead. Tests asserting `_fund` inside contraction assert
`InsufficientIdle`. Remove `setRouter` from `GovernanceGates.t.sol` and `VifiGovernance`.

- [ ] **Step 8: Run the whole suite and the size gate.** Expected: all green; MetaVifi under
24,576 B (removing the router plumbing should free more than `_collect`/`_payIdle` cost).

- [ ] **Step 9: Commit**

```bash
git add src/ test/ script/
git rm src/ViFiRouter.sol test/Router.t.sol script/01_Router.s.sol
git commit -m "feat(core)!: permissionless expansion and contraction, paid through a callback inside the caller's lock"
```

---

### Task 3: VARQHook and the VARQ pool at genesis (D107)

**Files:**
- Create: `src/VARQHook.sol`, `test/VARQHook.t.sol`
- Modify: `src/ViFiFactory.sol` (`CurrencyParams.varqHook`, `_openVARQ`, permission-bit check),
  `src/MetaVifi.sol` (`Currency.varqKey` appended last; `registerCurrency` checks it like
  `ssammKey`), `script/helpers/Deploy.sol` (`mineVARQHook`, `varqHook`), `test/ForkFixture.sol`
  (`_deployVARQHookFor`), `test/TestSwapper.sol` (hop one via the pool)

**Interfaces:**
- Consumes: Task 2's `expansion`/`contraction`/`IVARQCallback`.
- Produces: `contract VARQHook is BaseHook, IVARQCallback` with
  `constructor(IPoolManager _poolManager, MetaVifi _metaVifi, IERC20 _usdc)`, `poolKey()`,
  `currencyId()`. Permissions: `beforeInitialize`, `beforeAddLiquidity`, `beforeSwap`,
  `beforeSwapReturnDelta`. `ViFiFactory.VARQ_HOOK_FLAGS` = those four bits.

- [ ] **Step 1: Failing tests** (`test/VARQHook.t.sol`):

```solidity
function test_swap_usdcForFtExactInThroughThePool() public {
    // TestSwapper swaps varqKey exact-in; FT delivered equals core.expansion's quote for the same
    // input taken in a snapshot; the hook ends with zero USDC and FT balances.
}
function test_swap_ftForUsdcExactInThroughThePool() public {}
function test_addLiquidity_reverts() public {
    // modifyLiquidity on varqKey from a LockHolder reverts (hook's LiquidityNotAllowed, wrapped).
}
function test_initialize_bindsOnceAndRefusesARivalKey() public {
    // A second initialize naming the same hook reverts AlreadyInitialized.
}
function test_initialize_refusesAKeyWithoutUsdcOrWithAFee() public {}
function test_varqCallback_refusesAnyoneButTheCore() public {}
function test_swap_exactOutRevertsNotImplemented() public {}
```

- [ ] **Step 2: Run to verify they fail.**

- [ ] **Step 3: Implement `VARQHook`**

```solidity
contract VARQHook is BaseHook, IVARQCallback {
    using SafeERC20 for IERC20;

    error NotCore();
    error AlreadyInitialized();
    error LiquidityNotAllowed();
    error KeyNotVARQ();

    MetaVifi internal immutable i_metaVifi;
    IERC20 internal immutable i_usdc;
    PoolKey internal boundKey;
    bytes32 public currencyId;

    constructor(IPoolManager _poolManager, MetaVifi _metaVifi, IERC20 _usdc) BaseHook(_poolManager) {
        i_metaVifi = _metaVifi;
        i_usdc = _usdc;
    }

    function getHookPermissions() public pure override returns (Hooks.Permissions memory p) {
        p.beforeInitialize = true;
        p.beforeAddLiquidity = true;
        p.beforeSwap = true;
        p.beforeSwapReturnDelta = true;
    }

    /// The factory binds the pool once, at genesis. The id is read from the core's registry by
    /// FT address after registration, so it is written in `bind`, not here.
    function _beforeInitialize(address, PoolKey calldata key, uint160) internal override returns (bytes4) {
        if (address(boundKey.hooks) != address(0)) revert AlreadyInitialized();
        if (key.fee != 0) revert KeyNotVARQ();
        if (V4Currency.unwrap(key.currency0) != address(i_usdc) && V4Currency.unwrap(key.currency1) != address(i_usdc)) {
            revert KeyNotVARQ();
        }
        boundKey = key;
        return this.beforeInitialize.selector;
    }

    function _beforeAddLiquidity(address, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        internal
        pure
        override
        returns (bytes4)
    {
        revert LiquidityNotAllowed();
    }

    function _beforeSwap(address, PoolKey calldata key, SwapParams calldata params, bytes calldata)
        internal
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        (V4Currency input, V4Currency output) =
            params.zeroForOne ? (key.currency0, key.currency1) : (key.currency1, key.currency0);
        // USDC in is expansion, FT in is contraction. The core takes its input through
        // varqCallback below and delivers its output to this hook by transfer.
        (uint256 inAmount, uint256 outAmount) = V4Currency.unwrap(input) == address(i_usdc)
            ? i_metaVifi.expansion(currencyId, params.amountSpecified, address(this), "")
            : i_metaVifi.contraction(currencyId, params.amountSpecified, address(this), "");
        poolManager.sync(output);
        IERC20(V4Currency.unwrap(output)).safeTransfer(address(poolManager), outAmount);
        poolManager.settle();
        // Exact-in only until D106 lands, so the specified currency is the input. Same sign
        // convention as BaseCustomCurve._beforeSwap: the positive specified delta repays the
        // hook's take; the negative unspecified delta consumes its settle.
        BeforeSwapDelta delta = toBeforeSwapDelta(SafeCast.toInt128(inAmount), -SafeCast.toInt128(outAmount));
        return (this.beforeSwap.selector, delta, 0);
    }

    function varqCallback(bytes32, address token, uint256 amountOwed, bytes calldata) external {
        if (msg.sender != address(i_metaVifi)) revert NotCore();
        poolManager.take(V4Currency.wrap(token), address(i_metaVifi), amountOwed);
    }

    function poolKey() external view returns (PoolKey memory) {
        return boundKey;
    }
}
```

`currencyId` is set once by the factory
through `bind(bytes32 id)` (only-factory, once), mirroring `ssAMMHook.bindCurrency`; add that
function and its test.

- [ ] **Step 4: Factory and registry.** `CurrencyParams` gains `address varqHook`.
`createCurrency` checks its permission bits (`VARQ_HOOK_FLAGS`), opens
`PoolKey({currency0/1: sorted(USDC, ft), fee: 0, tickSpacing: 1, hooks: varqHook})` at a
1:1-by-value `sqrtPriceX96` (the price is cosmetic: the hook prices every swap), calls
`VARQHook.bind(id)`, and passes the key in the entry. `MetaVifi.Currency` gains `PoolKey varqKey`
as its last field; `registerCurrency` refuses an entry whose `varqKey` currencies are not
`{usdc, ft}`, whose fee is not 0, or whose hook's `poolKey()` id differs (`KeyMismatch`), exactly
as it checks `ssammKey`.

- [ ] **Step 5: `Deploy.mineVARQHook(deployer, poolManager, core, usdc, salt)` and
`Deploy.varqHook(...)`**, following `minessAMMHook`/`ssammHook`. `ForkFixture._deployVARQHookFor()`
mines and deploys one per currency. Update every `CurrencyParams` builder in the tests to pass it.

- [ ] **Step 6: `TestSwapper` hop one** becomes `poolManager.swap(c.varqKey, ...)` for both
directions (no direct core call, no callback in the swapper). Every ported test from Task 2 now
exercises the pool path.

- [ ] **Step 7: Run the whole suite and sizes. Step 8: Commit**
`feat(vfe): expose expansion and contraction as a fee-0 v4 pool per currency`.

---

### Task 4: The vpAMM door (D108)

**Files:**
- Create: `src/vpAMMHook.sol`, `test/vpAMMHook.t.sol`, `test/OutsiderSwapper.sol`
- Modify: `src/ViFiFactory.sol` (`CurrencyParams.vpammHook`; `_openvpAMM` names it; permission
  check), `src/MetaVifi.sol` (`registerCurrency` refuses a `vpammKey.hooks` other than the entry's
  bound door: store `vpammHook` on the core once via `setvpAMMHook` (Admin, once) or check against
  a factory immutable; pick the factory immutable to keep MetaVifi small),
  `script/helpers/Deploy.sol` (`minevpAMMHook`, `vpammHook`), fixture, tests' params

**Interfaces:**
- Produces: `contract vpAMMHook is BaseHook` with
  `constructor(IPoolManager _poolManager, address _metaVifi)`; permissions `beforeSwap`,
  `beforeAddLiquidity`; errors `UnauthorizedvpAMMSwap(address sender)`,
  `UnauthorizedvpAMMLiquidity(address sender)`. One instance serves every currency.

- [ ] **Step 1: Failing tests**:

```solidity
function test_outsiderSwapIsRefused() public {
    // OutsiderSwapper unlocks and swaps vpammKey with no ViFi contract in the path.
    vm.expectRevert(); // UnauthorizedvpAMMSwap(outsider), wrapped by v4
    outsider.swap(core.currency(id).vpammKey, true, -1e18);
}
function test_anUndooredPoolFailsForADifferentReason() public {
    // The same outsider call on a hookless copy of the pool fails differently (or succeeds),
    // proving the refusal above is the door's, not an unpaid swap's.
}
function test_outsiderAddLiquidityIsRefused() public {}
function test_theCoreStillSwapsThroughTheDoor() public {
    swapper.usdcToFiat(id, 1_000e6, 0, alice); // expansion's vpAMM leg passes the door
}
function test_rivalPoolNamingTheDoorIsInert() public {
    // Initialize a new pool with two fresh tokens and the door as hook; any swap reverts.
}
```

- [ ] **Step 2–3: Implement** (the whole contract):

```solidity
contract vpAMMHook is BaseHook {
    error UnauthorizedvpAMMSwap(address sender);
    error UnauthorizedvpAMMLiquidity(address sender);

    address internal immutable i_metaVifi;

    constructor(IPoolManager _poolManager, address _metaVifi) BaseHook(_poolManager) {
        i_metaVifi = _metaVifi;
    }

    function getHookPermissions() public pure override returns (Hooks.Permissions memory p) {
        p.beforeSwap = true;
        p.beforeAddLiquidity = true;
    }

    /// v4 hands the hook the address that called PoolManager.swap, not the unlocker, so the core
    /// passes while swapping inside the Universal Router's lock (D108).
    function _beforeSwap(address sender, PoolKey calldata, SwapParams calldata, bytes calldata)
        internal
        view
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        if (sender != i_metaVifi) revert UnauthorizedvpAMMSwap(sender);
        return (this.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    function _beforeAddLiquidity(address sender, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        internal
        view
        override
        returns (bytes4)
    {
        if (sender != i_metaVifi) revert UnauthorizedvpAMMLiquidity(sender);
        return this.beforeAddLiquidity.selector;
    }
}
```

The core's address must be known before the hook is mined: deploy MetaVifi first, then mine the
door with it as a constructor argument, then deploy the factory with the door's address.

- [ ] **Step 4: Factory.** `ViFiFactory` takes `address _vpammHook` in its constructor (immutable),
checks its permission bits once there, and `_openvpAMM` uses `hooks: IHooks(i_vpammHook)`.
`registerCurrency` in the core checks `c.vpammKey.hooks` is nonzero and equals
`IFactory(factory).vpammHook()`.

- [ ] **Step 5: Run the whole suite and sizes. Step 6: Commit**
`feat(vpamm)!: admit only MetaVifi to swap or add depth on the vpAMM`.

---

### Task 5: ssAMMHook liquidity inside VifiKeeper's lock, with τ (D115, D117, D118)

**Files:**
- Modify: `src/ssAMMHook.sol`, `src/MetaVifi.sol` (four thin forwarders, `KEEPER_ROLE`),
  `src/VifiKeeper.sol` (four entries + ops), `src/VifiGovernance.sol` (bind the four core
  selectors to `KEEPER_ROLE`), `src/ViFiFactory.sol` (refuse τ under 1 day),
  `script/helpers/Deploy.sol` (`minessAMMHook`/`ssammHook` take τ), `test/ForkFixture.sol`
  (`_deployHookFor(a)` passes a default τ of 7 days), `test/ssAMMHook.t.sol`,
  `test/Termination.t.sol` (claimBook via keeper)
- Create: `test/ssAMMLiquidity.t.sol`

**Interfaces:**
- Produces:
  - `ssAMMHook` constructor `(IPoolManager _poolManager, uint256 _a, uint256 _commitmentLock)`;
    `commitmentLock()`; `pendingShares(address owner)`, `unlockAt(address owner)`,
    `totalPending()`; `addLiquidity(AddLiquidityParams)` (owner in `userInputSalt`, MetaVifi
    only); `requestRemoveLiquidity(address owner, uint256 shares) returns (uint256 unlockAt)`;
    `removeLiquidity(RemoveLiquidityParams)` (owner in `userInputSalt`, pays the owner's pending
    shares, MetaVifi only, after `unlockAt`); `claimBook(address owner) returns (uint256, uint256)`
    (MetaVifi only; active plus pending, no τ); `unlockCallback` reverts `NoUnlock()`.
  - `MetaVifi.addLiquidity(bytes32 id, address owner, uint256 ftAmount, uint256 fiatAmount, uint256 minShares) returns (uint256 shares)`,
    `requestRemoveLiquidity(bytes32 id, address owner, uint256 shares) returns (uint256 unlockAt)`,
    `removeLiquidity(bytes32 id, address owner, uint256 minFt, uint256 minFiat) returns (uint256 ftOut, uint256 fiatOut)`,
    `claimBook(bytes32 id, address owner) returns (uint256 ftOut, uint256 fiatOut)`; all `KEEPER_ROLE`.
  - `VifiKeeper.addLiquidity(bytes32 id, uint256 ftAmount, uint256 fiatAmount, uint256 minShares)`,
    `requestRemoveLiquidity(bytes32 id, uint256 shares)`,
    `removeLiquidity(bytes32 id, uint256 minFt, uint256 minFiat)`, `claimBook(bytes32 id)`; all
    ungated, owner = `msg.sender`. `addLiquidity` pulls both legs from `msg.sender` into MetaVifi
    before unlocking.
  - `ssAMMHook.MIN_COMMITMENT_LOCK = 1 days`; factory error `CommitmentLockTooShort(uint256)`.

- [ ] **Step 1: Failing tests** (`test/ssAMMLiquidity.t.sol`):

```solidity
function test_addLiquidity_creditsTheCallerNotTheCore() public {
    uint256 shares = _join(bob, 1_000e18);
    ssAMMHook hook = _ssamm(id);
    assertEq(hook.shares(bob), shares);
    assertEq(hook.shares(address(core)), 0);
    assertEq(hook.shares(address(keeper)), 0);
}
function test_directAddLiquidityOnTheHookIsRefused() public {
    vm.expectRevert(ssAMMHook.NotCore.selector);
    _ssamm(id).addLiquidity(_addParams(bob));
}
function test_hookNeverUnlocks() public {
    vm.prank(Addresses.POOL_MANAGER);
    vm.expectRevert(ssAMMHook.NoUnlock.selector);
    _ssamm(id).unlockCallback("");
}
function test_requestRemove_stopsRentAndKeepsReserveOwnership() public {
    // After request: totalShares fell by `shares`, totalPending rose; a swap still pays ssAMM
    // fees into the pool that the pending owner later withdraws pro rata.
}
function test_remove_beforeTauReverts() public {}
function test_remove_afterTauPaysProRataToTheOwner() public {}
function test_remove_cannotTakeSomeoneElsesPending() public {
    // bob requests; alice calls keeper.removeLiquidity; alice gets nothing (owner = alice).
}
function test_newJoinerIsPricedAgainstActivePlusPending() public {
    // Shares minted to a joiner after a request equal supply*(dAfter-dBefore)/dBefore with
    // supply = totalShares + totalPending (D118).
}
function test_claimBook_afterTerminationSkipsTau() public {}
function test_factoryRefusesAHookWithTauUnderOneDay() public {}
```

- [ ] **Step 2: Run to verify they fail.**

- [ ] **Step 3: ssAMMHook changes**

1. Constructor takes `_commitmentLock` (immutable `commitmentLock`).
2. Add a core gate: every liquidity entry reverts `NotCore()` unless `msg.sender == core` (the
   `core` bound by `bindCurrency`).
3. Override `_modifyLiquidity` to run `BaseCustomCurve.unlockCallback`'s body inline, with the
   payer/payee as `msg.sender` (MetaVifi) for adds and the owner for removes:

```solidity
address private transient payee; // set by removeLiquidity/claimBook, read here

function _modifyLiquidity(bytes memory params)
    internal
    override
    returns (BalanceDelta callerDelta, BalanceDelta feesAccrued)
{
    (int128 amount0, int128 amount1) = abi.decode(params, (int128, int128));
    PoolKey memory key = poolKey();
    int128 d0;
    int128 d1;
    if (amount0 < 0) { key.currency0.settle(poolManager, address(this), uint256(int256(-amount0)), true);
        key.currency0.take(poolManager, payee, uint256(int256(-amount0)), false); d0 = -amount0; }
    if (amount1 < 0) { key.currency1.settle(poolManager, address(this), uint256(int256(-amount1)), true);
        key.currency1.take(poolManager, payee, uint256(int256(-amount1)), false); d1 = -amount1; }
    if (amount0 > 0) { key.currency0.settle(poolManager, msg.sender, uint256(int256(amount0)), false);
        key.currency0.take(poolManager, address(this), uint256(int256(amount0)), true); d0 = -amount0; }
    if (amount1 > 0) { key.currency1.settle(poolManager, msg.sender, uint256(int256(amount1)), false);
        key.currency1.take(poolManager, address(this), uint256(int256(amount1)), true); d1 = -amount1; }
    callerDelta = toBalanceDelta(d0, d1);
    feesAccrued = BalanceDeltaLibrary.ZERO_DELTA;
}

function unlockCallback(bytes calldata) public pure override returns (bytes memory) {
    revert NoUnlock();
}
```

   Use the `CurrencySettler` helpers the base uses; copy its NatSpec reasoning. MetaVifi approves
   the hook for the exact amounts before calling `addLiquidity` (the settle pulls with
   `transferFrom(msg.sender)`).
4. Owner keying: `_mint` already credits `_shareRecipient(params.userInputSalt)`; require the salt
   to be a nonzero address (the core always passes one). `_getAmountOut`, `_burn`,
   `_checkpointRent` and `claimBook` read the owner from `userInputSalt` / an argument, never
   `msg.sender`.
5. Pending: `mapping(address => uint256) public pendingShares; mapping(address => uint256) public unlockAt; uint256 public totalPending;`.
   `requestRemoveLiquidity(owner, n)`: `_checkpointRent(owner)`, `shares[owner] -= n`,
   `totalShares -= n`, `pendingShares[owner] += n`, `totalPending += n`,
   `unlockAt[owner] = block.timestamp + commitmentLock`; reset `rentDebtOf[owner]` to the new
   `shares[owner]` like `_burn` does. `removeLiquidity`: requires `block.timestamp >= unlockAt[owner]`,
   burns `pendingShares[owner]` against `totalShares + totalPending` pro rata. A second request
   before removal adds to the pending balance and restarts τ.
6. `_getAmountIn` prices new shares against `totalShares + totalPending` (D118).
7. `claimBook(owner)` burns `shares[owner] + pendingShares[owner]` immediately, only when the
   core reports the currency terminated (keep today's guard).

- [ ] **Step 4: Core and keeper forwarders.** MetaVifi's four functions are one-line
forwarders with `onlyGovernance` (bodies stay in the hook; the core only approves exact amounts
for `addLiquidity` and resolves the hook from `c.ssammKey.hooks`). VifiKeeper gains the four ops.
`VifiKeeper.addLiquidity` pulls both legs from `msg.sender` into MetaVifi, then unlocks.

- [ ] **Step 5: Run the whole suite and sizes. Step 6: Commit**
`feat(guarantor)!: route ssAMM liquidity through VifiKeeper, keyed to the owner, with canon's τ exit`.

---

### Task 6: Seed at birth (D116)

**Files:**
- Modify: `src/VifiKeeper.sol` (`createCurrency` seeds inside the same lock),
  `src/MetaVifi.sol` (`registerCurrency` keeps W_F instead of transferring it to the issuer),
  `src/ViFiFactory.sol` (delete `seedCurrencyStableLeg`, `NotIssuer`, `ZeroRwaLeg` if unused;
  expose the seed amounts), tests (`Genesis`, `Factory`, `ssAMMHook`, `AddCurrency`, every test
  that called `seedCurrencyStableLeg`)

**Interfaces:**
- Produces: `ViFiFactory.seedAmounts(bytes32 id) view returns (uint256 wF, uint256 rwaAmount)`
  (today's computation from `seedCurrencyStableLeg`, read-only). `VifiKeeper.createCurrency`
  now: pulls `rwaAmount` of the rwaFiat from `p.issuer` into MetaVifi (issuer approved VifiKeeper
  beforehand), then in one lock calls `factory.createCurrency(p)` and
  `metaVifi.addLiquidity(id, p.issuer, wF, rwaAmount, 1)`.

  The rwa amount depends on the hook's frozen decimal scale, which exists only after
  `initialize`. Compute it from `ssAMMHook(p.ssammHook).wadScale(V4Currency.wrap(p.rwaFiat))`
  before the lock (a pure function of the token's decimals), or pull inside the callback after
  `createCurrency`; pick the second if the first needs the bound key.

- [ ] **Step 1: Failing tests**

```solidity
function test_createCurrency_seedsThessAMMInTheSameCall() public {
    bytes32 id = keeper.createCurrency(_params("NGN"));
    ssAMMHook hook = _ssamm(id);
    assertGt(hook.totalShares(), 0, "S_G > 0 from birth (core-maths:532)");
    assertGt(hook.shares(issuer), 0, "the issuer owns the genesis shares");
    assertEq(IERC20(address(core.currency(id).ft)).balanceOf(issuer), 0, "W_F went to the pool, not the issuer");
}
function test_createCurrency_revertsWithoutTheIssuersApproval() public {}
function test_genesisSharesAreSubjectToTau() public {
    // the issuer's requestRemoveLiquidity then an immediate removeLiquidity reverts before τ.
}
function test_seedCurrencyStableLegIsGone() public {
    // Compile-time: the selector no longer exists; assert via a low-level call returning false.
}
```

- [ ] **Step 2–4: Implement, run the whole suite and sizes. Step 5: Commit**
`feat(vfe)!: seed the ssAMM inside createCurrency, through the ordinary add path`.

---

### Task 7: Scripts, config and README

**Files:**
- Delete: `script/01_Router.s.sol` (if not already), Create: `script/01_Keeper.s.sol`
- Modify: `script/DeployVifi.s.sol` (deploy order: governance → core → vpAMMHook (mined with the
  core) → factory (with the door) → keeper → `bindMetaVifi`/`bindFactory`/`bindKeeper` →
  `setFactory`), `script/03_CreateCurrency.s.sol` (mine ssAMMHook with τ and VARQHook, call
  `keeper.createCurrency`, require the issuer's approval), `script/helpers/Deploy.sol`
  (`resolveCurrency` reads `.currency.ssamm.commitment_lock`), `config/ngn.config.toml` and every
  other `config/*.config.toml` (add `commitment_lock = 604_800` under `[currency.ssamm]`),
  `script/README.md`, `Makefile` (rename the router target), `test/NetworkConfig.t.sol`,
  `test/AddCurrency.t.sol`, `test/Sepolia.t.sol`
- Test: the existing config/deploy tests (`NetworkConfig.t.sol`, `AddCurrency.t.sol`)

- [ ] **Step 1: Failing test** in `test/NetworkConfig.t.sol`:

```solidity
function test_resolveCurrency_readsTheCommitmentLock() public view {
    ViFiFactory.CurrencyParams memory p = Deploy.resolveCurrency(vm.readFile("config/ngn.config.toml"), Addresses.BASE, rate, hook);
    // τ travels to the ssAMMHook constructor, so resolve it separately:
    assertEq(Deploy.resolveCommitmentLock(vm.readFile("config/ngn.config.toml")), 7 days);
}
```

- [ ] **Step 2–3: Implement** `Deploy.resolveCommitmentLock(toml)` (`_tolerantUint` of
`.currency.ssamm.commitment_lock`, `require(v >= 1 days, "commitment_lock")`) and the script
changes. Scripts stay thin shells (AGENTS.md §7).

- [ ] **Step 4: Dry-run** `make deploy-vifi-simulate` against a Base fork if the Makefile supports
it; otherwise run `forge script script/DeployVifi.s.sol --fork-url $RPC_BASE` without
`--broadcast` and record the output.

- [ ] **Step 5: Commit** `chore: deploy VifiKeeper and the hooks, and read τ from the currency config`.

---

### Task 8: End to end through the real Universal Router and V4Quoter

**Files:**
- Modify: `src/Addresses.sol` (`UNIVERSAL_ROUTER`, `V4_QUOTER`, `PERMIT2` for Base, each with a
  basescan link comment; values in Global Constraints)
- Create: `test/UniversalRouter.t.sol`
- Modify: `snapshots/*.json` (re-record)

- [ ] **Step 1: Failing tests**

```solidity
function test_usdcToCngnInOneUnlock() public {
    // alice approves Permit2, Permit2.approve(UR), then UR.execute(V4_SWAP) with actions
    // [SWAP_EXACT_IN(currencyIn USDC, path [PathKey(ft, 0, 1, varqHook), PathKey(cNGN, 0, ssammSpacing, ssammHook)], amountIn, minOut),
    //  SETTLE_ALL(USDC, amountIn), TAKE_ALL(cNGN, minOut)].
    // Assert alice's cNGN rose by the quoted amount and no ViFi contract holds a token balance delta.
}
function test_cngnToUsdcInOneUnlock() public {}
function test_settleFirstOrderAlsoWorks() public {
    // [SETTLE(USDC, amountIn, payerIsUser), SWAP_EXACT_IN, TAKE_ALL]: Review Focus 1.
}
function test_quoterMatchesExecutionExactIn() public {
    // V4Quoter.quoteExactInput over the same path equals the executed output, both directions.
}
function test_quoterExactOutReverts() public {}
function test_expansion_gas() public { /* vm.snapshotGasLastCall("UR usdc to cNGN") */ }
function test_contraction_gas() public {}
function test_sizes() public { /* vm.snapshotValue for MetaVifi, VifiKeeper, VARQHook, vpAMMHook, ssAMMHook, ViFiFactory */ }
```

Encode actions with v4-periphery's `Actions`, `Commands` (universal-router command `V4_SWAP` =
`0x10`) and `IV4Router.ExactInputParams`/`PathKey`; import only libraries and types (AGENTS.md §0:
no v4-periphery base contracts). If `V4Router` types fail to import under 0.8.30 (the
`types/PoolOperation.sol` mismatch `ViFiRouter` documented), declare the minimal structs locally
in the test.

- [ ] **Step 2: Run to verify they pass** (the pool path was built in Tasks 2–4; this task proves
it with the stock router).

- [ ] **Step 3: Full gates**

```bash
forge fmt --check
python3 tooling/check_event_surface.py
forge build --sizes
RPC_BASE=https://mainnet.base.org RPC_BASE_SEPOLIA=https://sepolia.base.org FORGE_SNAPSHOT_CHECK=false forge test --isolate --threads 1
grep -rn "unlock(" src | grep -v VifiKeeper   # must be empty (D104)
grep -rn "InLock" src                          # must be empty
```

- [ ] **Step 4: Commit** `test(vfe): walk USDC to cNGN and back through the stock Universal Router`.

---

### Task 9: Canon amendment (companion specs PR)

**Files (in `ViFiLabs/protocol_design_docs`, its own worktree off `origin/main`):**
- Modify: `delta-discovery/architecture-map.md` G-34: partial-fill remainder routes through the
  normal VARQ path in the same swap, never refunded (D119, ruled 2026-09-24), citing this PR.
- Modify: `mechanism-mechanics/varq.md:213` only if its wording needs to name the pool path; it
  already says "remainder to the vpAMM".

- [ ] **Step 1:** Draft the amendment and show it to the user before opening the specs PR (canon
  changes need explicit confirmation; the ruling covers the content, the wording is theirs to
  approve).
- [ ] **Step 2:** Open the specs PR, link it from the protocol PR body, and the protocol PR from it.

---

## Self-review notes

- Spec coverage: D104 (Tasks 1, 8 grep gate), D105 (2), D106 (2, 8), D107 (3), D108 (4), D109 (1),
  D110 (2), D111 (2), D112 (1, 5), D113 (1), D114 (1), D115 (5), D116 (6), D117 (5, 7), D118 (5),
  D119 (2, 9).
- Order is forced by dependencies: the keeper must exist before depth moves into the PoolManager;
  the core must swap the vpAMM itself before the door can admit only it; the VARQ pool needs the
  new core signatures; seed-at-birth needs the in-lock add path.
