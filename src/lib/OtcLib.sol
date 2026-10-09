// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {VARQMath} from "src/math/VARQMath.sol";
import {IOTCDesk} from "src/interfaces/core/IOTCDesk.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";

/// @notice Canon's OTC fills (rows P9/P10, `otc.md` section 3): the parked-fiat sell-down and
/// buy-back that the shared entry routes into when its conditions hold.
/// @dev The whole module lives here: the two settings, the trigger, the floors, the rows and the
/// fee legs. `MetaVifi` keeps the mapping, two thin setters and two branch lines, so the logic is
/// not on a contract that sits against EIP-170.
/// @dev A FILL PRICES AT THE EFFECTIVE FMR, which is `O_R + premiumLimit`: the rate the protocol
/// is willing to transact at, and the same number the trigger compares against `P_R`. Nothing here
/// reads `P_R` as a price.
library OtcLib {
    /// @notice The compiled ceiling on either parked-book floor: the most of the genesis book a
    /// floor may retain, WAD.
    /// @dev Canon leaves the cap range open (the ceiling pins at the sitting, `otc.md` section 8.3).
    /// 100% is the natural end: a floor at the whole genesis book is a dial that stops the
    /// sell-down, which is what `pause` is for. The E30/S09 arms are well inside it.
    uint256 internal constant MAX_OTC_FLOOR = 1e18;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The controls                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Sets the Allocator's premium limit, in `O_R`'s units.
    /// @dev Strictly positive, which is canon's one hard limit: a zero premium would route on
    /// `O_R` alone and hand the market the oracle rate.
    function setLimit(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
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

    /// @notice Sets the Curator's two parked-book floors, as fractions of each book's genesis
    /// level.
    /// @dev Fractions, not levels: the genesis books are recomputed per fill, so a stored level
    /// could only go stale. `MAX_OTC_FLOOR` is the compiled cap.
    /// @dev `floorZR` IS STORED BUT CANNOT BIND. Its level is `floorZR x genesis Z_R`, and canon's
    /// genesis has `Z_R = 0`, so the level is zero; and no fill moves `Z_R`. Canon keeps the dial,
    /// so the setter records it, but it bounds nothing until canon gives it a basis (`otc.md`
    /// section 8.3, docs#152).
    function setFloors(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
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

    /// @dev `_tryForward`'s working scalars, grouped so both halves keep them in memory rather
    /// than on the stack: the fee split, the ledger operands and the floors together are more
    /// slots than the EVM exposes, and the optimizer-off, `viaIR`-off build `forge coverage`
    /// compiles with cannot spill them for us.
    struct ForwardFillLocals {
        uint256 p;
        uint256 filled;
        uint256 fee;
        uint256 alphaShare;
        uint256 betaShare;
        uint256 liveShares;
        uint256 ftOut;
    }

    /// @dev `_tryReverse`'s working scalars, grouped for the reason `ForwardFillLocals` is.
    struct ReverseFillLocals {
        uint256 p;
        uint256 filled;
        uint256 fee;
        uint256 alphaShare;
        uint256 betaShare;
        uint256 liveShares;
        uint256 usdcOut;
    }

    /// @notice The branch `expansion` takes first: fill as much of a USD-in request as the parked
    /// fiat book admits, and return the part filled. The core sends the rest through ordinary
    /// expansion in the same call (D119).
    /// @dev THE TRIGGER IS STRICT AND DIRECTIONAL. A forward fill sells fiat to a fiat buyer, so it
    /// only helps when the FMR gives them more fiat per USD than `P_R`: `FMR > P_R`. Equality does
    /// not fill, which is canon's ruling rather than a rounding tie-break.
    /// @dev A ZERO RETURN IS A FALL-THROUGH, NOT A REFUSAL: no premium set, trigger not crossed,
    /// `Z_F` already at or below its floor, or nothing fillable. Every one of those is the normal
    /// path's business.
    /// @dev THE `Z_F` FLOOR IS THE CAP, NEVER A REVERT. A forward fill sells `Z_F`, so it is the
    /// one book this fill drains (`otc.md` section 5.3). The cap sells `Z_F` down only to
    /// `floorZF x genesis Z_F` and holds one raw USDC unit's worth of fiat back, which covers the
    /// fee's rounding, so the fill cannot cross it; a `Z_F` already at or below the floor caps at
    /// zero and does not route. `Z_R` does not move in a fill, so its floor is not read.
    /// @dev IT MOVES NO TOKENS. It books the row and returns `(filled, ftOut)`; the core collects
    /// the whole input through its caller's callback and delivers the whole output once, so the
    /// fiat leg leaves at the core's single transfer.
    function tryForward(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32 ccy,
        uint256 usdIn
    ) external returns (uint256 filled, uint256 ftOut) {
        return _tryForward(otcOf, rentPerShare, currencies, ccy, usdIn);
    }

    /// @notice The forward branch for an exact-out expansion (D124): fill as much of the FT target
    /// `ftOut` as the parked fiat book admits, and return the USD it took and the FT it delivers,
    /// never more than `ftOut`. The core sends the rest of the target through ordinary expansion.
    /// @dev It asks `tryForward`'s own fill for the USD that would deliver the whole target,
    /// `grossUp(ceil(ftOut*1e6/p))`, and lets the fill's cap clip it, so an exact-out fill is the
    /// exact-in fill at the same size. Unclipped, the fill delivers at least `ftOut`; the surplus
    /// of a wei or so returns to `Z_F` (D120), and `OtcFilled` records the fill before it.
    function tryForwardExactOut(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32 ccy,
        uint256 ftOut
    ) external returns (uint256 filled, uint256 otcFt) {
        uint256 premiumLimit = otcOf[ccy].premiumLimit;
        if (premiumLimit == 0) return (0, 0);
        MetaVifi.Currency storage c = CoreLib.currency(currencies, ccy);
        // A stale rate falls to the normal path, for `_tryForward`'s reason.
        if (c.rateSource.isStale(ccy)) return (0, 0);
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
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32 ccy,
        uint256 usdIn
    ) private returns (uint256 filled, uint256 ftOut) {
        MetaVifi.Currency storage c;
        ForwardFillLocals memory f;
        // The trigger and the cap are scoped: `o` and the cap's throwaway locals die here, so the
        // frame at the booking call carries only `c` and `f`. The optimizer-off, `viaIR`-off build
        // `forge coverage` compiles with has no slot to spare for them.
        {
            DataTypes.OtcState storage o = otcOf[ccy];
            if (o.premiumLimit == 0) return (0, 0);

            c = CoreLib.currency(currencies, ccy);
            // The premium is relative to a live O_R. On a stale rate the fill falls to the normal
            // path, as the mint does to lambda = 1.
            if (c.rateSource.isStale(ccy)) return (0, 0);
            f.p = c.rateSource.rate(ccy) + o.premiumLimit;
            if (f.p <= CoreLib.pR(c)) return (0, 0);

            // One raw USDC unit's worth of fiat is held back. It was needed while the fee floored,
            // whose residue of up to one raw unit could land the leg past the floor; the fee now
            // rounds up (#101), so the net never exceeds `cap*(1-gamma)` and this is spare margin.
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

    /// @dev `_tryForward`'s post-`filled` half: the fee split, the four ledger writes and the supply
    /// check. Split out so `_tryForward`'s frame is only the trigger and the cap, and this one
    /// carries its operands in a `ForwardFillLocals` rather than on the stack.
    function _bookForward(
        MetaVifi.Currency storage c,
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

    /// @notice The branch `contraction` takes first: fill as much of a fiat-in request through the
    /// parked book as the Hub can pay, when the FMR is strictly below `P_R` (the mirror trigger).
    /// The core sends the rest through ordinary contraction in the same call (D119).
    /// @dev IT MOVES NO TOKENS. The core collects the fiat through its caller's callback and pays
    /// the USD leg with the rest of the payout, idle first and the AYC venue for any shortfall
    /// (D110, amended 2026-09-27). This books the row.
    /// @dev NO FLOOR BLOCKS IT. Canon's floors stop a fill that would take a parked book below its
    /// floor (`otc.md` section 5.3), and this fill drains neither: it only raises `Z_F` and leaves
    /// `Z_R` where it was. So it fills even when `Z_F` is under its floor, and moves it back up.
    /// Only the Hub's cash bounds it.
    function tryReverse(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32 ccy,
        uint256 fiatIn
    ) external returns (uint256 filled, uint256 usdcOut) {
        return _tryReverse(otcOf, rentPerShare, currencies, ccy, fiatIn);
    }

    /// @notice The reverse branch for an exact-out contraction (D124): fill as much of the USDC
    /// target `usdcOut` as the Hub can pay, and return the fiat it took and the USDC it pays, never
    /// more than `usdcOut`. The core sends the rest of the target through ordinary contraction.
    /// @dev It asks `tryReverse`'s own fill for the fiat that would pay the whole target,
    /// `ceil(grossUp(usdcOut)*p/1e6)`, and lets the Hub's cap clip it. Unclipped, the fill pays at
    /// least `usdcOut`; the surplus of a raw unit or so returns to `H_U`, which paid it (D120).
    function tryReverseExactOut(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32 ccy,
        uint256 usdcOut
    ) external returns (uint256 filled, uint256 otcUsdc) {
        uint256 premiumLimit = otcOf[ccy].premiumLimit;
        if (premiumLimit == 0) return (0, 0);
        MetaVifi.Currency storage c = CoreLib.currency(currencies, ccy);
        // A stale rate falls to the normal path, for `_tryForward`'s reason.
        if (c.rateSource.isStale(ccy)) return (0, 0);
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
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32 ccy,
        uint256 fiatIn
    ) private returns (uint256 filled, uint256 usdcOut) {
        MetaVifi.Currency storage c;
        ReverseFillLocals memory f;
        // The trigger and the cap are scoped for the reason `_tryForward`'s are.
        {
            DataTypes.OtcState storage o = otcOf[ccy];
            if (o.premiumLimit == 0) return (0, 0);

            c = CoreLib.currency(currencies, ccy);
            // A stale rate falls to the normal path, for `_tryForward`'s reason.
            if (c.rateSource.isStale(ccy)) return (0, 0);
            f.p = c.rateSource.rate(ccy) + o.premiumLimit;
            if (f.p >= CoreLib.pR(c)) return (0, 0);

            // `x <= p*hU`: the Hub pays the gross, so its cash is the bound.
            uint256 cap = Math.mulDiv(f.p, c.hU, 1e6);
            f.filled = fiatIn < cap ? fiatIn : cap;
        }
        if (f.filled == 0) return (0, 0);

        _bookReverse(c, rentPerShare, ccy, f);
        emit IOTCDesk.OtcFilled(ccy, false, msg.sender, f.p, fiatIn, f.filled, f.usdcOut, f.fee);
        return (f.filled, f.usdcOut);
    }

    /// @dev `_tryReverse`'s post-`filled` half: the gross and fee, the four ledger writes and the
    /// supply check. Split out for the reason `_bookForward` is.
    function _bookReverse(
        MetaVifi.Currency storage c,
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

    /// @dev The `Z_F` floor LEVEL, `floorZF x genesis Z_F`: the fiat a forward fill may not sell
    /// below. Recomputed rather than stored, so a stored level cannot go stale; genesis is a pure
    /// function of the registration parameters the entry already carries.
    function _floorZF(MetaVifi.Currency storage c, uint256 floorZF) private view returns (uint256) {
        GenesisMath.Genesis memory g =
            GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer);
        return Math.mulDiv(floorZF, g.zF, 1e18);
    }

    /// @dev The P step for a fill, narrowed: no mint, no burn. The fill used to check the core's own
    /// fiat balance moved by exactly its fiat leg, but the leg now moves at the core's single
    /// transfer, and a whole-swap balance check in `MetaVifi` costs about 800 B that EIP-170 does
    /// not leave. What stays checkable here is that the fill issued nothing; that the parked book
    /// is backed is the door's own P step (`CoreLib.assertLocations`, #81).
    function _assertSupplyUnchanged(MetaVifi.Currency storage c, bytes32 ccy, uint256 supplyBefore) private view {
        if (c.ft.totalSupply() != supplyBefore) revert MetaVifi.OtcFiatLocationInvariantViolated(ccy);
    }
}
