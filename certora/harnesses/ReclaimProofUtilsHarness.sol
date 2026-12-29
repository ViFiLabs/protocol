// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ReclaimProofUtils} from "src/lib/ReclaimProofUtils.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

// Stateless scene helper, never deployed: calls ReclaimProofUtils' URL prefix check on a string and returns, from the
// same call, the bytes a rule reads of it, so a rule can name a byte class without re-implementing the check.
contract ReclaimProofUtilsHarness {
    function validUrlPrefix(string memory prefix) external pure returns (bool) {
        return ReclaimProofUtils.validUrlPrefix(prefix);
    }

    // The check's answer, the prefix's length, its first eight bytes as one number and its byte at j, all read from
    // the one memory copy the check was given; a byte past the end reads as zero, so a read never reverts.
    function checkWithBytes(string memory prefix, uint256 j)
        external
        pure
        returns (bool admitted, uint256 len, uint64 head, uint8 atJ)
    {
        admitted = ReclaimProofUtils.validUrlPrefix(prefix);
        bytes memory b = bytes(prefix);
        len = b.length;
        head = (uint64(_byteAt(b, 0)) << 56) | (uint64(_byteAt(b, 1)) << 48) | (uint64(_byteAt(b, 2)) << 40)
            | (uint64(_byteAt(b, 3)) << 32) | (uint64(_byteAt(b, 4)) << 24) | (uint64(_byteAt(b, 5)) << 16)
            | (uint64(_byteAt(b, 6)) << 8) | uint64(_byteAt(b, 7));
        atJ = _byteAt(b, j);
    }

    function _byteAt(bytes memory b, uint256 i) private pure returns (uint8) {
        return i < b.length ? uint8(b[i]) : 0;
    }
}
