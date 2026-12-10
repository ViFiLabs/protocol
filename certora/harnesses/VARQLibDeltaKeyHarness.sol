// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {VARQLibDeltaHarness} from "./VARQLibDeltaHarness.sol";

// The VARQ delta slice with the three vpAMM key reads its pool id needs, so a rule can read the PoolManager model's
// price and the core's position at the key the swap runs on. It adds no storage and no arithmetic.
contract VARQLibDeltaKeyHarness is VARQLibDeltaHarness {
    // Reads of the vpAMM key's tick spacing, hooks and fee, with no arithmetic.
    function vpammTickSpacingOf(bytes32 id) external view returns (int24) {
        return currencies[id].vpammKey.tickSpacing;
    }

    function vpammHooksOf(bytes32 id) external view returns (address) {
        return address(currencies[id].vpammKey.hooks);
    }

    function vpammFeeOf(bytes32 id) external view returns (uint24) {
        return currencies[id].vpammKey.fee;
    }
}
