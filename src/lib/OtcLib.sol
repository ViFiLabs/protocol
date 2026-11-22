// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {VARQMath} from "src/math/VARQMath.sol";
import {IOTCDesk} from "src/interfaces/core/IOTCDesk.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";

/// @notice The core's OTC desk. A forward fill sells parked FT for USDC into the hub; a reverse fill
/// buys FT into the parked books with hub dollars. Expansion and contraction try a fill first and send
/// the rest through VARQ
/// @dev Kept out of MetaVifi, which sits near the contract size limit. A fill prices at the oracle rate
/// plus the premium limit, the same rate the trigger compares against the supply ratio; the supply ratio
/// is never used as a price
library OtcLib {
    /// @notice The highest either parked-book floor may be: the whole genesis book, WAD
    uint256 internal constant MAX_OTC_FLOOR = 1e18;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The controls                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Sets the Allocator's premium limit over the oracle rate, WAD
    /// @dev Reverts on zero, since a zero premium would fill at the bare oracle rate, and above uint128
    function setLimit(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32 ccy,
        uint256 premiumLimit
    ) external {
        CoreLib.currency(currencies, ccy); // an unregistered id is refused by name
        if (premiumLimit == 0) revert MetaVifi.OtcPremiumNotPositive();
        if (premiumLimit > type(uint128).max) revert MetaVifi.OtcPremiumTooLarge(premiumLimit);
        // forge-lint: disable-next-line(unsafe-typecast) , the guard above proves the value fits uint128
        otcOf[ccy].premiumLimit = uint128(premiumLimit);
        emit IOTCDesk.OtcPremiumLimitSet(ccy, premiumLimit);
    }

    /// @notice Sets the Curator's two parked-book floors, as shares of each book's genesis level, WAD
    /// @dev Shares rather than levels, since the genesis books are recomputed per fill. Reverts above
    /// MAX_OTC_FLOOR. floorZR is recorded but does not bind: no fill moves the parked redemption tokens
    function setFloors(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32 ccy,
        uint256 floorZF,
        uint256 floorZR
    ) external {
        CoreLib.currency(currencies, ccy); // an unregistered id is refused by name
        if (floorZF > MAX_OTC_FLOOR) revert MetaVifi.OtcFloorTooHigh(floorZF, MAX_OTC_FLOOR);
        if (floorZR > MAX_OTC_FLOOR) revert MetaVifi.OtcFloorTooHigh(floorZR, MAX_OTC_FLOOR);
        // forge-lint: disable-next-line(unsafe-typecast) , the guard above proves the value fits uint128
        otcOf[ccy].floorZF = uint128(floorZF);
        // forge-lint: disable-next-line(unsafe-typecast) , the guard above proves the value fits uint128
        otcOf[ccy].floorZR = uint128(floorZR);
        emit IOTCDesk.OtcFloorsSet(ccy, floorZF, floorZR);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     The routing branch                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev _tryForward's working values, kept in memory to stay inside the stack limit of the
    /// unoptimized coverage build
    struct ForwardFillLocals {
        uint256 p;
        uint256 filled;
        uint256 fee;
        uint256 alphaShare;
        uint256 betaShare;
        uint256 liveShares;
        uint256 ftOut;
    }

    /// @dev _tryReverse's working values, kept in memory for the same reason
    struct ReverseFillLocals {
        uint256 p;
        uint256 filled;
        uint256 fee;
        uint256 alphaShare;
        uint256 betaShare;
        uint256 liveShares;
        uint256 usdcOut;
    }

    /// @notice The branch expansion tries first: fills as much of usdIn as the parked FT allows. Returns
    /// the USDC filled and the FT delivered; the core sends the rest through VARQ
    /// @dev Fills only when the fill rate gives more FT per USD than the supply ratio; equality does not
    /// fill. A zero return is a fall-through, not a refusal: no premium set, a stale rate, a pending oracle
    /// print, the trigger not crossed, or the parked FT at or below its floor. The fill never sells the parked FT below its
    /// floor. It books the fill and moves no tokens; the core collects and pays the whole swap once
    function tryForward(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32 ccy,
        uint256 usdIn
    ) external returns (uint256 filled, uint256 ftOut) {
        return _tryForward(otcOf, rentPerShare, currencies, ccy, usdIn);
    }

    /// @notice The forward branch for an exact-out expansion: fills as much of the FT target ftOut as the
    /// parked FT allows. Returns the USDC taken and the FT delivered, never more than ftOut
    /// @dev Asks the exact-in fill for the USDC that would deliver the whole target and lets its cap clip
    /// it. Any FT above ftOut returns to the parked books; OtcFilled reports the fill before that
    function tryForwardExactOut(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32 ccy,
        uint256 ftOut
    ) external returns (uint256 filled, uint256 otcFt) {
        uint256 premiumLimit = otcOf[ccy].premiumLimit;
        if (premiumLimit == 0) return (0, 0);
        DataTypes.Currency storage c = CoreLib.currency(currencies, ccy);
        // A rate the desk does not fill at falls to the normal path, as in _tryForward.
        if (_rateClosed(c, ccy)) return (0, 0);
        uint256 p = c.rateSource.rate(ccy) + premiumLimit;
        uint256 usdIn = VARQMath.grossUp(Math.mulDiv(ftOut, 1e6, p, Math.Rounding.Ceil), c.gamma);
        (filled, otcFt) = _tryForward(otcOf, rentPerShare, currencies, ccy, usdIn);
        if (otcFt > ftOut) {
            c.zF += otcFt - ftOut;
            otcFt = ftOut;
        }
    }

    function _tryForward(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32 ccy,
        uint256 usdIn
    ) private returns (uint256 filled, uint256 ftOut) {
        DataTypes.Currency storage c;
        ForwardFillLocals memory f;
        // Scoped so the trigger's and the cap's locals leave the stack before the booking call; the
        // unoptimized coverage build has no slot to spare for them.
        {
            DataTypes.OtcState storage o = otcOf[ccy];
            if (o.premiumLimit == 0) return (0, 0);

            c = CoreLib.currency(currencies, ccy);
            // The premium is over a fresh oracle rate with no newer print waiting; otherwise the fill falls
            // to the normal path.
            if (_rateClosed(c, ccy)) return (0, 0);
            f.p = c.rateSource.rate(ccy) + o.premiumLimit;
            if (f.p <= CoreLib.pR(c)) return (0, 0);

            // One raw USDC unit's worth of FT is held back over the floor as spare margin.
            uint256 held = _floorZF(c, o.floorZF) + f.p / 1e6;
            uint256 backed = c.zF > held ? c.zF - held : 0;
            uint256 cap = Math.mulDiv(Math.mulDiv(backed, 1e18, f.p), 1e18, 1e18 - c.gamma) / USDC_TO_WAD;

            f.filled = usdIn < cap ? usdIn : cap;
        }
        if (f.filled == 0) return (0, 0);

        _bookForward(c, rentPerShare, ccy, f);
        emit IOTCDesk.OtcFilled(ccy, true, msg.sender, f.p, usdIn, f.filled, f.ftOut, f.fee);
        return (f.filled, f.ftOut);
    }

    /// @dev Books a forward fill: the net USDC to the hub, the fee split between the vault and the
    /// Guarantors, and the FT out of the parked books, then checks supply did not move. Split from
    /// _tryForward for stack depth
    function _bookForward(
        DataTypes.Currency storage c,
        mapping(bytes32 => uint256) storage rentPerShare,
        bytes32 ccy,
        ForwardFillLocals memory f
    ) private {
        f.fee = Math.mulDiv(f.filled, c.gamma, 1e18, Math.Rounding.Ceil);
        (f.alphaShare, f.betaShare, f.liveShares) = CoreLib.splitFee(c, f.fee);
        f.ftOut = Math.mulDiv((f.filled - f.fee) * USDC_TO_WAD, f.p, 1e18);

        uint256 supplyBefore = c.ft.totalSupply();
        c.hU += f.filled - f.fee;
        c.qU += f.alphaShare;
        c.bU += f.betaShare;
        c.zF -= f.ftOut;
        CoreLib.accrueRent(rentPerShare, ccy, f.betaShare, f.liveShares);

        _assertSupplyUnchanged(c, ccy, supplyBefore);
    }

    /// @notice The branch contraction tries first: fills as much of fiatIn as the hub can pay. Returns the
    /// FT filled and the USDC owed; the core sends the rest through VARQ
    /// @dev Fills only when the fill rate is below the supply ratio. No floor limits it, since it only adds
    /// to the parked FT; the hub's dollars bound it. It books the fill and moves no tokens; the core
    /// collects the FT and pays the USDC with the rest of the swap
    function tryReverse(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32 ccy,
        uint256 fiatIn
    ) external returns (uint256 filled, uint256 usdcOut) {
        return _tryReverse(otcOf, rentPerShare, currencies, ccy, fiatIn);
    }

    /// @notice The reverse branch for an exact-out contraction: fills as much of the USDC target usdcOut as
    /// the hub can pay. Returns the FT taken and the USDC paid, never more than usdcOut
    /// @dev Asks the exact-in fill for the FT that would pay the whole target and lets the hub's cap clip
    /// it. Any USDC above usdcOut returns to the hub; OtcFilled reports the fill before that
    function tryReverseExactOut(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32 ccy,
        uint256 usdcOut
    ) external returns (uint256 filled, uint256 otcUsdc) {
        uint256 premiumLimit = otcOf[ccy].premiumLimit;
        if (premiumLimit == 0) return (0, 0);
        DataTypes.Currency storage c = CoreLib.currency(currencies, ccy);
        // A rate the desk does not fill at falls to the normal path, as in _tryForward.
        if (_rateClosed(c, ccy)) return (0, 0);
        uint256 p = c.rateSource.rate(ccy) + premiumLimit;
        uint256 fiatIn = Math.mulDiv(VARQMath.grossUp(usdcOut, c.gamma), p, 1e6, Math.Rounding.Ceil);
        (filled, otcUsdc) = _tryReverse(otcOf, rentPerShare, currencies, ccy, fiatIn);
        if (otcUsdc > usdcOut) {
            c.hU += otcUsdc - usdcOut;
            otcUsdc = usdcOut;
        }
    }

    function _tryReverse(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32 ccy,
        uint256 fiatIn
    ) private returns (uint256 filled, uint256 usdcOut) {
        DataTypes.Currency storage c;
        ReverseFillLocals memory f;
        // Scoped for the same reason as in _tryForward.
        {
            DataTypes.OtcState storage o = otcOf[ccy];
            if (o.premiumLimit == 0) return (0, 0);

            c = CoreLib.currency(currencies, ccy);
            // A rate the desk does not fill at falls to the normal path, as in _tryForward.
            if (_rateClosed(c, ccy)) return (0, 0);
            f.p = c.rateSource.rate(ccy) + o.premiumLimit;
            if (f.p >= CoreLib.pR(c)) return (0, 0);

            // The hub pays the gross, so its dollars bound the fill.
            uint256 cap = Math.mulDiv(f.p, c.hU, 1e6);
            f.filled = fiatIn < cap ? fiatIn : cap;
        }
        if (f.filled == 0) return (0, 0);

        _bookReverse(c, rentPerShare, ccy, f);
        emit IOTCDesk.OtcFilled(ccy, false, msg.sender, f.p, fiatIn, f.filled, f.usdcOut, f.fee);
        return (f.filled, f.usdcOut);
    }

    /// @dev Books a reverse fill: the FT into the parked books, the gross out of the hub and the fee split
    /// between the vault and the Guarantors, then checks supply did not move. Split from _tryReverse for
    /// stack depth
    function _bookReverse(
        DataTypes.Currency storage c,
        mapping(bytes32 => uint256) storage rentPerShare,
        bytes32 ccy,
        ReverseFillLocals memory f
    ) private {
        uint256 gross = Math.mulDiv(f.filled, 1e18, f.p) / USDC_TO_WAD;
        f.fee = Math.mulDiv(gross, c.gamma, 1e18, Math.Rounding.Ceil);
        (f.alphaShare, f.betaShare, f.liveShares) = CoreLib.splitFee(c, f.fee);
        f.usdcOut = gross - f.fee;

        uint256 supplyBefore = c.ft.totalSupply();
        c.zF += f.filled;
        c.hU -= gross;
        c.qU += f.alphaShare;
        c.bU += f.betaShare;
        CoreLib.accrueRent(rentPerShare, ccy, f.betaShare, f.liveShares);

        _assertSupplyUnchanged(c, ccy, supplyBefore);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Internals                         */
    /*.•°:°.´+˚.*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/

    /// @dev True when the desk must not fill: the rate is stale, or an accepted print is pending. A print
    /// counts as pending until a poke commits it, also after its deadline, so the desk never fills at a
    /// rate that a newer accepted print is about to replace
    function _rateClosed(DataTypes.Currency storage c, bytes32 ccy) private view returns (bool) {
        IRateSource source = c.rateSource;
        return source.isStale(ccy) || source.isPending(ccy);
    }

    /// @dev The parked FT a forward fill may not sell below: floorZF of the genesis parked FT, recomputed
    /// from the currency's registration parameters rather than stored
    function _floorZF(DataTypes.Currency storage c, uint256 floorZF) private view returns (uint256) {
        GenesisMath.Genesis memory g =
            GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer);
        return Math.mulDiv(floorZF, g.zF, 1e18);
    }

    /// @dev A fill's invariant check: it mints and burns no FT. That the parked FT stays backed is checked
    /// by the calling swap's own location check
    function _assertSupplyUnchanged(DataTypes.Currency storage c, bytes32 ccy, uint256 supplyBefore) private view {
        if (c.ft.totalSupply() != supplyBefore) revert MetaVifi.OtcFiatLocationInvariantViolated(ccy);
    }
}
