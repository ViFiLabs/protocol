// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {FT} from "src/tokens/FT.sol";

// The mint and burn gate compares the caller with metaVifi, an internal immutable with no getter.
contract FTHarness is FT {
    constructor(string memory name_, string memory symbol_, address metaVifi_) FT(name_, symbol_, metaVifi_) {}

    // The only caller the gate admits.
    function metaVifiExt() external view returns (address) {
        return metaVifi;
    }
}
