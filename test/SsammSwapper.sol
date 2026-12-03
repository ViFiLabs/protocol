// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Test-only stand-in for a v4 router that swaps one currency's ssAMM directly, with tokens it is handed,
/// so a test moves the pool and nothing else. It owes and takes through the PoolManager in one lock and has no
/// callback of its own
/// @dev `swap` is exact-input and pays the input before the swap. `swapExact` takes either kind and pays what the
/// swap left owing after it, so a test funds this contract with more than the swap can cost
contract SsammSwapper is IUnlockCallback {
    using SafeERC20 for IERC20;

    enum Kind {
        ExactInPrepaid,
        Exact
    }

    IPoolManager internal immutable poolManager;
    MetaVifi internal immutable meta;

    constructor(MetaVifi meta_) {
        meta = meta_;
        poolManager = IPoolManager(address(meta_.poolManager()));
    }

    /// @return out The other leg, paid to this contract
    function swap(bytes32 id, bool rwaIn, uint256 amountIn) external returns (uint256 out) {
        (, out) = abi.decode(
            poolManager.unlock(abi.encode(Kind.ExactInPrepaid, id, rwaIn, false, amountIn)), (uint256, uint256)
        );
    }

    /// @param exactOut True when `amount` is the output, false when it is the input
    /// @return paid The input leg the swap charged
    /// @return got The output leg the swap paid, to this contract
    function swapExact(bytes32 id, bool rwaIn, bool exactOut, uint256 amount)
        external
        returns (uint256 paid, uint256 got)
    {
        (paid, got) = abi.decode(
            poolManager.unlock(abi.encode(Kind.Exact, id, rwaIn, exactOut, amount)), (uint256, uint256)
        );
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(poolManager));
        (Kind kind, bytes32 id, bool rwaIn, bool exactOut, uint256 amount) =
            abi.decode(data, (Kind, bytes32, bool, bool, uint256));
        DataTypes.Currency memory c = meta.currency(id);
        (address tokenIn, address tokenOut) = rwaIn ? (c.rwaFiat, address(c.ft)) : (address(c.ft), c.rwaFiat);
        bool zeroForOne = V4Currency.unwrap(c.ssammKey.currency0) == tokenIn;

        if (kind == Kind.ExactInPrepaid) {
            poolManager.sync(V4Currency.wrap(tokenIn));
            IERC20(tokenIn).safeTransfer(address(poolManager), amount);
            poolManager.settle();
        }
        BalanceDelta d = poolManager.swap(
            c.ssammKey,
            SwapParams({
                zeroForOne: zeroForOne,
                // forge-lint: disable-next-line(unsafe-typecast) , test amounts are far below int256 max
                amountSpecified: exactOut ? int256(amount) : -int256(amount),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );
        (int128 inLeg, int128 outLeg) = zeroForOne ? (d.amount0(), d.amount1()) : (d.amount1(), d.amount0());
        // forge-lint: disable-next-line(unsafe-typecast) , an output leg is positive and an input leg negative
        uint256 got = uint256(uint128(outLeg));
        // forge-lint: disable-next-line(unsafe-typecast) , the input leg of a settled swap is non-positive
        uint256 paid = kind == Kind.Exact ? uint256(uint128(-inLeg)) : amount;
        if (kind == Kind.Exact) {
            poolManager.sync(V4Currency.wrap(tokenIn));
            IERC20(tokenIn).safeTransfer(address(poolManager), paid);
            poolManager.settle();
        }
        poolManager.take(V4Currency.wrap(tokenOut), address(this), got);
        return abi.encode(paid, got);
    }
}
