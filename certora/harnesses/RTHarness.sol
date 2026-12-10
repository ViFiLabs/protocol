// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {RT} from "src/tokens/RT.sol";

// The mint and burn gate compares the caller with metaVifi, an internal immutable with no getter.
contract RTHarness is RT {
    constructor(string memory name_, string memory symbol_, address metaVifi_) RT(name_, symbol_, metaVifi_) {}

    // The only caller the gate admits.
    function metaVifiExt() external view returns (address) {
        return metaVifi;
    }
}
