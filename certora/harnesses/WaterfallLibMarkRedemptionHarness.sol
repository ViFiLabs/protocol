// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {WaterfallLibMarkHarness} from "./WaterfallLibMarkHarness.sol";

// The waterfall slice's harness plus two reads of a currency's tokens, so a rule sees the redemption supply its escrow
// covers and whether the currency is registered. A subclass, so the slice harness's own scenes gain no door. Plain
// reads of this contract's storage; no arithmetic.
contract WaterfallLibMarkRedemptionHarness is WaterfallLibMarkHarness {
    function redemptionTokenOf(bytes32 id) external view returns (address) {
        return address(currencies[id].rt);
    }

    function fiatTokenOf(bytes32 id) external view returns (address) {
        return address(currencies[id].ft);
    }
}
