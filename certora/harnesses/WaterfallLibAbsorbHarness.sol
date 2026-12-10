// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {WaterfallLib} from "src/lib/WaterfallLib.sol";
import {MetaVifi} from "src/MetaVifi.sol";

// WaterfallLib.absorbStage on a scene of its own, over one free registry, so it runs as its real body; the storage it
// reads is this contract's, left free. Its one entry runs the hub stage as MetaVifi._raise calls it, the stage fixed
// and the need forwarded unchanged.
contract WaterfallLibAbsorbHarness {
    mapping(bytes32 => DataTypes.Currency) internal currencies;
    bytes32[] internal currencyIds;

    // WaterfallLib.absorbStage is external; it runs by delegatecall on this contract's storage.
    function absorbHubStage(uint256 need) external returns (uint256 taken) {
        return WaterfallLib.absorbStage(currencies, currencyIds, need, MetaVifi.VaultStage.HubUsd);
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
