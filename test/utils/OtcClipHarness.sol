// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {OtcLib} from "src/lib/OtcLib.sol";

/// @notice Exposes the OTC library's reverse clip and its effect measurement on a state the test builds, with no
/// pool, token or fork behind it
/// @dev Test-only. The wrapper adds nothing: each call is the library's own internal function
contract OtcClipHarness {
    function clipReverse(OtcLib.Standing memory s, uint256 p, uint256 filled0) external pure returns (uint256) {
        return OtcLib._clipReverse(s, p, filled0);
    }

    function afterReverse(OtcLib.Standing memory s, uint256 p, uint256 filled) external pure returns (bool, int256) {
        return OtcLib._afterReverse(s, p, filled);
    }
}
