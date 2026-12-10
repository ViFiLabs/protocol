// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ssAMMMath} from "src/math/ssAMMMath.sol";

// The StableSwap solve on its own, so its magnitudes are checked on the library's own numbers rather than through the
// hook, whose scene answers the solve by monotonicity axioms.
contract ssAMMMathHarness {
    // The invariant D of two WAD reserves at amplification a.
    function d(uint256 x, uint256 yReserve, uint256 a) external pure returns (uint256) {
        return ssAMMMath.d(x, yReserve, a);
    }

    // The other reserve that holds the invariant at dInvariant, given reserve x.
    function y(uint256 x, uint256 dInvariant, uint256 a) external pure returns (uint256) {
        return ssAMMMath.y(x, dInvariant, a);
    }
}
