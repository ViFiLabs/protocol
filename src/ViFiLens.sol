// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiLens} from "src/interfaces/IViFiLens.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MetaVifi, USDC_TO_WAD, EPSILON, BUFFER_FLOOR_DIVISOR} from "src/MetaVifi.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {ViFiLensStorage} from "src/ViFiLensStorage.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/*
__      ___ ______ _   _
\ \    / (_)  ____(_) | |
 \ \  / / _| |__   _  | |     ___ _ __  ___
  \ \/ / | |  __| | | | |    / _ \ '_ \/ __|
   \  /  | | |    | | | |___|  __/ | | \__ \
    \/   |_|_|    |_| |______\___|_| |_|___/
*/

/// @notice The read lens: named getters over the core's public functions. Writes nothing and assumes no
/// storage layout.
contract ViFiLens is ViFiLensStorage, IViFiLens {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    uint256 private constant Q96 = 1 << 96;
    constructor(MetaVifi _core) ViFiLensStorage(_core) {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  User facing Getter functions              */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IViFiLens
    function core() external view returns (MetaVifi) {
        return i_core;
    }

    /// @inheritdoc IViFiLens
    function version() external pure returns (string memory) {
        return "1.0.0";
    }

    /// @inheritdoc IViFiLens
    function float() external view returns (uint256) {
        return i_core.aU();
    }

    /// @inheritdoc IViFiLens
    function unreservedFloat() external view returns (uint256) {
        uint256 payableFloat = i_core.maxDraw();
        return payableFloat > i_core.aResU() ? payableFloat - i_core.aResU() : 0;
    }

    /// @inheritdoc IViFiLens
    function bufferFloor() external view returns (uint256) {
        return floatBufferFloor();
    }

    /// @inheritdoc IViFiLens
    function floatBufferFloor() public view returns (uint256) {
        return i_core.navL() / BUFFER_FLOOR_DIVISOR;
    }

    /// @inheritdoc IViFiLens
    function books(bytes32 id)
        external
        view
        returns (uint256 sU, uint256 hU, uint256 qU, uint256 bU, uint256 zF, uint256 zR)
    {
        DataTypes.Currency memory c = i_core.currency(id);
        return (c.sU, c.hU, c.qU, c.bU, c.zF, c.zR);
    }

    /// @inheritdoc IViFiLens
    function eU(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_core.currency(id);
        return c.sU + c.qU + c.bU + c.hU;
    }

    /// @inheritdoc IViFiLens
    function cU(bytes32 id) external view returns (uint256) {
        return _cU(i_core.currency(id));
    }

    /// @inheritdoc IViFiLens
    function oR(bytes32 id) external view returns (uint256) {
        return i_core.currency(id).rateSource.rate(id);
    }

    /// @inheritdoc IViFiLens
    function pR(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_core.currency(id);
        if (c.terminated) revert MetaVifi.CurrencyTerminated(id);
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
    }

    /// @inheritdoc IViFiLens
    function rho(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_core.currency(id);
        (uint160 sqrtPriceX96,,,) = i_core.poolManager().getSlot0(c.vpammKey.toId());
        uint256 priceX96 = Math.mulDiv(sqrtPriceX96, sqrtPriceX96, Q96);
        uint256 raw = Math.mulDiv(priceX96, 1e18, Q96); // amount1 per amount0, WAD
        return c.ftIsCurrency0 ? (1e36 / raw) : raw;
    }

    /// @inheritdoc IViFiLens
    function dMark(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_core.currency(id);
        if (c.terminated) return c.lockedD;
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply()) + _rho(c);
    }

    /// @inheritdoc IViFiLens
    function rr(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_core.currency(id);
        uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
        if (sR == 0) return type(uint256).max;
        return Math.mulDiv(c.sU, 1e18, sR);
    }

    /// @inheritdoc IViFiLens
    /// @dev Mirrors CoreLib.lambda, the rule a mint applies; change the two together.
    function lambda(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_core.currency(id);
        if (c.terminated) revert MetaVifi.CurrencyTerminated(id);
        return _lambda(c, c.rateSource.rate(id));
    }

    function _lambda(DataTypes.Currency memory c, uint256 rate) private view returns (uint256) {
        if (rate == 0) revert MetaVifi.ReferenceRateZero();
        uint256 sR = c.rt.totalSupply();
        uint256 fr = Math.mulDiv(Math.mulDiv(c.ft.totalSupply(), 1e18, sR), 1e18, rate); // unclamped funding rate
        if (fr > 1e18 && _cU(c) * USDC_TO_WAD <= Math.mulDiv(sR, EPSILON, 1e18)) return 1e18;
        return fr;
    }

    /// @dev The escrow above the redemption-token supply, USDC 6 dp. Zero once terminated, since the escrow
    /// then holds the holders' claim; reverts with the core's own error if the escrow is short.
    function _cU(DataTypes.Currency memory c) private view returns (uint256) {
        if (c.terminated) return 0;
        uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
        if (c.sU < sR) revert MetaVifi.HeadroomNegative(c.sU, sR);
        return c.sU - sR;
    }

    /// @dev The vpAMM spot price in fiat tokens per redemption token, WAD, from one slot0 read.
    function _rho(DataTypes.Currency memory c) private view returns (uint256) {
        (uint160 sqrtPriceX96,,,) = i_core.poolManager().getSlot0(c.vpammKey.toId());
        uint256 priceX96 = Math.mulDiv(sqrtPriceX96, sqrtPriceX96, Q96);
        uint256 raw = Math.mulDiv(priceX96, 1e18, Q96);
        return c.ftIsCurrency0 ? (1e36 / raw) : raw;
    }

    /// @inheritdoc IViFiLens
    /// @dev Mirrors OtcLib's observer and door checks as a read; change the three together.
    function otcDesk(bytes32 id) external view returns (DataTypes.OtcDeskView memory d) {
        DataTypes.Currency memory c = i_core.currency(id);
        if (c.terminated) revert MetaVifi.CurrencyTerminated(id);
        d.pFwd = i_core.otc(id).pFwd;
        d.pRev = i_core.otc(id).pRev;
        DataTypes.OtcSnapshot memory w = i_core.otcSnapshot(id);
        uint256 rho_ = _rho(c);
        d.sLive = Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply()) + rho_;
        // The first touch of a block records the street price and raises the mark; show the word as that touch
        // would leave it.
        bool inRange = d.sLive < OtcLib.SATURATED;
        // forge-lint: disable-next-line(unsafe-typecast) , only the low 32 bits of the block number are kept
        if (w.blockLow != uint32(block.number)) {
            // forge-lint: disable-next-line(unsafe-typecast) , the saturation test above proves the value fits uint96
            w.sBlock = inRange ? uint96(d.sLive) : uint96(OtcLib.SATURATED);
        }
        if (inRange && d.sLive > OtcLib.markEff(w.mark, w.markTime, c.gamma)) {
            // forge-lint: disable-next-line(unsafe-typecast) , the saturation test above proves the value fits uint96
            w.mark = uint96(d.sLive);
            // forge-lint: disable-next-line(unsafe-typecast) , timestamps are kept to 32 bits and differenced with wrap
            w.markTime = uint32(block.timestamp);
        }
        d.sBlock = w.sBlock;
        d.markEff = OtcLib.markEff(w.mark, w.markTime, c.gamma);
        {
            uint256 rate = c.rateSource.rate(id);
            d.mpLive = rate + Math.mulDiv(_lambda(c, rate), rho_, 1e18);
        }
        bool rateClosed = c.rateSource.isStale(id) || c.rateSource.isPending(id);
        d.fwdDoor = _door(d, c.gamma, true, rateClosed);
        d.revDoor = _door(d, c.gamma, false, rateClosed);
        d.reverseReopensAt = _reopenAt(d, w, c.gamma);
    }

    /// @dev The first check a door fails, in the order OtcLib runs them
    function _door(DataTypes.OtcDeskView memory d, uint256 gamma, bool forward, bool rateClosed)
        private
        view
        returns (DataTypes.OtcDoor)
    {
        uint256 price = forward ? d.pFwd : d.pRev;
        if (price == 0) return DataTypes.OtcDoor.Off;
        if (rateClosed) return DataTypes.OtcDoor.RateClosed;
        if (d.sBlock == OtcLib.SATURATED) return DataTypes.OtcDoor.Saturated;
        uint256 gap = d.sLive > d.sBlock ? d.sLive - d.sBlock : d.sBlock - d.sLive;
        if (gap * OtcLib.BPS > d.sBlock * OtcLib.TAU_BPS) return DataTypes.OtcDoor.Moved;
        if (d.sBlock < price) return DataTypes.OtcDoor.PriceAboveStreet;
        if (d.mpLive > d.sLive) return DataTypes.OtcDoor.Crossed;
        if (!forward && d.sBlock * 1e18 < d.markEff * (1e18 - gamma)) return DataTypes.OtcDoor.BelowMark;
        return DataTypes.OtcDoor.Open;
    }

    /// @dev The timestamp the decayed mark falls to what the block's street price accepts: now when it already
    /// does, the maximum when the fee is zero and the mark never decays
    function _reopenAt(DataTypes.OtcDeskView memory d, DataTypes.OtcSnapshot memory w, uint256 gamma)
        private
        view
        returns (uint256)
    {
        // The highest decayed mark the block's price accepts.
        uint256 accepted = Math.mulDiv(d.sBlock, 1e18, 1e18 - gamma);
        if (d.markEff <= accepted) return block.timestamp;
        if (gamma == 0) return type(uint256).max;
        uint256 age = _markAge(w.markTime);
        uint256 needed = Math.mulDiv(
            w.mark - accepted, 1e18 * OtcLib.MARK_DECAY_PERIOD, uint256(w.mark) * gamma, Math.Rounding.Ceil
        );
        return block.timestamp - age + needed;
    }

    /// @dev Seconds since the mark was raised, from the 32-bit timestamp with wrap
    function _markAge(uint32 markTime) private view returns (uint256 age) {
        unchecked {
            // forge-lint: disable-next-line(unsafe-typecast) , only the low 32 bits of the timestamp are kept
            age = uint32(block.timestamp) - markTime;
        }
    }

    /// @inheritdoc IViFiLens
    function isPausedGlobal() external view returns (bool) {
        return block.timestamp < i_core.pausedUntil();
    }

    /// @inheritdoc IViFiLens
    function isPaused(bytes32 id) external view returns (bool) {
        return block.timestamp < i_core.pausedUntil() || block.timestamp < i_core.pausedUntilOf(id);
    }
}
