// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { IPoolManager } from "v4-core/src/interfaces/IPoolManager.sol";
import { IUnlockCallback } from "v4-core/src/interfaces/callback/IUnlockCallback.sol";

// Stands in for the PoolManager at the keeper's poolManager: unlock calls unlockCallback back on its caller with
// the data it received, which no CVL body can do. The lock is transient, as in the PoolManager, so every
// transaction starts unlocked and a nested unlock is refused with the PoolManager's own error. Its state words are
// free and written by nothing: extsload answers them, so the keeper's price band check reads a free vpAMM price.
contract UnlockRelay {
    bool transient locked;

    mapping(bytes32 slot => bytes32) internal words;

    function unlock(bytes calldata data) external returns (bytes memory result) {
        if (locked) revert IPoolManager.AlreadyUnlocked();
        locked = true;
        result = IUnlockCallback(msg.sender).unlockCallback(data);
        locked = false;
    }

    function extsload(bytes32 slot) external view returns (bytes32) {
        return words[slot];
    }
}
