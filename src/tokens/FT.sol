// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {SplitLeg} from "src/tokens/SplitLeg.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The fiat-tracking leg of a split, minted only by the core.
/// @dev All behaviour is SplitLeg's.
contract FT is SplitLeg {
    constructor(string memory name_, string memory symbol_, address metaVifi_) SplitLeg(name_, symbol_, metaVifi_) {}

    function _onlyMetaVifi() internal view override {
        if (msg.sender != metaVifi) revert Errors.Token__NotMetaVifi();
    }
}
