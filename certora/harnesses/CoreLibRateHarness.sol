// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {CoreLib} from "src/lib/CoreLib.sol";

// CoreLib.pR on a scene of its own, over one free currency mapping, so it runs as its real body; the two tokens it
// reads answer from the ERC20 model, and each function forwards its arguments unchanged.
contract CoreLibRateHarness {
    mapping(bytes32 => DataTypes.Currency) internal currencies;

    // CoreLib.pR is internal: the protocol rate the core reads for one currency.
    function pROf(bytes32 id) external view returns (uint256) {
        return CoreLib.pR(currencies[id]);
    }

    // Reads of the two token addresses pR reads, with no arithmetic.
    function ftOf(bytes32 id) external view returns (address) {
        return address(currencies[id].ft);
    }

    function rtOf(bytes32 id) external view returns (address) {
        return address(currencies[id].rt);
    }
}
