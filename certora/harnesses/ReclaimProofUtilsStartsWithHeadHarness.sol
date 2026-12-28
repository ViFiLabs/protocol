// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ReclaimProofUtils} from "src/lib/ReclaimProofUtils.sol";

// Stateless scene helper, never deployed: calls ReclaimProofUtils' startsWith on two strings as passed, and on a value
// against a head of it made from the value's second decoded copy, its length word lowered in place, so both texts'
// bytes are the call's own decoded copies, read by index, and no byte is copied or written from a literal.
contract ReclaimProofUtilsStartsWithHeadHarness {
    function startsWithPlain(string memory value, string memory prefix) external pure returns (bool) {
        return ReclaimProofUtils.startsWith(value, prefix);
    }

    // again is the value passed a second time; when cut is below its length, cut becomes its length, so the prefix is
    // the value's first cut bytes and the value is that prefix followed by the rest.
    function startsWithOwnHead(string memory value, string memory again, uint256 cut)
        external
        pure
        returns (bool answer, uint256 valueLen, uint256 prefixLen)
    {
        bytes memory b = bytes(again);
        if (cut < b.length) {
            assembly ("memory-safe") {
                mstore(b, cut)
            }
        }
        answer = ReclaimProofUtils.startsWith(value, again);
        valueLen = bytes(value).length;
        prefixLen = b.length;
    }
}
