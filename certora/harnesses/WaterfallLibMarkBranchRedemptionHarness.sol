// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {WaterfallLibMarkBranchHarness} from "./WaterfallLibMarkBranchHarness.sol";

// The branch harness plus the redemption harness's two reads of a currency's tokens, so a step rule sees the
// redemption supply its escrow covers and whether the currency is registered. A subclass, so the branch harness's
// own scenes gain no door. Plain reads of this contract's storage; no arithmetic.
contract WaterfallLibMarkBranchRedemptionHarness is WaterfallLibMarkBranchHarness {
    function redemptionTokenOf(bytes32 id) external view returns (address) {
        return address(currencies[id].rt);
    }

    function fiatTokenOf(bytes32 id) external view returns (address) {
        return address(currencies[id].ft);
    }
}
