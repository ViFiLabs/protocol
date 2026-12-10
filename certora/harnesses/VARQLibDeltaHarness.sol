// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {VARQLib} from "src/lib/VARQLib.sol";

// VARQLib's two vpAMM swap legs on a scene of their own, over one free registry and PoolManager, so each runs its real
// body and settles against the PoolManager model; each function forwards its arguments unchanged.
contract VARQLibDeltaHarness {
    mapping(bytes32 => DataTypes.Currency) internal currencies;
    IPoolManager internal poolManager;

    // VARQLib.swapRForF is external; it runs by delegatecall on this contract's storage.
    function swapRForF(bytes32 id, uint256 rIn) external returns (uint256 fOut) {
        return VARQLib.swapRForF(poolManager, currencies[id], rIn);
    }

    // VARQLib.swapFForRExactOut is external; it runs by delegatecall on this contract's storage.
    function swapFForRExactOut(bytes32 id, uint256 rOut, uint256 maxFIn) external returns (uint256 fIn) {
        return VARQLib.swapFForRExactOut(poolManager, currencies[id], rOut, maxFIn);
    }

    // Reads of what the PoolManager keys this contract's open balances by; no arithmetic.
    function poolManagerAddress() external view returns (address) {
        return address(poolManager);
    }

    function vpammLeg0Of(bytes32 id) external view returns (address) {
        return V4Currency.unwrap(currencies[id].vpammKey.currency0);
    }

    function vpammLeg1Of(bytes32 id) external view returns (address) {
        return V4Currency.unwrap(currencies[id].vpammKey.currency1);
    }

    // Reads of the tokens VARQLib pays and takes by, and of the side it trades on; no arithmetic.
    function ftOf(bytes32 id) external view returns (address) {
        return address(currencies[id].ft);
    }

    function rtOf(bytes32 id) external view returns (address) {
        return address(currencies[id].rt);
    }

    function ftIsCurrency0Of(bytes32 id) external view returns (bool) {
        return currencies[id].ftIsCurrency0;
    }
}
