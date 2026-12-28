// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {WaterfallLib} from "src/lib/WaterfallLib.sol";
import {MetaVifi} from "src/MetaVifi.sol";

// WaterfallLib.absorbStage and WaterfallLib.absorbFriction on a scene of their own, over one free registry, so they
// run as their real bodies; the storage they read is this contract's, left free. The first entry runs the hub stage as
// MetaVifi._raise calls it, the stage fixed and the need forwarded unchanged; the second runs a payout's friction past
// the free float as MetaVifi._bookFriction calls it, the friction forwarded unchanged.
contract WaterfallLibAbsorbHarness {
    mapping(bytes32 => DataTypes.Currency) internal currencies;
    bytes32[] internal currencyIds;

    // WaterfallLib.absorbStage is external; it runs by delegatecall on this contract's storage.
    function absorbHubStage(uint256 need) external returns (uint256 taken) {
        return WaterfallLib.absorbStage(currencies, currencyIds, need, MetaVifi.VaultStage.HubUsd);
    }

    // WaterfallLib.absorbFriction is external; it runs by delegatecall on this contract's storage.
    function absorbFriction(uint256 friction) external returns (uint256 unmet) {
        return WaterfallLib.absorbFriction(currencies, currencyIds, friction);
    }

    // The registry's length and entries, so a rule can name the one registered id; no arithmetic.
    function currencyCount() external view returns (uint256) {
        return currencyIds.length;
    }

    function currencyIdAt(uint256 i) external view returns (bytes32) {
        return currencyIds[i];
    }

    // Reads of the storage the stage uses, so a rule sees each book before and after it; no arithmetic.
    function hubOf(bytes32 id) external view returns (uint256) {
        return currencies[id].hU;
    }

    function vaultFeeOf(bytes32 id) external view returns (uint256) {
        return currencies[id].qU;
    }

    function rentOf(bytes32 id) external view returns (uint256) {
        return currencies[id].bU;
    }

    function escrowOf(bytes32 id) external view returns (uint256) {
        return currencies[id].sU;
    }

    function isTerminated(bytes32 id) external view returns (bool) {
        return currencies[id].terminated;
    }
}
