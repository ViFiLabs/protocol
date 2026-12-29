// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {VARQLib} from "src/lib/VARQLib.sol";
import {VARQLibDeltaHarness} from "./VARQLibDeltaHarness.sol";

// VARQLibExitOutHarness with reads of every other field an exit from one pinned start reads, so its spec needs no
// storage hook. The contract keeps VARQLibExitOutHarness's name, so the exit-out slice's specs read it unchanged; a
// conf lists this file or the original, never both. The entry and the other getters are the original's.
contract VARQLibExitOutHarness is VARQLibDeltaHarness {
    mapping(bytes32 => DataTypes.OtcState) internal otcOf;
    mapping(bytes32 => uint256) internal rentPerShare;

    // VARQLib.contraction is external; it runs by delegatecall on this contract's storage.
    function contraction(bytes32 id, int256 amountSpecified, bytes calldata data)
        external
        returns (uint256 ftIn, uint256 usdcOut)
    {
        return VARQLib.contraction(otcOf, rentPerShare, currencies, poolManager, id, amountSpecified, data);
    }

    function sUOf(bytes32 id) external view returns (uint256) {
        return currencies[id].sU;
    }

    function qUOf(bytes32 id) external view returns (uint256) {
        return currencies[id].qU;
    }

    function bUOf(bytes32 id) external view returns (uint256) {
        return currencies[id].bU;
    }

    function zFOf(bytes32 id) external view returns (uint256) {
        return currencies[id].zF;
    }

    function gammaOf(bytes32 id) external view returns (uint256) {
        return currencies[id].gamma;
    }

    // The desk's reverse price, zero when the desk is off.
    function pRevOf(bytes32 id) external view returns (uint256) {
        return otcOf[id].pRev;
    }

    function alphaBpsOf(bytes32 id) external view returns (uint256) {
        return currencies[id].alphaBps;
    }

    function xROf(bytes32 id) external view returns (uint256) {
        return currencies[id].xR;
    }

    function zROf(bytes32 id) external view returns (uint256) {
        return currencies[id].zR;
    }

    function hUOf(bytes32 id) external view returns (uint256) {
        return currencies[id].hU;
    }

    function terminatedOf(bytes32 id) external view returns (bool) {
        return currencies[id].terminated;
    }

    // The vpAMM key's fields the pool's id is made from, beside its two currencies.
    function vpammFeeOf(bytes32 id) external view returns (uint24) {
        return currencies[id].vpammKey.fee;
    }

    function vpammTickSpacingOf(bytes32 id) external view returns (int24) {
        return currencies[id].vpammKey.tickSpacing;
    }

    function vpammHooksOf(bytes32 id) external view returns (address) {
        return address(currencies[id].vpammKey.hooks);
    }

    // The desk's record of the block, read by OtcLib from its own namespaced slot in this contract's storage.
    function deskSnapshotOf(bytes32 id) external view returns (DataTypes.OtcSnapshot memory) {
        return OtcLib.snapshotOf(id);
    }
}
