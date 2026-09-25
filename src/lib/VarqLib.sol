// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {MetaVifi} from "src/core/MetaVifi.sol";
import {IVarqCallback} from "src/interfaces/IVarqCallback.sol";

/// @notice The vpAMM legs of VARQ's two swaps, run as MetaVifi inside the caller's lock. The
/// expansion sells the R it just minted for F; the contraction buys back exactly the R its exit
/// exercises. Each pays what it owes the PoolManager and takes what it is owed before returning,
/// so the core's own v4 balances net to zero and the caller's lock can close.
/// @dev These are external library functions, reached by `DELEGATECALL`, so `address(this)` is the
/// core and the swap is the core's own. They assume a lock is already open (D104): outside one,
/// `PoolManager.swap` reverts `ManagerLocked`, which is the permissionless entry's first guard
/// (D105).
/// @dev They replace the two executors `ViFiRouter` used to run for the core behind its own unlock.
/// The fill assertions and the price limit carry over unchanged.
library VarqLib {
    using SafeERC20 for IERC20;

    error IncompleteFill(uint256 filled, uint256 requested);
    error MaxFInExceeded(uint256 fIn, uint256 maxFIn);

    /// @notice Exact-in: sells `rIn` of the currency's RT on the vpAMM for FT. Canon's P1 swap leg,
    /// `Delta^swap_F = Y_F * Delta_R / (X_R + Delta_R)`.
    /// @dev It pays the R it just minted into the PoolManager and takes the F back to the core, so
    /// the core's own balances net to zero before it returns.
    /// @dev It asserts the fill rather than trusting it. `Pool.swap` can return short of an
    /// exact-input amount: it leaves its loop once the price reaches `sqrtPriceLimitX96`
    /// (`lib/v4-core/src/libraries/Pool.sol:344`) and books `amountSpecified -
    /// amountSpecifiedRemaining` rather than reverting (`:451-458`). That is reachable on a
    /// small-liquidity pool even with `_limit`'s MIN/MAX bound. `expansion` swaps all the R it just
    /// minted, so a short fill would leave unswapped R on the core with no signal; `IncompleteFill`
    /// makes it a revert instead of a silently smaller `fOut`.
    function swapRForF(IPoolManager poolManager, MetaVifi.Currency storage c, uint256 rIn)
        external
        returns (uint256 fOut)
    {
        // Giving R, taking F: zeroForOne names R's side, true exactly when FT is not currency0.
        bool zeroForOne = !c.ftIsCurrency0;
        BalanceDelta d = poolManager.swap(
            c.vpammKey,
            // forge-lint: disable-next-line(unsafe-typecast) , rIn is an 18-dp token amount, orders of magnitude under type(int256).max
            SwapParams({zeroForOne: zeroForOne, amountSpecified: -int256(rIn), sqrtPriceLimitX96: _limit(zeroForOne)}),
            ""
        );
        (int128 rLeg, int128 fLeg) = zeroForOne ? (d.amount0(), d.amount1()) : (d.amount1(), d.amount0());
        uint256 paid = uint256(uint128(-rLeg));
        if (paid != rIn) revert IncompleteFill(paid, rIn);
        fOut = uint256(uint128(fLeg));
        _pay(poolManager, address(c.rt), rIn);
        poolManager.take(V4Currency.wrap(address(c.ft)), address(this), fOut);
    }

    /// @notice Exact-out: buys exactly `rOut` of the currency's RT from the vpAMM, spending at most
    /// `maxFIn` of FT. Canon's P2 swap leg, where `ExitMath.optimalR` has already fixed the R the
    /// exit exercises.
    /// @dev It asserts the fill before checking the cost. `Pool.swap` can deliver less than `rOut`
    /// for the reason `swapRForF` states, and a short fill would still pass `fIn <= maxFIn` (less R
    /// costs less F), so `IncompleteFill` is the guard that catches it. `contraction` needs the real
    /// `rOut`, or its redemption books the wrong `Delta_U`.
    /// @dev `maxFIn` cannot be checked before the swap runs, since the input is what falls out of
    /// an exact-output swap, so it is asserted after it.
    /// @dev A ZERO `rOut` SWAPS NOTHING AND COSTS NOTHING. A remainder of a few wei, left after an
    /// OTC reverse fill, gives `optimalR` zero, and `PoolManager.swap` reverts
    /// `SwapAmountCannotBeZero` on it. Returning zero instead lets `contraction` burn nothing and
    /// sweep the whole remainder to `Z_F` (D111), so the dust never reverts the swap.
    function swapFForRExactOut(IPoolManager poolManager, MetaVifi.Currency storage c, uint256 rOut, uint256 maxFIn)
        external
        returns (uint256 fIn)
    {
        if (rOut == 0) return 0;
        // Giving F, taking R: zeroForOne names F's side, true exactly when FT is currency0.
        bool zeroForOne = c.ftIsCurrency0;
        BalanceDelta d = poolManager.swap(
            c.vpammKey,
            // forge-lint: disable-next-line(unsafe-typecast) , rOut is an 18-dp token amount, orders of magnitude under type(int256).max
            SwapParams({zeroForOne: zeroForOne, amountSpecified: int256(rOut), sqrtPriceLimitX96: _limit(zeroForOne)}),
            ""
        );
        (int128 fLeg, int128 rLeg) = zeroForOne ? (d.amount0(), d.amount1()) : (d.amount1(), d.amount0());
        uint256 received = uint256(uint128(rLeg));
        if (received != rOut) revert IncompleteFill(received, rOut);
        fIn = uint256(uint128(-fLeg));
        if (fIn > maxFIn) revert MaxFInExceeded(fIn, maxFIn);
        _pay(poolManager, address(c.ft), fIn);
        poolManager.take(V4Currency.wrap(address(c.rt)), address(this), rOut);
    }

    /// @notice Asks the swap's caller for `owed` of `token` through `IVarqCallback`, and checks the
    /// core's own balance rose by at least that much (D105).
    /// @dev The v3 swap-callback pattern: v4 cannot debit another address's balance, so the caller
    /// translates to v4 balances, not the core. A `DELEGATECALL` keeps `msg.sender`, so the callback
    /// reaches the core's caller, and `address(this)` is the core.
    function collect(IERC20 token, bytes32 id, uint256 owed, bytes calldata data) external {
        uint256 before = token.balanceOf(address(this));
        IVarqCallback(msg.sender).varqCallback(id, address(token), owed, data);
        uint256 received = token.balanceOf(address(this)) - before;
        if (received < owed) revert MetaVifi.UnderPaid(address(token), received, owed);
    }

    /// @notice Pays a swap's USDC to `recipient` out of the core's idle balance, never out of the
    /// AYC venue (D110). A swap that finds idle short reverts rather than withdrawing mid-swap.
    function payIdle(IERC20 usdc, address recipient, uint256 amount) external {
        uint256 idle = usdc.balanceOf(address(this));
        if (idle < amount) revert MetaVifi.InsufficientIdle(idle, amount);
        usdc.safeTransfer(recipient, amount);
    }

    /// @dev Pays `amount` of `token` from the core into the PoolManager: v4's sync, transfer,
    /// settle.
    function _pay(IPoolManager poolManager, address token, uint256 amount) private {
        poolManager.sync(V4Currency.wrap(token));
        IERC20(token).safeTransfer(address(poolManager), amount);
        poolManager.settle();
    }

    /// @dev The widest valid bound in the direction this swap moves price, `MIN_SQRT_PRICE + 1` or
    /// `MAX_SQRT_PRICE - 1` per `Pool.swap`'s own `PriceLimitOutOfBounds` check. It is not slippage
    /// control. `Pool.swap`'s `amountSpecified == 0` early return sits before either price-limit
    /// check, so a route that leaned on it would have no bound at all. The contraction's real bound
    /// on this leg is `maxFIn`; a composed route's is its own minimum on the final output.
    function _limit(bool zeroForOne) private pure returns (uint160) {
        return zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
    }
}
