// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {TerminationLibCloseCopy} from "./TerminationLibCloseCopy.sol";

// The termination's close on a scene of its own: this contract stands in for the core and holds the currency's books;
// the entry forwards its arguments unchanged and each read returns one field.
contract TerminationCloseHarness {
    mapping(bytes32 => DataTypes.Currency) internal currencies;

    function close(bytes32 id, uint256 wF, uint256 aU, uint256 lockedD)
        external
        returns (uint256 vaultTake, uint256 newAU)
    {
        return TerminationLibCloseCopy.closeStep(currencies[id], wF, aU, lockedD);
    }

    function escrowOf(bytes32 id) external view returns (uint256) {
        return currencies[id].sU;
    }

    function hubOf(bytes32 id) external view returns (uint256) {
        return currencies[id].hU;
    }

    function vaultFeeOf(bytes32 id) external view returns (uint256) {
        return currencies[id].qU;
    }
}
