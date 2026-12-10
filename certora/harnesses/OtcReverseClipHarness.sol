// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {OtcLib} from "src/lib/OtcLib.sol";

// Scene helper, never deployed: the OTC library's reverse clip and its effect measurement on a standing the rule
// chooses, with no pool, token or core behind it. Each call is the library's own internal function; it holds no state.
contract OtcReverseClipHarness {
    function clipReverse(OtcLib.Standing memory s, uint256 p, uint256 filled0) external pure returns (uint256) {
        return OtcLib._clipReverse(s, p, filled0);
    }

    function afterReverse(OtcLib.Standing memory s, uint256 p, uint256 filled) external pure returns (bool, int256) {
        return OtcLib._afterReverse(s, p, filled);
    }
}
