// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IVARQ} from "src/interfaces/core/IVARQ.sol";
import {IVARQCallback} from "src/interfaces/IVARQCallback.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {VARQMath} from "src/math/VARQMath.sol";
import {Errors} from "src/utils/Errors.sol";

// Byte-equal copies of src/lib/VARQLib.sol's declarations that VARQLib.forward's two branches reach, with VARQLib's
// import and `using` lines, so a rule can run one door of the expansion. Only the two entry functions below are new:
// each runs forward's own branch for its door, its lines verbatim. The copies are cut from the source text by a
// script; a change to the source's blocks is a rebuild.
library VARQLibExpansionCopy {
    using SafeERC20 for IERC20;
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    /// @notice Raw USDC units added to the exact-out expansion's sized input, so the executed swap still
    /// covers the FT target after rounding
    uint256 internal constant PAD = 1;

    /// @dev The inputs to the exact-out expansion sizing, each rounded against the swapper
    struct SizingLocals {
        uint256 rate; // the reference rate, WAD
        uint256 lam; // the funding rate, WAD
        uint256 budget; // the currency's headroom in WAD, 0 when lam is at or below 1e18
        uint256 sR; // the pre-trade redemption-token supply, WAD
        uint256 xR; // the vpAMM's virtual R reserve, rounded up
        uint256 yF; // the vpAMM's virtual F reserve, rounded down
    }

    // MS-VS-02's exact-in door: VARQLib.forward's exact-in branch (a negative amountSpecified), verbatim.
    function expansionExactInDoor(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id,
        int256 amountSpecified
    ) internal returns (uint256 filled, uint256 otcFt, uint256 rest) {
        if (amountSpecified >= 0) revert Errors.Core__ZeroAmount(); // not this door: zero and exact out refused
        uint256 usdcIn = _exactIn(amountSpecified);
        (filled, otcFt) = OtcLib.tryForward(otcOf, rentPerShare, currencies, poolManager, id, usdcIn);
        return (filled, otcFt, usdcIn - filled);
    }

    // MS-VS-02's exact-out door: VARQLib.forward's exact-out branch (a positive amountSpecified), verbatim.
    function expansionExactOutDoor(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id,
        int256 amountSpecified
    ) internal returns (uint256 filled, uint256 otcFt, uint256 rest) {
        if (amountSpecified <= 0) revert Errors.Core__ZeroAmount(); // not this door: zero and exact in refused
        // forge-lint: disable-next-line(unsafe-typecast) , the branch is positive, so the cast is exact
        uint256 ftOut = uint256(amountSpecified);
        (filled, otcFt) = OtcLib.tryForwardExactOut(otcOf, rentPerShare, currencies, poolManager, id, ftOut);
        if (otcFt < ftOut) rest = _usdcInForFtOut(poolManager, CoreLib.currency(currencies, id), id, ftOut - otcFt);
    }

    /// @dev The exact-in size of a negative amountSpecified. Refuses type(int256).min, whose negation
    /// would overflow
    function _exactIn(int256 amountSpecified) private pure returns (uint256) {
        if (amountSpecified == type(int256).min) revert Errors.Core__AmountSpecifiedOutOfRange();
        // forge-lint: disable-next-line(unsafe-typecast) , amountSpecified is negative and above type(int256).min here, so -amountSpecified is positive
        return uint256(-amountSpecified);
    }

    /// @dev The gross USDC whose VARQ leg yields at least ftOut of FT. Computed in closed form on the
    /// vpAMM's virtual reserves, every step rounded against the swapper, plus PAD
    function _usdcInForFtOut(IPoolManager poolManager, DataTypes.Currency storage c, bytes32 id, uint256 ftOut)
        private
        view
        returns (uint256)
    {
        SizingLocals memory s;
        s.rate = c.rateSource.rate(id); // the same read the mint makes later in this call
        s.lam = CoreLib.lambda(c, s.rate);
        s.budget = CoreLib.fundingBudget(c, s.lam);
        if (s.lam != 1e18) s.sR = c.rt.totalSupply();
        {
            PoolId pid = c.vpammKey.toId();
            (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(pid);
            uint128 liquidity = poolManager.getLiquidity(pid);
            // Virtual reserves from the pool's liquidity and price. R's side rounds up and F's side
            // down, both against the swapper.
            if (c.ftIsCurrency0) {
                s.yF = Math.mulDiv(liquidity, 1 << 96, sqrtPriceX96);
                s.xR = Math.mulDiv(liquidity, sqrtPriceX96, 1 << 96, Math.Rounding.Ceil);
            } else {
                s.xR = Math.mulDiv(liquidity, 1 << 96, sqrtPriceX96, Math.Rounding.Ceil);
                s.yF = Math.mulDiv(liquidity, sqrtPriceX96, 1 << 96);
            }
        }
        uint256 u = VARQMath.netForFtOut(ftOut, s.rate, s.lam, s.budget, s.sR, s.xR, s.yF);
        return VARQMath.grossUp(Math.ceilDiv(u, USDC_TO_WAD) + PAD, c.gamma);
    }
}
