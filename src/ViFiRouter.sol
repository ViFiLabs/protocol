// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {MetaVifi} from "./MetaVifi.sol";

/// @notice The core-gated vpAMM swap executors (DESIGN-custody.md D5, D27a). `MetaVifi`'s
/// `expand`/`contract_` (tasks 2/3) keep the parked ledgers authoritative and delegate the
/// swap MECHANISM here, synchronously. This contract is a pure swap executor: it mints
/// nothing, custodies no position, and never ends a call holding a token. Canon: R is
/// protocol-internal and must never rest anywhere but `X_R` (the pool) or `Z_R` (the parked
/// book), and must never reach a user (`core-maths.md:87`, `:150`) — a call transiently
/// holding R while it is IN FLIGHT between those two places violates neither, which is what
/// makes a router-mediated hop legal at all (D27a).
/// @dev D29a: NOT built on `v4-periphery`'s `V4Router`. A `0.8.30` file extending it fails
/// `forge build` at IMPORT RESOLUTION — `V4Router.sol` imports the uniswap-scoped v4-core's
/// `types/PoolOperation.sol`, which the pinned `lib/v4-core` does not have (`SwapParams` is
/// still a member of `IPoolManager`, `lib/v4-core/src/interfaces/IPoolManager.sol:146`) —
/// before its pinned `0.8.26` pragma is
/// even reached. Hand-rolled on `IPoolManager.unlock` instead: the same shape `MetaVifi` used
/// before M2b's migration to `PositionManager` deleted it (recoverable at `70ea3d6`), now
/// generalized from one settled leg to a settle-or-take over both.
contract ViFiRouter is IUnlockCallback {
    using SafeERC20 for IERC20;
    using TransientStateLibrary for IPoolManager;

    /// @notice One vpAMM swap, carried through the unlock payload. `key` names the pool;
    /// `swap` is v4's own directioned params, already signed by the caller (negative
    /// `amountSpecified` for exact-input, positive for exact-output).
    /// @dev The pool comes in on the payload rather than off a lookup: `unlockCallback` has
    /// no currency id to look one up with, only the bytes the functions below passed into
    /// `unlock`. Not a widened surface either way — v4 calls `unlockCallback` only on the
    /// address that called `unlock`, so the only bytes that can arrive here are ones this
    /// contract itself passed.
    struct SwapCallbackParams {
        PoolKey key;
        IPoolManager.SwapParams swap;
    }

    error NotCore();
    error NotPoolManager();
    error MaxFInExceeded(uint256 fIn, uint256 maxFIn);
    error IncompleteFill(uint256 filled, uint256 requested);
    error ZeroCore();

    IPoolManager public immutable poolManager;

    /// @notice The bound `MetaVifi` — the only address these executors answer to, and the
    /// only address they ever pay a swap's cost to or deliver its proceeds to.
    address public immutable core;

    /// @notice Gates both swap executors to the bound core, mirroring `MetaVifi.onlyRouter`
    /// exactly — checked before the body, so a call from anywhere else answers `NotCore`
    /// rather than whatever `MetaVifi.currency` would have said about an id it never looked
    /// up.
    modifier onlyCore() {
        if (msg.sender != core) revert NotCore();
        _;
    }

    /// @dev `core_` is guarded and `poolManager_` is not, and the difference is what each
    /// address does here. `core_` is immutable and privilege-gating — `onlyCore` can never be
    /// satisfied again if it started at zero, permanently bricking the contract — the same
    /// reasoning `BaseAYCAdapter` guards its own `core_` on. `poolManager_` gates nothing; a
    /// wrong value fails loudly the first time any executor tries to unlock it, the same
    /// posture `MetaVifi`'s own constructor already takes on the rented infra it stores.
    constructor(address poolManager_, address core_) {
        if (core_ == address(0)) revert ZeroCore();
        poolManager = IPoolManager(poolManager_);
        core = core_;
    }

    /// @notice Exact-input. Swaps `rIn` of the currency's RT forward through the vpAMM for FT.
    /// Canon's P1 swap leg: `Delta^swap_F = Y_F * Delta_R / (X_R + Delta_R)`.
    /// @dev Pulls `rIn` from `core` inside `_settle`, not up front — `core` must have
    /// approved this contract for at least `rIn` before calling, the same shape a caller
    /// approves `MetaVifi.split` for its USDC.
    /// @dev ASSERTS THE FILL RATHER THAN TRUSTING IT. `Pool.swap` can return short of an
    /// exact-input amount: it exits its loop the moment price reaches `sqrtPriceLimitX96`
    /// (`lib/v4-core/src/libraries/Pool.sol:344`) and books
    /// `amountSpecified - amountSpecifiedRemaining` rather than reverting
    /// (`lib/v4-core/src/libraries/Pool.sol:451-458`) — reachable on a small-liquidity pool
    /// even with `_priceLimit`'s MIN/MAX bound. `expand` (task 2) swaps ALL the R it just
    /// minted, so a short fill would leave unswapped R sitting on `core` with no signal;
    /// `IncompleteFill` makes that a revert instead of a silently smaller `fOut`.
    function swapRForF(bytes32 id, uint256 rIn) external onlyCore returns (uint256 fOut) {
        MetaVifi.Currency memory c = MetaVifi(core).currency(id);
        // Giving R, taking F: R is the input leg, so zeroForOne names R's own side of the
        // pair — true when RT is currency0, i.e. exactly when FT is not.
        bool zeroForOne = !c.ftIsCurrency0;
        uint256 rPaid;
        (rPaid, fOut) = _swap(
            c.vpammKey,
            IPoolManager.SwapParams({
                zeroForOne: zeroForOne,
                // forge-lint: disable-next-line(unsafe-typecast) , rIn is an 18-dp token amount, orders of magnitude under type(int256).max
                amountSpecified: -int256(rIn),
                sqrtPriceLimitX96: _priceLimit(zeroForOne)
            })
        );
        if (rPaid != rIn) revert IncompleteFill(rPaid, rIn);
    }

    /// @notice Exact-output. Buys exactly `rOut` of the currency's RT from the vpAMM,
    /// spending at most `maxFIn` of FT. Canon's P2 swap leg, where `ExitMath.optimalR` (task
    /// 3) has already fixed the R the exit needs to exercise.
    /// @dev `maxFIn` cannot be checked before the swap runs — the whole point of an
    /// exact-output route is that the input is what falls out of it — so this is a Protocol
    /// invariant assertion at the END of the call (FRE-PI's P step), not a Requirement at the
    /// top of it. `core` must have approved this contract for at least `maxFIn` of FT before
    /// calling; `_settle` pulls only the real cost, never the whole allowance.
    /// @dev ASSERTS THE FILL BEFORE CHECKING THE COST. `Pool.swap` can deliver less than
    /// `rOut`: it exits its loop the moment price reaches `sqrtPriceLimitX96`
    /// (`lib/v4-core/src/libraries/Pool.sol:344`) and books the specified side short rather
    /// than reverting (`:451-458`). `_priceLimit`'s MIN/MAX bound does not prevent this on a
    /// small enough pool — it is only out of reach at THIS fixture's liquidity because
    /// `amountCalculated.toInt128()` overflows first. A short fill would still pass `fIn <=
    /// maxFIn` (less R costs less F), so `IncompleteFill` is the guard that actually catches
    /// it; `contract_` (task 3) needs the real `rOut` or its VARQ redemption books the wrong
    /// `Delta_U`.
    function swapFForRExactOut(bytes32 id, uint256 rOut, uint256 maxFIn) external onlyCore returns (uint256 fIn) {
        MetaVifi.Currency memory c = MetaVifi(core).currency(id);
        // Giving F, taking R: F is the input leg, so zeroForOne names F's own side of the
        // pair — true exactly when FT is currency0.
        bool zeroForOne = c.ftIsCurrency0;
        uint256 rReceived;
        (fIn, rReceived) = _swap(
            c.vpammKey,
            IPoolManager.SwapParams({
                zeroForOne: zeroForOne,
                // forge-lint: disable-next-line(unsafe-typecast) , rOut is an 18-dp token amount, orders of magnitude under type(int256).max
                amountSpecified: int256(rOut),
                sqrtPriceLimitX96: _priceLimit(zeroForOne)
            })
        );
        if (rReceived != rOut) revert IncompleteFill(rReceived, rOut);
        if (fIn > maxFIn) revert MaxFInExceeded(fIn, maxFIn);
    }

    /// @notice v4's settlement callback: runs the one swap the unlocking function queued and
    /// squares up both legs of the pool.
    /// @dev Only the PoolManager may call this, and only ever inside a lock it has already
    /// established — mirrors `MetaVifi`'s own former `unlockCallback` (recoverable at
    /// `70ea3d6`), generalized from one hardcoded settle to a settle-or-take read off the
    /// sign of v4's own transient delta, so this function does not need to know which of the
    /// two currencies is R and which is F.
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        SwapCallbackParams memory p = abi.decode(data, (SwapCallbackParams));
        poolManager.swap(p.key, p.swap, "");
        uint256 paid = _settle(p.key.currency0) + _settle(p.key.currency1);
        uint256 received = _take(p.key.currency0) + _take(p.key.currency1);
        return abi.encode(paid, received);
    }

    /// @dev Opens the lock, runs the one swap, and returns `(paid, received)` — whatever the
    /// swap charged on one leg and whatever it delivered on the other, regardless of which
    /// currency each landed on. The two public functions above are what attach R/F meaning
    /// to those two numbers.
    function _swap(PoolKey memory key, IPoolManager.SwapParams memory params)
        internal
        returns (uint256 paid, uint256 received)
    {
        bytes memory result = poolManager.unlock(abi.encode(SwapCallbackParams({key: key, swap: params})));
        (paid, received) = abi.decode(result, (uint256, uint256));
    }

    /// @dev Pays whatever the swap left owing on one leg with ONE transfer, straight from
    /// `core` to the `PoolManager` — never through this contract's own balance, so the input
    /// leg is never even transiently held here. This is v4's own settlement shape
    /// (`lib/v4-core/test/utils/CurrencySettler.sol`'s `settle`): `PoolManager._settle`
    /// credits `balanceOfSelf() - syncedReserves` (`lib/v4-core/src/PoolManager.sol:347-359`),
    /// which does not care who moved the tokens in, so a pull-then-push through this
    /// contract would have been one transfer this design does not need. Self-checking rather
    /// than trusted: the amount pulled is v4's own transient delta, not the caller's
    /// `rIn`/`maxFIn`, so a swap that charged a different amount than expected is what gets
    /// paid, not what was guessed. A leg the swap did not touch answers zero and is skipped
    /// — v4 refuses to close the lock while any delta is nonzero, so settling the wrong leg
    /// here cannot pass silently.
    function _settle(V4Currency leg) internal returns (uint256 paid) {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed >= 0) return 0;
        // forge-lint: disable-next-line(unsafe-typecast) , the early return above leaves owed strictly negative, so -owed is a positive int256 and every positive int256 fits in uint256
        paid = uint256(-owed);
        poolManager.sync(leg);
        IERC20(V4Currency.unwrap(leg)).safeTransferFrom(core, address(poolManager), paid);
        poolManager.settle();
    }

    /// @dev Delivers whatever the swap left owed on one leg straight to `core` — `take`'s own
    /// recipient argument, never a transfer out of this contract's balance, so the credited
    /// leg is never even transiently held here. Symmetric with `_settle`: a leg the swap did
    /// not touch answers zero and is skipped.
    function _take(V4Currency leg) internal returns (uint256 received) {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed <= 0) return 0;
        // forge-lint: disable-next-line(unsafe-typecast) , the early return above leaves owed strictly positive, and every positive int256 fits in uint256
        received = uint256(owed);
        poolManager.take(leg, core, received);
    }

    /// @dev The tightest valid bound in the direction this swap moves price — `MIN_SQRT_PRICE
    /// + 1`/`MAX_SQRT_PRICE - 1`, per `Pool.swap`'s own `PriceLimitOutOfBounds` check — and
    /// DELIBERATELY NOT this design's slippage control. `Pool.swap`'s `amountSpecified == 0`
    /// early return sits BEFORE either price-limit check in the function body
    /// (`lib/v4-core/src/libraries/Pool.sol`), which is concrete proof this argument is not a
    /// guarantee a caller can lean on — a route that trusted it for protection would have NO
    /// slippage protection at all (ledger ruling D4). The real bound on this leg is `maxFIn`
    /// (`swapFForRExactOut`); the composed route's `amountOutMinimum` is task 4b's.
    function _priceLimit(bool zeroForOne) internal pure returns (uint160) {
        return zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
    }
}
