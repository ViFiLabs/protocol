// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";

// Imported through the src remapping: the core imports this factory back, and a second path to the same file would key
// a second source unit that the scene cannot find the factory in. Constructor only.
contract ViFiFactoryHarness is ViFiFactory {
    constructor(
        MetaVifi meta_,
        uint256 maxGamma_,
        address vpammHook_,
        address oracleGate_,
        address ssammBeacon_,
        address varqBeacon_,
        address vpammBeacon_
    ) ViFiFactory(meta_, maxGamma_, vpammHook_, oracleGate_, ssammBeacon_, varqBeacon_, vpammBeacon_)
    {}
}
