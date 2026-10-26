// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {SplitLeg} from "src/tokens/SplitLeg.sol";

/// @notice The fiat-tracking leg of a split, minted only by the core.
/// @dev All behaviour is SplitLeg's. The leg declares its own NotMetaVifi error so callers can name it as
/// FT.NotMetaVifi.
contract FT is SplitLeg {
    error NotMetaVifi();

    constructor(string memory name_, string memory symbol_, address metaVifi_) SplitLeg(name_, symbol_, metaVifi_) {}

    function _onlyMetaVifi() internal view override {
        if (msg.sender != metaVifi) revert NotMetaVifi();
    }
}
