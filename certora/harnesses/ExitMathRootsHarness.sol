// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import { ExitMath } from "src/math/ExitMath.sol";

// ExitMath's two exit roots side by side, so a rule can hold one against the other: each forwards its arguments to
// the library's own body, and the contract holds no state.
contract ExitMathRootsHarness {
    function optimalR(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) external pure returns (uint256) {
        return ExitMath.optimalR(exitF, xR, yF, pR);
    }

    function tryOptimalR(uint256 exitF, uint256 xR, uint256 yF, uint256 pR) external pure returns (bool, uint256) {
        return ExitMath.tryOptimalR(exitF, xR, yF, pR);
    }
}
