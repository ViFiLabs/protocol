// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AirlockLib} from "src/lib/AirlockLib.sol";
import {AirlockLibDepthHubHarness} from "./AirlockLibDepthHubHarness.sol";

// The depth slice's hub harness plus the library's liquid capacity on the same free storage, so a rule can remove a
// currency's whole announced capacity and read the escrow and hub that removal moves. A subclass, so the slice's own
// scenes gain no door.
contract AirlockLibDepthCapacityHubHarness is AirlockLibDepthHubHarness {
    // AirlockLib.liquidCapacity is external, so it runs by delegatecall on this contract's storage.
    function liquidCapacity(bytes32 id) external view returns (uint256) {
        return AirlockLib.liquidCapacity(currencies, poolManager, id);
    }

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
