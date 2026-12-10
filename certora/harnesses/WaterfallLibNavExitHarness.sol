// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {WaterfallLib} from "src/lib/WaterfallLib.sol";
import {WaterfallLibNavHarness} from "./WaterfallLibNavHarness.sol";

// The nav slice's harness plus the core's nav() read, the NAV sum on its exit arm. A subclass, so the slice harness's
// own scenes gain no door.
contract WaterfallLibNavExitHarness is WaterfallLibNavHarness {
    // WaterfallLib.navWad on its exit arm (atExitValue true), as MetaVifi.nav calls it.
    function navAtExitWad() external view returns (uint256) {
        return WaterfallLib.navWad(currencies, currencyIds, aU, poolManager, true);
    }
}
