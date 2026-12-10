// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IOracleZk} from "src/interfaces/IOracleZk.sol";

// Scene helper, never deployed: reads one 32-byte word of OracleZk's stored URL prefix through its getter, or of a
// string argument as calldata holds it, its bytes past the string's length zeroed and zero past the end, so a rule
// compares a stored prefix with the one handed in word by word, reads no byte by index and hashes nothing. The conf
// links zk to the scene's OracleZk.
contract OracleZkPrefixReader {
    IOracleZk public zk;

    function storedPrefixWordAt(bytes32 currencyId, uint256 k) external view returns (bytes32 word) {
        (, string memory prefix,) = zk.proofRequests(currencyId);
        bytes memory b = bytes(prefix);
        uint256 len = b.length;
        if (k < (len + 31) / 32) {
            assembly ("memory-safe") {
                word := mload(add(add(b, 0x20), mul(k, 0x20)))
            }
            word = _keepBelow(word, len - k * 32);
        }
    }

    function wordAt(string calldata s, uint256 k) external pure returns (bytes32 word) {
        uint256 len = bytes(s).length;
        if (k < (len + 31) / 32) {
            assembly {
                word := calldataload(add(s.offset, mul(k, 0x20)))
            }
            word = _keepBelow(word, len - k * 32);
        }
    }

    // The top r bytes of w, the rest zeroed, when fewer than 32 of its bytes lie below the length.
    function _keepBelow(bytes32 w, uint256 r) private pure returns (bytes32) {
        return r >= 32 ? w : w & bytes32(~(type(uint256).max >> (8 * r)));
    }
}
