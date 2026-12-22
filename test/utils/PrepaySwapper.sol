// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";

/// @notice Test-only router for a VARQ pool that settles a MAXIMUM input before the swap, as the hook's
/// documentation asks of routers, and takes back whatever the swap did not use in the same lock. An exact-in
/// swap passes its whole input as the maximum, so nothing comes back; an exact-out swap passes a ceiling above
/// the input the core will charge. The output goes to `recipient`, the unused input to this contract.
/// @dev Unlike a router that pays an exact-out input after the swap, the PoolManager holds the whole maximum
/// when the hook takes the core's input, so the swap is bounded by the core and not by the PoolManager's balance.
contract PrepaySwapper is IUnlockCallback {
    using SafeERC20 for IERC20;
    using TransientStateLibrary for IPoolManager;

    struct Swap {
        PoolKey key;
        address tokenIn;
        address tokenOut;
        int256 amountSpecified;
        uint256 maxIn;
        address recipient;
        uint160 sqrtPriceLimitX96; // zero for the far end of the price range in the swap's direction
        bytes hookData;
    }

    /// @dev What the hook and the PoolManager held right after the swap, before this contract settled or took
    struct Reading {
        int256 hookDeltaIn;
        int256 hookDeltaOut;
        uint256 hookBalanceIn;
        uint256 hookBalanceOut;
        address synced;
    }

    IPoolManager internal immutable poolManager;
    Reading internal lastReading;

    constructor(IPoolManager poolManager_) {
        poolManager = poolManager_;
    }

    /// @notice One swap of `key`. Returns the input the swap used and the output it paid to `recipient`
    function swap(Swap calldata s) external returns (uint256 paid, uint256 received) {
        return abi.decode(poolManager.unlock(abi.encode(s)), (uint256, uint256));
    }

    /// @notice Sends `amount` of `token` held by this contract to `to`, for a test that needs the router's balance
    /// to move
    function send(address token, address to, uint256 amount) external {
        IERC20(token).safeTransfer(to, amount);
    }

    /// @notice The hook's and the PoolManager's state right after the last swap, while its lock was still open
    function reading() external view returns (Reading memory) {
        return lastReading;
    }

    function unlockCallback(bytes calldata payload) external returns (bytes memory) {
        require(msg.sender == address(poolManager), "PrepaySwapper: not the PoolManager");
        Swap memory s = abi.decode(payload, (Swap));
        V4Currency tokenIn = V4Currency.wrap(s.tokenIn);
        V4Currency tokenOut = V4Currency.wrap(s.tokenOut);

        poolManager.sync(tokenIn);
        IERC20(s.tokenIn).safeTransfer(address(poolManager), s.maxIn);
        poolManager.settle();

        bool zeroForOne = V4Currency.unwrap(s.key.currency0) == s.tokenIn;
        poolManager.swap(
            s.key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: s.amountSpecified,
                sqrtPriceLimitX96: s.sqrtPriceLimitX96 != 0
                    ? s.sqrtPriceLimitX96
                    : (zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1)
            }),
            s.hookData
        );

        address hook = address(s.key.hooks);
        lastReading = Reading({
            hookDeltaIn: poolManager.currencyDelta(hook, tokenIn),
            hookDeltaOut: poolManager.currencyDelta(hook, tokenOut),
            hookBalanceIn: IERC20(s.tokenIn).balanceOf(hook),
            hookBalanceOut: IERC20(s.tokenOut).balanceOf(hook),
            synced: V4Currency.unwrap(poolManager.getSyncedCurrency())
        });

        int256 unused = poolManager.currencyDelta(address(this), tokenIn);
        require(unused >= 0, "PrepaySwapper: maximum input too low");
        if (unused > 0) poolManager.take(tokenIn, address(this), uint256(unused));
        int256 got = poolManager.currencyDelta(address(this), tokenOut);
        if (got > 0) poolManager.take(tokenOut, s.recipient, uint256(got));
        return abi.encode(s.maxIn - uint256(unused), uint256(got > 0 ? got : int256(0)));
    }
}
