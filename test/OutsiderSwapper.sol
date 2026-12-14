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
        Donate,
        SwapToClaims,
        MintClaims
    }

    IPoolManager internal immutable poolManager;

    constructor(IPoolManager poolManager_) {
        poolManager = poolManager_;
    }

    /// @notice Swaps `key` with v4's signed `amountSpecified`, with no price limit to speak of.
    function swap(PoolKey memory key, bool zeroForOne, int256 amountSpecified) external {
        poolManager.unlock(abi.encode(Op.Swap, key, abi.encode(zeroForOne, amountSpecified)));
    }

    /// @notice Swaps like `swap`, but takes what it is owed as ERC-6909 claims rather than tokens,
    /// so the swap moves the pool price without moving any ERC-20 balance.
    function swapToClaims(PoolKey memory key, bool zeroForOne, int256 amountSpecified) external {
        poolManager.unlock(abi.encode(Op.SwapToClaims, key, abi.encode(zeroForOne, amountSpecified)));
    }

    /// @notice Adds `liquidity` to a full-range position at salt 0.
    function addLiquidity(PoolKey memory key, uint128 liquidity) external {
        poolManager.unlock(abi.encode(Op.AddLiquidity, key, abi.encode(liquidity)));
    }

    /// @notice Donates `amount0` and `amount1` to `key`.
    function donate(PoolKey memory key, uint256 amount0, uint256 amount1) external {
        poolManager.unlock(abi.encode(Op.Donate, key, abi.encode(amount0, amount1)));
    }

    /// @notice Pays `amount` of one of `key`'s currencies into the PoolManager and mints it to `to` as ERC-6909
    /// claims, the way anyone can give claims to an address.
    function mintClaimsTo(PoolKey memory key, address to, bool currency1, uint256 amount) external {
        poolManager.unlock(abi.encode(Op.MintClaims, key, abi.encode(to, currency1, amount)));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(poolManager), "OutsiderSwapper: not the PoolManager");
        (Op op, PoolKey memory key, bytes memory args) = abi.decode(data, (Op, PoolKey, bytes));
        if (op == Op.Swap || op == Op.SwapToClaims) {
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
        } else if (op == Op.MintClaims) {
            (address to, bool currency1, uint256 amount) = abi.decode(args, (address, bool, uint256));
            V4Currency leg = currency1 ? key.currency1 : key.currency0;
            poolManager.sync(leg);
            IERC20(V4Currency.unwrap(leg)).safeTransfer(address(poolManager), amount);
            poolManager.settle();
            poolManager.mint(to, leg.toId(), amount);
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
        bool claims = op == Op.SwapToClaims;
        _close(key.currency0, claims);
        _close(key.currency1, claims);
        return "";
    }

    /// @dev Pays a debit from this contract's balance, or takes a credit back to it, as tokens or,
    /// when `claims` is set, as ERC-6909 claims.
    function _close(V4Currency leg, bool claims) internal {
        int256 delta = poolManager.currencyDelta(address(this), leg);
        if (delta < 0) {
            poolManager.sync(leg);
            IERC20(V4Currency.unwrap(leg)).safeTransfer(address(poolManager), uint256(-delta));
            poolManager.settle();
        } else if (delta > 0 && claims) {
            poolManager.mint(address(this), leg.toId(), uint256(delta));
        } else if (delta > 0) {
            poolManager.take(leg, address(this), uint256(delta));
        }
    }
}
