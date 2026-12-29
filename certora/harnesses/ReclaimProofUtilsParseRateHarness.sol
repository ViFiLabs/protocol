// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ReclaimProofUtils} from "src/lib/ReclaimProofUtils.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

// Stateless scene helper, never deployed: calls ReclaimProofUtils' parseRate on a string and returns, from the same
// call, the rate, the text's length and its first three bytes, read by index from the memory copy parseRate reads;
// byteAt reads one byte of a text without parsing it, for a rule whose parse reverts.
contract ReclaimProofUtilsParseRateHarness {
    function parseRateHead(string memory text)
        external
        pure
        returns (uint256 rate, uint256 textLen, uint8 c0, uint8 c1, uint8 c2)
    {
        rate = ReclaimProofUtils.parseRate(text);
        bytes memory a = bytes(text);
        textLen = a.length;
        c0 = _byteAt(a, 0);
        c1 = _byteAt(a, 1);
        c2 = _byteAt(a, 2);
    }

    function byteAt(string memory text, uint256 j) external pure returns (uint256 textLen, uint8 textAtJ) {
        bytes memory a = bytes(text);
        textLen = a.length;
        textAtJ = _byteAt(a, j);
    }

    // The same read and the same parse on a one-byte text built here from a byte argument, never passed in as a string.
    function builtByteAt(uint8 c) external pure returns (uint256 textLen, uint8 textAt0) {
        bytes memory a = new bytes(1);
        a[0] = bytes1(c);
        textLen = a.length;
        textAt0 = _byteAt(a, 0);
    }

    function parseBuiltByte(uint8 c) external pure returns (uint256 rate) {
        bytes memory a = new bytes(1);
        a[0] = bytes1(c);
        rate = ReclaimProofUtils.parseRate(string(a));
    }

    // A three-byte text built here, read back byte by byte and parsed, so a probe reaches the parse's reads at the
    // unaligned indices 1 and 2.
    function builtThreeBytesAt(uint8 c0, uint8 c1, uint8 c2)
        external
        pure
        returns (uint256 textLen, uint8 b0, uint8 b1, uint8 b2)
    {
        bytes memory a = _builtThree(c0, c1, c2);
        textLen = a.length;
        b0 = _byteAt(a, 0);
        b1 = _byteAt(a, 1);
        b2 = _byteAt(a, 2);
    }

    function parseBuiltThreeBytes(uint8 c0, uint8 c1, uint8 c2) external pure returns (uint256 rate) {
        rate = ReclaimProofUtils.parseRate(string(_builtThree(c0, c1, c2)));
    }

    function _builtThree(uint8 c0, uint8 c1, uint8 c2) private pure returns (bytes memory a) {
        a = new bytes(3);
        a[0] = bytes1(c0);
        a[1] = bytes1(c1);
        a[2] = bytes1(c2);
    }

    // A byte past the end reads as zero, so a read never reverts.
    function _byteAt(bytes memory b, uint256 i) private pure returns (uint8) {
        return i < b.length ? uint8(b[i]) : 0;
    }
}
