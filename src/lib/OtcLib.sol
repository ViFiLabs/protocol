// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {VARQMath} from "src/math/VARQMath.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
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
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32 ccy,
        uint256 premiumLimit
    ) external {
        CoreLib.currency(currencies, ccy); // an unregistered id is refused by name
        if (premiumLimit == 0) revert MetaVifi.OtcPremiumNotPositive();
        if (premiumLimit > type(uint128).max) revert MetaVifi.OtcPremiumTooLarge(premiumLimit);
        // forge-lint: disable-next-line(unsafe-typecast) , the guard above proves the value fits uint128
        otcOf[ccy].premiumLimit = uint128(premiumLimit);
        emit IMetaVifi.OtcPremiumLimitSet(ccy, premiumLimit);
    }

    /// @notice Sets the Curator's two parked-book floors, as fractions of the corridor's genesis
    /// book.
    /// @dev Fractions, not levels: the genesis books are recomputed per fill, so a stored level
    /// could only go stale. `MAX_OTC_FLOOR` is the compiled cap.
    function setFloors(
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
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
        emit IMetaVifi.OtcFloorsSet(ccy, floorZF, floorZR);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     The routing branch                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The branch `expansion` takes first: fill as much of a USD-in request as the parked
    /// fiat book admits, and return the part filled. The core sends the rest through ordinary
    /// expansion in the same call (D119).
    /// @dev THE TRIGGER IS STRICT AND DIRECTIONAL. A forward fill sells fiat to a fiat buyer, so it
    /// only helps when the FMR gives them more fiat per USD than `P_R`: `FMR > P_R`. Equality does
    /// not fill, which is canon's ruling rather than a rounding tie-break.
    /// @dev A ZERO RETURN IS A FALL-THROUGH, NOT A REFUSAL: no premium set, trigger not crossed,
    /// book at its floor, or nothing fillable. Every one of those is the normal path's business.
    /// @dev IT MOVES NO TOKENS. It books the row and returns `(filled, ftOut)`; the core collects
    /// the whole input through its caller's callback and delivers the whole output once, so the
    /// fiat leg leaves at the core's single transfer.
    function tryForward(
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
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
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32 ccy,
        uint256 ftOut
    ) external returns (uint256 filled, uint256 otcFt) {
        uint256 premiumLimit = otcOf[ccy].premiumLimit;
        if (premiumLimit == 0) return (0, 0);
        MetaVifi.Currency storage c = CoreLib.currency(currencies, ccy);
        uint256 p = c.rateSource.rate() + premiumLimit;
        uint256 usdIn = VARQMath.grossUp(Math.mulDiv(ftOut, 1e6, p, Math.Rounding.Ceil), c.gamma);
        (filled, otcFt) = _tryForward(otcOf, rentPerShare, currencies, ccy, usdIn);
        if (otcFt > ftOut) {
            c.zF += otcFt - ftOut;
            otcFt = ftOut;
        }
    }

    function _tryForward(
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32 ccy,
        uint256 usdIn
    ) private returns (uint256 filled, uint256 ftOut) {
        IMetaVifi.OtcState memory o = otcOf[ccy];
        if (o.premiumLimit == 0) return (0, 0);

        MetaVifi.Currency storage c = CoreLib.currency(currencies, ccy);
        uint256 p = c.rateSource.rate() + o.premiumLimit;
        if (p <= CoreLib.pR(c)) return (0, 0);

        (uint256 floorZFL, uint256 floorZRL) = _floors(c, o);
        uint256 backed = c.zF > floorZFL ? c.zF - floorZFL : 0;
        // One raw USDC unit's worth of fiat is held back: the fee's own floor leaves a residue of
        // up to one raw unit, which multiplies through `p` and could land the leg past the floor.
        uint256 slack = p / 1e6;
        backed = backed > slack ? backed - slack : 0;
        uint256 cap = Math.mulDiv(Math.mulDiv(backed, 1e18, p), 1e18, 1e18 - c.gamma) / USDC_TO_WAD;

        filled = usdIn < cap ? usdIn : cap;
        if (filled == 0) return (0, 0);

        uint256 fee = Math.mulDiv(filled, c.gamma, 1e18);
        (uint256 alphaShare, uint256 betaShare, uint256 shareSupply) = CoreLib.splitFee(c, fee);
        ftOut = Math.mulDiv((filled - fee) * USDC_TO_WAD, p, 1e18);

        uint256 supplyBefore = c.ft.totalSupply();
        c.hU += filled - fee;
        c.qU += alphaShare;
        c.bU += betaShare;
        c.zF -= ftOut;
        CoreLib.accrueRent(rentPerShare, ccy, betaShare, shareSupply);

        _assertSupplyUnchanged(c, ccy, supplyBefore);
        if (c.zF < floorZFL || c.zR < floorZRL) revert MetaVifi.OtcFloorsViolated(ccy);

        emit IMetaVifi.OtcFilled(ccy, true, msg.sender, p, usdIn, filled, ftOut, fee);
    }

    /// @notice The branch `contraction` takes first: fill as much of a fiat-in request through the
    /// parked book as the Hub can pay, when the FMR is strictly below `P_R` (the mirror trigger).
    /// The core sends the rest through ordinary contraction in the same call (D119).
    /// @dev IT MOVES NO TOKENS. The core collects the fiat through its caller's callback and pays
    /// the USD leg out of idle balance with the rest of the payout (D110). This books the row.
    function tryReverse(
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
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
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32 ccy,
        uint256 usdcOut
    ) external returns (uint256 filled, uint256 otcUsdc) {
        uint256 premiumLimit = otcOf[ccy].premiumLimit;
        if (premiumLimit == 0) return (0, 0);
        MetaVifi.Currency storage c = CoreLib.currency(currencies, ccy);
        uint256 p = c.rateSource.rate() + premiumLimit;
        uint256 fiatIn = Math.mulDiv(VARQMath.grossUp(usdcOut, c.gamma), p, 1e6, Math.Rounding.Ceil);
        (filled, otcUsdc) = _tryReverse(otcOf, rentPerShare, currencies, ccy, fiatIn);
        if (otcUsdc > usdcOut) {
            c.hU += otcUsdc - usdcOut;
            otcUsdc = usdcOut;
        }
    }

    function _tryReverse(
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32 ccy,
        uint256 fiatIn
    ) private returns (uint256 filled, uint256 usdcOut) {
        IMetaVifi.OtcState memory o = otcOf[ccy];
        if (o.premiumLimit == 0) return (0, 0);

        MetaVifi.Currency storage c = CoreLib.currency(currencies, ccy);
        uint256 p = c.rateSource.rate() + o.premiumLimit;
        if (p >= CoreLib.pR(c)) return (0, 0);

        (uint256 floorZFL, uint256 floorZRL) = _floors(c, o);
        // `x <= p*hU`: the Hub pays the gross, so its cash is the bound.
        uint256 cap = Math.mulDiv(p, c.hU, 1e6);
        filled = fiatIn < cap ? fiatIn : cap;
        if (filled == 0) return (0, 0);

        uint256 gross = Math.mulDiv(filled, 1e18, p) / USDC_TO_WAD;
        uint256 fee = Math.mulDiv(gross, c.gamma, 1e18);
        (uint256 alphaShare, uint256 betaShare, uint256 shareSupply) = CoreLib.splitFee(c, fee);
        usdcOut = gross - fee;

        uint256 supplyBefore = c.ft.totalSupply();
        c.zF += filled;
        c.hU -= gross;
        c.qU += alphaShare;
        c.bU += betaShare;
        CoreLib.accrueRent(rentPerShare, ccy, betaShare, shareSupply);

        _assertSupplyUnchanged(c, ccy, supplyBefore);
        if (c.zF < floorZFL || c.zR < floorZRL) revert MetaVifi.OtcFloorsViolated(ccy);

        emit IMetaVifi.OtcFilled(ccy, false, msg.sender, p, fiatIn, filled, usdcOut, fee);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Internals                         */
    /*.•°:°.´+˚.*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/

    /// @dev The two floor LEVELS, from the corridor's genesis book: `floor x genesis`, recomputed
    /// rather than stored, so a stored level cannot go stale. Genesis is a pure function of the
    /// registration parameters the entry already carries.
    /// @dev THE R BOOK IS MEASURED AGAINST `xR`, NOT `genesis zR`, AND THAT IS A RECORDED READING.
    /// Canon's phrase is `floor x genesis Z_R` and canon's own genesis has `Z_R = 0` ("X_R = S_R,
    /// all seeded", `GenesisMath`) - a literal reading gives a zero level and a dead dial. The R
    /// legs seeded at genesis are the pool's `X_R`, so that is the book measured; the sitting's
    /// `Z_R` basis is an open item (`otc.md` section 8.3, the values unswept).
    function _floors(MetaVifi.Currency storage c, IMetaVifi.OtcState memory o)
        private
        view
        returns (uint256 floorZFL, uint256 floorZRL)
    {
        GenesisMath.Genesis memory g =
            GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer);
        floorZFL = Math.mulDiv(o.floorZF, g.zF, 1e18);
        floorZRL = Math.mulDiv(o.floorZR, g.xR, 1e18);
    }

    /// @dev The P step for a fill, narrowed: no mint, no burn. The fill used to check the core's own
    /// fiat balance moved by exactly its fiat leg, but the leg now moves at the core's single
    /// transfer, and a whole-swap balance check in `MetaVifi` costs about 800 B that EIP-170 does
    /// not leave. What stays checkable here is that the fill issued nothing.
    function _assertSupplyUnchanged(MetaVifi.Currency storage c, bytes32 ccy, uint256 supplyBefore) private view {
        if (c.ft.totalSupply() != supplyBefore) revert MetaVifi.OtcFiatLocationInvariantViolated(ccy);
    }
}
