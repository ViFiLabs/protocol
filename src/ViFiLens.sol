// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiLens} from "src/interfaces/IViFiLens.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {MetaVifi, USDC_TO_WAD, EPSILON, BUFFER_FLOOR_DIVISOR, PULL_ROUNDINGS_PER_CURRENCY} from "src/MetaVifi.sol";
import {ViFiLensStorage} from "src/ViFiLensStorage.sol";
import {AirlockLib} from "src/lib/AirlockLib.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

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
    constructor(MetaVifi _metaVifi) ViFiLensStorage(_metaVifi) {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  User facing Getter functions              */
    /*.•°:°.´+˚.*°.˚:*.´•*.•°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IViFiLens
    function metaVifi() external view returns (MetaVifi) {
        return i_metaVifi;
    }

    /// @inheritdoc IViFiLens
    function version() external pure returns (string memory) {
        return "1.0.0";
    }

    /// @inheritdoc IViFiLens
    function float() external view returns (uint256) {
        return i_metaVifi.aU();
    }

    /// @inheritdoc IViFiLens
    function unreservedFloat() external view returns (uint256) {
        uint256 payableFloat = i_metaVifi.maxDraw();
        return payableFloat > i_metaVifi.aResU() ? payableFloat - i_metaVifi.aResU() : 0;
    }

    /// @inheritdoc IViFiLens
    function idleUSDC() external view returns (uint256) {
        return i_metaVifi.usdc().balanceOf(address(i_metaVifi));
    }

    /// @inheritdoc IViFiLens
    function bufferFloor() external view returns (uint256) {
        return floatBufferFloor();
    }

    /// @inheritdoc IViFiLens
    function floatBufferFloor() public view returns (uint256) {
        return i_metaVifi.navL() / BUFFER_FLOOR_DIVISOR;
    }

    /// @inheritdoc IViFiLens
    function books(bytes32 id)
        external
        view
        returns (uint256 sU, uint256 hU, uint256 qU, uint256 bU, uint256 zF, uint256 zR)
    {
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        return (c.sU, c.hU, c.qU, c.bU, c.zF, c.zR);
    }

    /// @inheritdoc IViFiLens
    function eU(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        return c.sU + c.qU + c.bU + c.hU;
    }

    /// @inheritdoc IViFiLens
    function cU(bytes32 id) external view returns (uint256) {
        return _cU(i_metaVifi.currency(id));
    }

    /// @inheritdoc IViFiLens
    function oR(bytes32 id) external view returns (uint256) {
        return i_metaVifi.currency(id).rateSource.rate(id);
    }

    /// @inheritdoc IViFiLens
    function pR(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        if (c.terminated) revert Errors.Core__CurrencyTerminated(id);
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
    }

    /// @inheritdoc IViFiLens
    function rho(bytes32 id) external view returns (uint256) {
        return _rho(i_metaVifi.currency(id));
    }

    /// @inheritdoc IViFiLens
    function dMark(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        if (c.terminated) return c.lockedD;
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply()) + _rho(c);
    }

    /// @inheritdoc IViFiLens
    function rr(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        uint256 sR = c.rt.totalSupply() / USDC_TO_WAD;
        if (sR == 0) return type(uint256).max;
        return Math.mulDiv(c.sU, 1e18, sR);
    }

    /// @inheritdoc IViFiLens
    function liquidCapacity(bytes32 id) external view returns (uint256) {
        return _liquidCapacity(i_metaVifi.currency(id));
    }

    /// @inheritdoc IViFiLens
    function liquidCapacityTotal() external view returns (uint256 total) {
        uint256 n = i_metaVifi.currencyCount();
        for (uint256 i = 0; i < n; i++) {
            total += _liquidCapacity(i_metaVifi.currency(i_metaVifi.currencyIds(i)));
        }
    }

    /// @inheritdoc IViFiLens
    /// @dev Mirrors the core's realization split: the loss past the vault claim over the live currencies'
    /// total capacity. TerminationLib computes the same split inline; change the two together.
    function realizationShare(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory target = i_metaVifi.currency(id); // reverts for an unregistered id
        (uint256 residual, uint256 vaultClaim, uint256 capacityTotal) = _booksAgainstBacking();
        if (residual <= vaultClaim) revert Errors.Core__ForcedRealizationNotRequired(residual, vaultClaim);

        uint256 need = residual - vaultClaim;
        if (capacityTotal == 0) revert Errors.Core__NoLiquidCapacity(need);
        return Math.mulDiv(need, _liquidCapacity(target), capacityTotal);
    }

    /// @dev The books the loss is read from: the residual past the backing and the vault's claim in front of it, USDC
    /// 6 dp, and the live currencies' liquid capacity. The claim leaves out the float reserved for a struck epoch,
    /// which no loss is written against
    function _booksAgainstBacking() private view returns (uint256 residual, uint256 vaultClaim, uint256 capacityTotal) {
        uint256 n = i_metaVifi.currencyCount();
        uint256 booked = i_metaVifi.aU() + i_metaVifi.tU();
        vaultClaim = i_metaVifi.aU() - i_metaVifi.aResU();
        for (uint256 i = 0; i < n; i++) {
            DataTypes.Currency memory c = i_metaVifi.currency(i_metaVifi.currencyIds(i));
            booked += c.sU + c.hU + c.qU + c.bU;
            if (c.terminated) continue;
            vaultClaim += c.hU + c.qU + _cU(c);
            capacityTotal += _liquidCapacity(c);
        }
        (uint256 aycValue,,) = i_metaVifi.aycStatus();
        uint256 backing = i_metaVifi.usdc().balanceOf(address(i_metaVifi)) + aycValue;
        residual = booked > backing ? booked - backing : 0;
    }

    /// @inheritdoc IViFiLens
    /// @dev Mirrors TerminationLib.lockBand and the refusals of its chosen-rate check; change them together.
    function terminationBand(bytes32 id)
        external
        view
        returns (uint256 minLockedD, uint256 spot, uint256 maxLockedD, bool lossPending, bool venueSilent)
    {
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        if (c.terminated) revert Errors.Core__CurrencyTerminated(id);
        minLockedD = Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
        spot = minLockedD + _rho(c);
        (uint256 xR, uint256 yF) = _reserves(c);
        uint256 wF = c.ft.totalSupply() - yF - c.zF;
        (, uint256 exitR) = ExitMath.tryOptimalR(wF, xR, yF, minLockedD);
        maxLockedD = exitR == 0 ? spot : Math.mulDiv(wF, 1e18, exitR, Math.Rounding.Ceil);
        (uint256 residual, uint256 vaultClaim,) = _booksAgainstBacking();
        lossPending = residual > vaultClaim + PULL_ROUNDINGS_PER_CURRENCY * i_metaVifi.currencyCount();
        (, address[] memory silent,) = i_metaVifi.aycStatus();
        for (uint256 i = 0; i < silent.length; i++) {
            if (i_metaVifi.aycMarked(silent[i]) != 0) venueSilent = true;
        }
    }

    /// @dev liquidCapacity over a registry entry, USDC 6 dp
    function _liquidCapacity(DataTypes.Currency memory c) private view returns (uint256) {
        if (c.terminated) return 0;
        (uint256 xR, uint256 yF) = _reserves(c);
        uint256 rate = Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
        return AirlockLib.capacityOf(c.zR, c.zF, rate, _depthAfterExit(c, xR, yF, rate), xR, yF);
    }

    /// @dev What removeDepth may still take, WAD: the pool's redemption leg less what one exit of all
    /// circulating fiat would buy from it
    function _depthAfterExit(DataTypes.Currency memory c, uint256 xR, uint256 yF, uint256 rate)
        private
        view
        returns (uint256)
    {
        uint256 sF = c.ft.totalSupply();
        uint256 deltaMaxR = ExitMath.optimalR(sF - yF - c.zF, xR, yF, rate);
        return xR > deltaMaxR ? xR - deltaMaxR : 0;
    }

    /// @dev The vpAMM's reserves, redemption tokens then fiat, WAD, as the pool's hook holds them
    function _reserves(DataTypes.Currency memory c) private view returns (uint256 xR, uint256 yF) {
        return CoreLib.reservesAt(c.vpammKey, c.ftIsCurrency0);
    }

    /// @inheritdoc IViFiLens
    /// @dev Mirrors CoreLib.lambda, the rule a mint applies; change the two together.
    function lambda(bytes32 id) external view returns (uint256) {
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        if (c.terminated) revert Errors.Core__CurrencyTerminated(id);
        return _lambda(c, c.rateSource.rate(id));
    }

    function _lambda(DataTypes.Currency memory c, uint256 rate) private view returns (uint256) {
        if (rate == 0) revert Errors.Core__ReferenceRateZero();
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
        if (c.sU < sR) revert Errors.Core__HeadroomNegative(c.sU, sR);
        return c.sU - sR;
    }

    /// @dev The vpAMM spot price in fiat tokens per redemption token, WAD, from the hook's price pair.
    function _rho(DataTypes.Currency memory c) private view returns (uint256) {
        return CoreLib.rhoAt(c.vpammKey, c.ftIsCurrency0);
    }

    /// @inheritdoc IViFiLens
    /// @dev Mirrors OtcLib's observer and door checks as a read; change the three together.
    function otcDesk(bytes32 id) external view returns (DataTypes.OtcDeskView memory d) {
        DataTypes.Currency memory c = i_metaVifi.currency(id);
        if (c.terminated) revert Errors.Core__CurrencyTerminated(id);
        d.pFwd = i_metaVifi.otc(id).pFwd;
        d.pRev = i_metaVifi.otc(id).pRev;
        DataTypes.OtcSnapshot memory w = i_metaVifi.otcSnapshot(id);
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
        pure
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
        return block.timestamp < i_metaVifi.pausedUntil();
    }

    /// @inheritdoc IViFiLens
    function isPaused(bytes32 id) external view returns (bool) {
        return block.timestamp < i_metaVifi.pausedUntil() || block.timestamp < i_metaVifi.pausedUntilOf(id);
    }
}
