// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ExitMath} from "../munged/math/ExitMath.sol";

// Stateless scene helper, never deployed: the rounded-up shift of the patched copy of ExitMath, whose _shiftUp is
// internal instead of private, so a rule can call the code's own body; it forwards its arguments and holds no state.
contract ExitMathShiftHarness {
    function shiftUp(uint256 value, uint256 shift) external pure returns (uint256) {
        return ExitMath._shiftUp(value, shift);
    }
}
