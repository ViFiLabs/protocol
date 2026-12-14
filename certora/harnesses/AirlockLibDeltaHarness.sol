// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams} from "v4-core/src/types/PoolOperation.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {AirlockLib} from "src/lib/AirlockLib.sol";

// RETIRED: the vpAMM is a constant-product hook with its own reserve ledger, and AirlockLib no longer modifies a v4
// position, so this scene and the delta_slice rules that use it model code that is gone. Kept as a record of what was
// verified; a model of the hook is a follow-up.
//
// AirlockLib's four PoolManager traders on a scene of their own, over one free registry and PoolManager, so each runs
// its real body and settles against the PoolManager model; each function forwards its arguments unchanged.
contract AirlockLibDeltaHarness {
    using SafeERC20 for IERC20;

    mapping(bytes32 => DataTypes.Currency) internal currencies;
    IPoolManager internal poolManager;

    // AirlockLib keeps the genesis mint private (_mintvpAMM, which its registerCurrency runs), so this runs a
    // word-for-word copy of _mintvpAMM, _add, _modify and _pay in this contract's context, as the library's ran by
    // delegatecall in the core's; the copy holds only as long as it matches the library's text. The key and the token
    // order are the currency's own, as registerCurrency passes.
    function mintvpAMM(bytes32 id, uint256 ftLeg, uint256 rtLeg)
        external
        returns (uint128 liq, uint256 paid0, uint256 paid1)
    {
        DataTypes.Currency storage c = currencies[id];
        return _mintvpAMM(poolManager, c.vpammKey, c.ftIsCurrency0, ftLeg, rtLeg);
    }

    // AirlockLib._mintvpAMM, word for word.
    function _mintvpAMM(IPoolManager poolManager, PoolKey memory key, bool ftIsCurrency0, uint256 ftLeg, uint256 rtLeg)
        private
        returns (uint128 liq, uint256 paid0, uint256 paid1)
    {
        (,,, uint160 sqrtLower, uint160 sqrtUpper, uint160 sqrtPriceX96) = CoreLib.priceFrame(poolManager, key);

        (uint256 offer0, uint256 offer1) = ftIsCurrency0 ? (ftLeg, rtLeg) : (rtLeg, ftLeg);
        liq = LiquidityAmounts.getLiquidityForAmounts(sqrtPriceX96, sqrtLower, sqrtUpper, offer0, offer1);

        (paid0, paid1) = _add(poolManager, key, liq);
    }

    // AirlockLib._add, word for word.
    function _add(IPoolManager poolManager, PoolKey memory key, uint128 liq)
        private
        returns (uint256 paid0, uint256 paid1)
    {
        BalanceDelta delta = _modify(poolManager, key, int256(uint256(liq)));
        paid0 = uint256(uint128(-delta.amount0()));
        paid1 = uint256(uint128(-delta.amount1()));
        _pay(poolManager, key.currency0, paid0);
        _pay(poolManager, key.currency1, paid1);
    }

    // AirlockLib._modify, word for word.
    function _modify(IPoolManager poolManager, PoolKey memory key, int256 liquidityDelta)
        private
        returns (BalanceDelta delta)
    {
        (int24 lower, int24 upper) = CoreLib.fullRange(key.tickSpacing);
        (delta,) = poolManager.modifyLiquidity(
            key,
            ModifyLiquidityParams({
                tickLower: lower, tickUpper: upper, liquidityDelta: liquidityDelta, salt: bytes32(0)
            }),
            ""
        );
    }

    // AirlockLib._pay, word for word.
    function _pay(IPoolManager poolManager, V4Currency leg, uint256 amount) private {
        if (amount == 0) return;
        poolManager.sync(leg);
        IERC20(V4Currency.unwrap(leg)).safeTransfer(address(poolManager), amount);
        poolManager.settle();
    }

    // AirlockLib.pushvpAMM is external; it runs by delegatecall on this contract's storage.
    function pushvpAMM(bytes32 id, uint256 rIn, uint256 fIn) external returns (uint256 rPaid, uint256 fPaid) {
        return AirlockLib.pushvpAMM(poolManager, currencies[id], rIn, fIn);
    }

    // AirlockLib.pullvpAMM is external; it runs by delegatecall on this contract's storage.
    function pullvpAMM(bytes32 id, uint256 rWanted) external returns (uint256 rGot, uint256 fGot) {
        return AirlockLib.pullvpAMM(poolManager, currencies[id], rWanted);
    }

    // AirlockLib.removeDepth is external; it runs by delegatecall on this contract's storage.
    function removeDepth(bytes32 id, uint256 rOut) external returns (uint256 rExercised, uint256 usdcToHub) {
        return AirlockLib.removeDepth(currencies, poolManager, id, rOut);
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
}
