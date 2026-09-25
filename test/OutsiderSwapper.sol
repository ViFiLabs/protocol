// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/src/types/PoolOperation.sol";

/// @notice A third party with no ViFi contract in its path: it unlocks the PoolManager itself and
/// swaps, adds full-range liquidity to or donates to any key, paying from its own balance and
/// taking what it is owed. A test funds it first.
contract OutsiderSwapper is IUnlockCallback {
    using SafeERC20 for IERC20;
    using TransientStateLibrary for IPoolManager;

    enum Op {
        Swap,
        AddLiquidity,
        Donate
    }

    IPoolManager internal immutable poolManager;

    constructor(IPoolManager poolManager_) {
        poolManager = poolManager_;
    }

    /// @notice Swaps `key` with v4's signed `amountSpecified`, with no price limit to speak of.
    function swap(PoolKey memory key, bool zeroForOne, int256 amountSpecified) external {
        poolManager.unlock(abi.encode(Op.Swap, key, abi.encode(zeroForOne, amountSpecified)));
    }

    /// @notice Adds `liquidity` to a full-range position at salt 0.
    function addLiquidity(PoolKey memory key, uint128 liquidity) external {
        poolManager.unlock(abi.encode(Op.AddLiquidity, key, abi.encode(liquidity)));
    }

    /// @notice Donates `amount0` and `amount1` to `key`.
    function donate(PoolKey memory key, uint256 amount0, uint256 amount1) external {
        poolManager.unlock(abi.encode(Op.Donate, key, abi.encode(amount0, amount1)));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(poolManager), "OutsiderSwapper: not the PoolManager");
        (Op op, PoolKey memory key, bytes memory args) = abi.decode(data, (Op, PoolKey, bytes));
        if (op == Op.Swap) {
            (bool zeroForOne, int256 amountSpecified) = abi.decode(args, (bool, int256));
            poolManager.swap(
                key,
                SwapParams({
                    zeroForOne: zeroForOne,
                    amountSpecified: amountSpecified,
                    sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
                }),
                ""
            );
        } else if (op == Op.AddLiquidity) {
            uint128 liquidity = abi.decode(args, (uint128));
            poolManager.modifyLiquidity(
                key,
                ModifyLiquidityParams({
                    tickLower: TickMath.minUsableTick(key.tickSpacing),
                    tickUpper: TickMath.maxUsableTick(key.tickSpacing),
                    liquidityDelta: int256(uint256(liquidity)),
                    salt: bytes32(0)
                }),
                ""
            );
        } else {
            (uint256 amount0, uint256 amount1) = abi.decode(args, (uint256, uint256));
            poolManager.donate(key, amount0, amount1, "");
        }
        _close(key.currency0);
        _close(key.currency1);
        return "";
    }

    /// @dev Pays a debit from this contract's balance, or takes a credit back to it.
    function _close(V4Currency leg) internal {
        int256 delta = poolManager.currencyDelta(address(this), leg);
        if (delta < 0) {
            poolManager.sync(leg);
            IERC20(V4Currency.unwrap(leg)).safeTransfer(address(poolManager), uint256(-delta));
            poolManager.settle();
        } else if (delta > 0) {
            poolManager.take(leg, address(this), uint256(delta));
        }
    }
}
