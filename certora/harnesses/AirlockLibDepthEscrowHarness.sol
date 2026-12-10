// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AirlockLibDepthHarness} from "./AirlockLibDepthHarness.sol";

// The depth slice's harness plus one read, the currency's escrow, so a rule can read the headroom a removal moves
// (MV-UT-35). A subclass, so the slice harness's own scenes gain no door.
contract AirlockLibDepthEscrowHarness is AirlockLibDepthHarness {
    // The escrowed dollars, USDC 6 dp, with no arithmetic.
    function escrowOf(bytes32 id) external view returns (uint256) {
        return currencies[id].sU;
    }
}
