// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ReclaimProofUtils} from "src/lib/ReclaimProofUtils.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

// Stateless scene helper, never deployed: calls ReclaimProofUtils' startsWith on two strings and returns, from the
// same call, both lengths and both bytes at an index j, read by index from the memory copies startsWith compares.
contract ReclaimProofUtilsStartsWithHarness {
    function startsWithBytes(string memory value, string memory prefix, uint256 j)
        external
        pure
        returns (bool answer, uint256 valueLen, uint256 prefixLen, uint8 valueAtJ, uint8 prefixAtJ)
    {
        answer = ReclaimProofUtils.startsWith(value, prefix);
        bytes memory a = bytes(value);
        bytes memory b = bytes(prefix);
        valueLen = a.length;
        prefixLen = b.length;
        valueAtJ = _byteAt(a, j);
        prefixAtJ = _byteAt(b, j);
    }

    // A byte past the end reads as zero, so a read never reverts.
    function _byteAt(bytes memory b, uint256 i) private pure returns (uint8) {
        return i < b.length ? uint8(b[i]) : 0;
    }
}
