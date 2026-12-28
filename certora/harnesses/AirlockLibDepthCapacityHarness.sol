// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AirlockLib} from "src/lib/AirlockLib.sol";
import {AirlockLibDepthHarness} from "./AirlockLibDepthHarness.sol";

// The depth slice's harness plus one entry, the library's liquid capacity on the same free storage, so a rule can read
// a currency's capacity as AirlockLib answers it (MV-HL-210). A subclass, so the slice's own scenes gain no door.
contract AirlockLibDepthCapacityHarness is AirlockLibDepthHarness {
    // AirlockLib.liquidCapacity is external, so it runs by delegatecall on this contract's storage.
    function liquidCapacity(bytes32 id) external view returns (uint256) {
        return AirlockLib.liquidCapacity(currencies, poolManager, id);
    }
}
