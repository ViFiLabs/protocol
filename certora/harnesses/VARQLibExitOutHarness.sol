// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {VARQLib} from "src/lib/VARQLib.sol";
import {VARQLibDeltaHarness} from "./VARQLibDeltaHarness.sol";

// VARQLib's contraction on the delta slice's registry and PoolManager, with the desk and rent maps it also takes, so
// the exact-out exit runs its real body; the entry forwards its arguments unchanged and the getters do no arithmetic.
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

    // The reverse door's price, zero when the door is off.
    function pRevOf(bytes32 id) external view returns (uint256) {
        return otcOf[id].pRev;
    }
}
