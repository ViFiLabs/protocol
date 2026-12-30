// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency as V4Currency, CurrencyLibrary} from "v4-core/src/types/Currency.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";

/// @notice Test-only stand-in for the core as the vpAMM hook sees it: it holds the PoolManager lock open,
/// mints the hook as many ERC-6909 claims as the test says, and then makes whatever call the test hands it.
/// What it claims and what it calls are independent, so a test can hand the hook amounts the core would never
/// send: claims short of the ledger, a pair off the pool's price, a key naming another hook
/// @dev A hook built with this contract as its core admits it as the core and as its factory, so it can also
/// initialize a pool naming the hook and swap it. It pays the claims and the swap input out of its own token
/// balance, so a test funds it first
contract MisbehavingCore is IUnlockCallback {
    using CurrencyLibrary for V4Currency;
    using SafeERC20 for IERC20;

    error NotPoolManager();

    IPoolManager public immutable poolManager;

    constructor(IPoolManager _poolManager) {
        poolManager = _poolManager;
    }

    /// @notice The factory the hook reads from its core: this contract, so it may initialize a pool
    function factory() external view returns (address) {
        return address(this);
    }

    /// @notice The upgrader the hook's constructor asks its core for: none, since nothing here upgrades
    function upgrader() external pure returns (address) {
        return address(0);
    }

    /// @notice Initializes a pool as the core's factory
    function initialize(PoolKey calldata key, uint160 sqrtPriceX96) external {
        poolManager.initialize(key, sqrtPriceX96);
    }

    /// @notice Swaps the pool inside the lock `run` holds open, at the widest price limit: pays the input leg
    /// from this contract's balance and takes the output leg. Reachable only through `run`, aimed at this contract
    /// @return delta What the swap left owed to and by this contract
    function swap(PoolKey calldata key, bool zeroForOne, int256 amountSpecified) external returns (BalanceDelta delta) {
        if (msg.sender != address(this)) revert NotPoolManager();
        uint160 limit = zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
        delta = poolManager.swap(key, SwapParams(zeroForOne, amountSpecified, limit), "");
        _settleLeg(key.currency0, delta.amount0());
        _settleLeg(key.currency1, delta.amount1());
    }

    /// @notice Opens the lock, pays claim0 and claim1 of the key's currencies to the PoolManager and mints them
    /// to the hook as claims, then calls the hook with hookCall. A revert in the hook comes back unchanged
    /// @return ret The hook's return data
    function run(address hook, PoolKey calldata key, uint256 claim0, uint256 claim1, bytes calldata hookCall)
        external
        returns (bytes memory ret)
    {
        return abi.decode(poolManager.unlock(abi.encode(hook, key, claim0, claim1, hookCall)), (bytes));
    }

    /// @inheritdoc IUnlockCallback
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        (address hook, PoolKey memory key, uint256 claim0, uint256 claim1, bytes memory hookCall) =
            abi.decode(data, (address, PoolKey, uint256, uint256, bytes));
        _claim(key.currency0, hook, claim0);
        _claim(key.currency1, hook, claim1);
        (bool ok, bytes memory ret) = hook.call(hookCall);
        if (!ok) {
            assembly ("memory-safe") {
                revert(add(ret, 32), mload(ret))
            }
        }
        return abi.encode(ret);
    }

    function _settleLeg(V4Currency currency, int128 amount) private {
        if (amount < 0) {
            poolManager.sync(currency);
            // forge-lint: disable-next-line(unsafe-typecast) , the amount is negative, so its negation is positive
            IERC20(V4Currency.unwrap(currency)).safeTransfer(address(poolManager), uint256(uint128(-amount)));
            poolManager.settle();
        } else if (amount > 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , the amount is positive
            poolManager.take(currency, address(this), uint256(uint128(amount)));
        }
    }

    function _claim(V4Currency currency, address to, uint256 amount) private {
        if (amount == 0) return;
        poolManager.sync(currency);
        IERC20(V4Currency.unwrap(currency)).safeTransfer(address(poolManager), amount);
        poolManager.settle();
        poolManager.mint(to, currency.toId(), amount);
    }
}
