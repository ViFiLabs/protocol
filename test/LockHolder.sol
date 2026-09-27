// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";

/// @notice An outsider already holding a v4 lock: `run` unlocks the PoolManager and, inside the
/// callback, calls `target` with `data`, bubbling any revert unchanged. It is how a test puts a
/// call inside somebody else's lock.
contract LockHolder is IUnlockCallback {
    IPoolManager internal immutable i_poolManager;

    constructor(IPoolManager _poolManager) {
        i_poolManager = _poolManager;
    }

    function run(address target, bytes calldata data) external returns (bytes memory) {
        return i_poolManager.unlock(abi.encode(target, data));
    }

    function unlockCallback(bytes calldata payload) external returns (bytes memory) {
        require(msg.sender == address(i_poolManager), "LockHolder: not the PoolManager");
        (address target, bytes memory data) = abi.decode(payload, (address, bytes));
        (bool ok, bytes memory ret) = target.call(data);
        if (!ok) {
            assembly ("memory-safe") {
                revert(add(ret, 0x20), mload(ret))
            }
        }
        return ret;
    }
}
