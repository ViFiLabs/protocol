// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ReclaimProofUtils} from "src/lib/ReclaimProofUtils.sol";

// Stateless scene helper, never deployed: hands ReclaimProofUtils' startsWith and its URL prefix check an empty prefix
// it builds itself, so a rule on it reads no length of a passed string.
contract ReclaimProofUtilsEmptyPrefixHarness {
    function startsWithEmpty(string memory value) external pure returns (bool) {
        return ReclaimProofUtils.startsWith(value, "");
    }

    function validUrlPrefixEmpty() external pure returns (bool) {
        return ReclaimProofUtils.validUrlPrefix("");
    }
}
