// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {Position} from "v4-core/src/libraries/Position.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {MintLib} from "src/lib/MintLib.sol";
import {VARQLib} from "src/lib/VARQLib.sol";

// MintLib.expansion and VARQLib.contraction on a scene of their own, over one free currency's storage, so a round trip
// runs their real bodies against the vpAMM curve model; each function forwards its arguments unchanged.
contract VARQCurveSliceHarness {
    using PoolIdLibrary for PoolKey;

    mapping(bytes32 => DataTypes.OtcState) internal otcOf;
    mapping(bytes32 => uint256) internal rentPerShare;
    mapping(bytes32 => DataTypes.Currency) internal currencies;
    IPoolManager internal poolManager;

    // The two library doors are external, so each runs by delegatecall on this contract's storage.
    function expansion(bytes32 id, int256 amount, address recipient) external returns (uint256 usdcIn, uint256 ftOut) {
        return MintLib.expansion(otcOf, rentPerShare, currencies, poolManager, id, amount, recipient);
    }

    function contraction(bytes32 id, int256 amountSpecified, bytes calldata data)
        external
        returns (uint256 ftIn, uint256 usdcOut)
    {
        return VARQLib.contraction(otcOf, rentPerShare, currencies, poolManager, id, amountSpecified, data);
    }

    // The protocol rate the doors read, fiat supply over redemption supply, WAD.
    function protocolRateOf(bytes32 id) external view returns (uint256) {
        return CoreLib.pR(currencies[id]);
    }

    // Reads of the registry entry and the PoolManager the doors use, with no arithmetic.
    function poolManagerOf() external view returns (address) {
        return address(poolManager);
    }

    function fiatTokenOf(bytes32 id) external view returns (address) {
        return address(currencies[id].ft);
    }

    function redemptionTokenOf(bytes32 id) external view returns (address) {
        return address(currencies[id].rt);
    }

    function rateSourceOf(bytes32 id) external view returns (address) {
        return address(currencies[id].rateSource);
    }

    function gammaOf(bytes32 id) external view returns (uint256) {
        return currencies[id].gamma;
    }

    function ftIsCurrency0Of(bytes32 id) external view returns (bool) {
        return currencies[id].ftIsCurrency0;
    }

    function isTerminated(bytes32 id) external view returns (bool) {
        return currencies[id].terminated;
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

    function forwardPriceOf(bytes32 id) external view returns (uint128) {
        return otcOf[id].pFwd;
    }

    function reversePriceOf(bytes32 id) external view returns (uint128) {
        return otcOf[id].pRev;
    }

    // The vpAMM key's fields, its pool id and the core's full-range position key, as CoreLib.priceFrame reads them.
    function vpammCurrency0Of(bytes32 id) external view returns (address) {
        return Currency.unwrap(currencies[id].vpammKey.currency0);
    }

    function vpammCurrency1Of(bytes32 id) external view returns (address) {
        return Currency.unwrap(currencies[id].vpammKey.currency1);
    }

    function vpammFeeOf(bytes32 id) external view returns (uint24) {
        return currencies[id].vpammKey.fee;
    }

    function vpammTickSpacingOf(bytes32 id) external view returns (int24) {
        return currencies[id].vpammKey.tickSpacing;
    }

    function vpammHooksOf(bytes32 id) external view returns (address) {
        return address(currencies[id].vpammKey.hooks);
    }

    function vpammPoolIdOf(bytes32 id) external view returns (bytes32) {
        return PoolId.unwrap(currencies[id].vpammKey.toId());
    }

    function vpammPositionKeyOf(bytes32 id) external view returns (bytes32) {
        (, int24 lower, int24 upper,,,) = CoreLib.priceFrame(poolManager, currencies[id].vpammKey);
        return Position.calculatePositionKey(address(this), lower, upper, bytes32(0));
    }
}
