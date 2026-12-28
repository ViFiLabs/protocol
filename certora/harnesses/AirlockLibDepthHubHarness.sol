// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AirlockLibDepthEscrowHarness} from "./AirlockLibDepthEscrowHarness.sol";

// The depth slice's escrow harness plus one read, the currency's hub, so a rule can read the dollars a removal moves
// from the escrow to the hub (MV-HL-191). A subclass, so the slice's own scenes gain no door.
contract AirlockLibDepthHubHarness is AirlockLibDepthEscrowHarness {
    // The hub's dollars, USDC 6 dp, with no arithmetic.
    function hubOf(bytes32 id) external view returns (uint256) {
        return currencies[id].hU;
    }
}
