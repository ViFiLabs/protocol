// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {VARQLib} from "src/lib/VARQLib.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {VARQLibDeltaHarness} from "./VARQLibDeltaHarness.sol";

// VARQLibExitOutHarness with two more reads: the parked redemption tokens, and the root the exact-in exit sizes its
// buy-back from. The contract keeps VARQLibExitOutHarness's name, so the exit-out slice's specs read it unchanged; a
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

    function zROf(bytes32 id) external view returns (uint256) {
        return currencies[id].zR;
    }

    // The root VARQLib._exit computes for exitF fiat tokens in this state, before its whole-dollar cut: the same
    // ExitMath.optimalR call on the same CoreLib reads of the curve reserves and the rate.
    function exitRootOf(bytes32 id, uint256 exitF) external view returns (uint256) {
        DataTypes.Currency storage c = currencies[id];
        (uint256 xR, uint256 yF) = CoreLib.curveReserves(poolManager, c);
        return ExitMath.optimalR(exitF, xR, yF, CoreLib.pR(c));
    }
}
