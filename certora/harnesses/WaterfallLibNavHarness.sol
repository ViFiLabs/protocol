// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {WaterfallLib} from "src/lib/WaterfallLib.sol";

// WaterfallLib's NAV sum on a scene of its own, over one free registry, so navWad runs as its real body; the storage
// it reads is this contract's, left free, and each getter reads one field with no arithmetic.
contract WaterfallLibNavHarness {
    mapping(bytes32 => DataTypes.Currency) internal currencies;
    bytes32[] internal currencyIds;
    uint256 internal aU;
    IPoolManager internal poolManager;

    // WaterfallLib.navWad is external; it runs by delegatecall on this contract's storage, as the core's _navWad does,
    // on its spot arm (atExitValue false).
    function navWad() external view returns (uint256) {
        return WaterfallLib.navWad(currencies, currencyIds, aU, poolManager, false);
    }

    function floatOf() external view returns (uint256) {
        return aU;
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

    function parkedFiatOf(bytes32 id) external view returns (uint256) {
        return currencies[id].zF;
    }

    function parkedRedemptionOf(bytes32 id) external view returns (uint256) {
        return currencies[id].zR;
    }

    function positionRedemptionOf(bytes32 id) external view returns (uint256) {
        return currencies[id].xR;
    }

    function isTerminated(bytes32 id) external view returns (bool) {
        return currencies[id].terminated;
    }

    function fiatTokenOf(bytes32 id) external view returns (address) {
        return address(currencies[id].ft);
    }

    function redemptionTokenOf(bytes32 id) external view returns (address) {
        return address(currencies[id].rt);
    }

    function currencyCount() external view returns (uint256) {
        return currencyIds.length;
    }

    // Zero past the end of the registry, so a read of an empty slot never reverts.
    function currencyAt(uint256 i) external view returns (bytes32) {
        return i < currencyIds.length ? currencyIds[i] : bytes32(0);
    }
}
