// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {AirlockLibDepthCapacityHarness} from "./AirlockLibDepthCapacityHarness.sol";

// The capacity subclass plus one view, the id of a currency's vpAMM pool, under which slot0 is read, so a rule can
// move that pool's price in the PoolManager model. A subclass of its own, so MV-HL-210's harness does not move.
contract AirlockLibDepthCapacityPriceHarness is AirlockLibDepthCapacityHarness {
    using PoolIdLibrary for PoolKey;

    function vpammPoolIdOf(bytes32 id) external view returns (bytes32) {
        return PoolId.unwrap(currencies[id].vpammKey.toId());
    }
}
