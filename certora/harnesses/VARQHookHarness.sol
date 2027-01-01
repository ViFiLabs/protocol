// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/MetaVifi.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";

// Reaches the hook through the src remapping. ViFiFactory imports the hook by that path too, and a hook listed by its
// file path besides would compile as a second source unit the scene cannot resolve, as measured.
contract VARQHookHarness is VARQHook {
    constructor(MetaVifi _metaVifi) VARQHook(address(_metaVifi)) {}

    // The USDC the hook expects on its key, for which the hook has no getter.
    function usdc() external view returns (address) {
        return address(i_usdc);
    }
}
