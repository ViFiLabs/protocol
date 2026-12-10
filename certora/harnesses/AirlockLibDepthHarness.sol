// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {AirlockLib} from "src/lib/AirlockLib.sol";
import {CoreLib} from "src/lib/CoreLib.sol";

// AirlockLib's depth removal on a scene of its own, so its cap is checked over the real body. The storage it reads is
// this contract's, left free, the PoolManager is a free address, and each function forwards its arguments unchanged.
contract AirlockLibDepthHarness {
    mapping(bytes32 => DataTypes.Currency) internal currencies;
    IPoolManager internal poolManager;

    // AirlockLib.removeDepth is external, so it runs by delegatecall on this contract's storage.
    function removeDepth(bytes32 id, uint256 rOut) external returns (uint256 rExercised, uint256 usdcToHub) {
        return AirlockLib.removeDepth(currencies, poolManager, id, rOut);
    }

    // The body behind the core's residualDepth view, the cap the removal compares its pull with.
    function residualDepth(bytes32 id) external view returns (uint256) {
        return CoreLib.residualDepth(currencies, poolManager, id);
    }

    // The core's vpAMM position as token amounts, redemption tokens then fiat, read as the cap reads it.
    function poolReserves(bytes32 id) external view returns (uint256 xR, uint256 yF) {
        return CoreLib.reserves(poolManager, currencies[id]);
    }

    // Reads of the registry entry the removal uses, with no arithmetic.
    function fiatTokenOf(bytes32 id) external view returns (address) {
        return address(currencies[id].ft);
    }

    function redemptionTokenOf(bytes32 id) external view returns (address) {
        return address(currencies[id].rt);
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

    // Reads of the PoolManager and of the vpAMM key the pull takes its two legs from, with no arithmetic.
    function poolManagerOf() external view returns (address) {
        return address(poolManager);
    }

    function vpammCurrency0Of(bytes32 id) external view returns (address) {
        return Currency.unwrap(currencies[id].vpammKey.currency0);
    }

    function vpammCurrency1Of(bytes32 id) external view returns (address) {
        return Currency.unwrap(currencies[id].vpammKey.currency1);
    }

    function ftIsCurrency0Of(bytes32 id) external view returns (bool) {
        return currencies[id].ftIsCurrency0;
    }
}
