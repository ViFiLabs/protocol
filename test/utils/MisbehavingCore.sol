// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Currency as V4Currency, CurrencyLibrary} from "v4-core/src/types/Currency.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";

/// @notice Test-only stand-in for the core as the vpAMM hook sees it: it holds the PoolManager lock open,
/// mints the hook as many ERC-6909 claims as the test says, and then makes whatever call the test hands it.
/// What it claims and what it calls are independent, so a test can hand the hook amounts the core would never
/// send: claims short of the ledger, a pair off the pool's price, a key naming another hook
/// @dev A hook built with this contract as its core admits it as the core. It pays the claims out of its own
/// token balance, so a test funds it first
contract MisbehavingCore is IUnlockCallback {
    using CurrencyLibrary for V4Currency;
    using SafeERC20 for IERC20;

    error NotPoolManager();

    IPoolManager public immutable poolManager;

    constructor(IPoolManager _poolManager) {
        poolManager = _poolManager;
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

    function _claim(V4Currency currency, address to, uint256 amount) private {
        if (amount == 0) return;
        poolManager.sync(currency);
        IERC20(V4Currency.unwrap(currency)).safeTransfer(address(poolManager), amount);
        poolManager.settle();
        poolManager.mint(to, currency.toId(), amount);
    }
}
