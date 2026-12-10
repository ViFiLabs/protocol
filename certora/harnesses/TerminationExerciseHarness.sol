// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {TerminationLibExerciseCopy} from "./TerminationLibExerciseCopy.sol";

// The termination's exercise leg on a scene of its own: this contract stands in for the core, holds the currency's
// books and burns its legs; the entry forwards its arguments unchanged and each read returns one field.
contract TerminationExerciseHarness {
    mapping(bytes32 => DataTypes.Currency) internal currencies;

    function exercise(bytes32 id, uint256 rate) external returns (uint256 rExercised, uint256 usdcToHub) {
        return TerminationLibExerciseCopy.exerciseStep(currencies[id], rate);
    }

    function escrowOf(bytes32 id) external view returns (uint256) {
        return currencies[id].sU;
    }

    function hubOf(bytes32 id) external view returns (uint256) {
        return currencies[id].hU;
    }

    function fiatTokenOf(bytes32 id) external view returns (address) {
        return address(currencies[id].ft);
    }

    function redemptionTokenOf(bytes32 id) external view returns (address) {
        return address(currencies[id].rt);
    }
}
