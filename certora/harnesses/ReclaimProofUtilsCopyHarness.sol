// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ReclaimProofUtils} from "../munged/lib/ReclaimProofUtils.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

// Stateless scene helper, never deployed: the URL prefix check of the patched copy of ReclaimProofUtils, whose scheme
// test reads the prefix's first eight bytes as one masked word; a rule names a byte class from the same call.
contract ReclaimProofUtilsCopyHarness {
    function validUrlPrefix(string memory prefix) external pure returns (bool) {
        return ReclaimProofUtils.validUrlPrefix(prefix);
    }

    // The check's answer, the prefix's length, its first eight bytes as one number and its byte at j, all read from
    // the one memory copy the check was given: the eight bytes as the copy's scheme test reads them, from the first
    // word; a byte past the end reads as zero, so a read never reverts.
    function checkWithBytes(string memory prefix, uint256 j)
        external
        pure
        returns (bool admitted, uint256 len, uint64 head, uint8 atJ)
    {
        admitted = ReclaimProofUtils.validUrlPrefix(prefix);
        bytes memory b = bytes(prefix);
        len = b.length;
        head = uint64(bytes8(bytes32(b)));
        atJ = _byteAt(b, j);
    }

    function _byteAt(bytes memory b, uint256 i) private pure returns (uint8) {
        return i < b.length ? uint8(b[i]) : 0;
    }
}
