// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IOracleZk} from "src/interfaces/IOracleZk.sol";

// Scene helper, never deployed: in one read of OracleZk's getter, the length of a currency's stored URL prefix and one
// 32-byte word of it, its bytes past the length zeroed and zero past the end. A rule then compares a prefix before and
// after a call by its length and any one word, and hashes nothing. The conf links zk to the scene's OracleZk.
contract OracleZkPrefixWordReader {
    IOracleZk public zk;

    function storedPrefixLengthAndWordAt(bytes32 currencyId, uint256 k)
        external
        view
        returns (uint256 len, bytes32 word)
    {
        (, string memory prefix,) = zk.proofRequests(currencyId);
        bytes memory b = bytes(prefix);
        len = b.length;
        if (k < (len + 31) / 32) {
            assembly ("memory-safe") {
                word := mload(add(add(b, 0x20), mul(k, 0x20)))
            }
            uint256 below = len - k * 32;
            if (below < 32) word &= bytes32(~(type(uint256).max >> (8 * below)));
        }
    }
}
