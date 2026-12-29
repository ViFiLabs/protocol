// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {vpAMMHook} from "src/hooks/vpAMMHook.sol";

// Imported through the src remapping: the core and the factory import this hook back, and a second path to the
// same file would key a second source unit that the scene cannot find the hook in.
contract vpAMMHookHarness is vpAMMHook {
    constructor(IPoolManager _poolManager, address _metaVifi) vpAMMHook(_poolManager, _metaVifi) {}

    // The protocol fee beforeSwap reads for key: the same StateLibrary.getSlot0 call on the same PoolManager.
    function protocolFeeExt(PoolKey calldata key) external view returns (uint24 protocolFee) {
        (,, protocolFee,) = StateLibrary.getSlot0(poolManager, PoolIdLibrary.toId(key));
    }
}
