// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {SplitLeg} from "src/tokens/SplitLeg.sol";

/// @notice The fiat-tracking leg of a split, minted only by the core.
/// @dev Everything but the type and the error is `SplitLeg`'s, and the type is what this file
/// exists for -- see that contract for why the two legs are not one, and why the error is
/// declared here rather than beside the gate that throws it.
contract FT is SplitLeg {
    error NotMetaVifi();

    constructor(string memory name_, string memory symbol_, address metaVifi_) SplitLeg(name_, symbol_, metaVifi_) {}

    function _onlyMetaVifi() internal view override {
        if (msg.sender != metaVifi) revert NotMetaVifi();
    }
}
