// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VARQHook} from "src/hooks/VARQHook.sol";

// Reaches the hook through the src remapping. ViFiFactory imports the hook by that path too, and a hook listed by its
// file path besides would compile as a second source unit the scene cannot resolve, as measured.
contract VARQHookHarness is VARQHook {
    constructor(IPoolManager _poolManager, MetaVifi _metaVifi, IERC20 _usdc) VARQHook(_poolManager, _metaVifi, _usdc) {}
}
