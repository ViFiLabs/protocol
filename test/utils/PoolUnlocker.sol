// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";

/// @notice Stands in for the pool manager: it opens the lock by calling the caller's unlockCallback.
/// @dev No pool state exists behind it, so it fits tests whose core holds no currency position.
contract PoolUnlocker {
    function unlock(bytes calldata data) external returns (bytes memory) {
        return IUnlockCallback(msg.sender).unlockCallback(data);
    }
}
