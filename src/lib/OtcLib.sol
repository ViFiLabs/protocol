// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {GenesisMath} from "src/GenesisMath.sol";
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
    using SafeERC20 for IERC20;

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

    /// @notice The branch `expansion` takes: route a USD-in request through the parked fiat book
    /// when the conditions hold, else let the caller mint as usual.
    /// @dev THE TRIGGER IS STRICT AND DIRECTIONAL. A forward fill sells fiat to a fiat buyer, so it
    /// only helps when the FMR gives them more fiat per USD than `P_R`: `FMR > P_R`. Equality does
    /// not fill, which is canon's ruling rather than a rounding tie-break.
    /// @dev A ZERO RETURN IS A FALL-THROUGH, NOT A REFUSAL: no premium set, trigger not crossed,
    /// book at its floor, or nothing fillable. Every one of those is the normal path's business.
    function tryForward(
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32 ccy,
        IERC20 usdc,
        uint256 usdIn,
        address to
    ) external returns (bool routed, uint256 ftOut) {
        IMetaVifi.OtcState memory o = otcOf[ccy];
        if (o.premiumLimit == 0) return (false, 0);

        MetaVifi.Currency storage c = CoreLib.currency(currencies, ccy);
        uint256 p = c.rateSource.rate() + o.premiumLimit;
        if (p <= CoreLib.pR(c)) return (false, 0);

        (uint256 floorZFL, uint256 floorZRL) = _floors(c, o);
        uint256 backed = c.zF > floorZFL ? c.zF - floorZFL : 0;
        // One raw USDC unit's worth of fiat is held back: the fee's own floor leaves a residue of
        // up to one raw unit, which multiplies through `p` and could land the leg past the floor.
        uint256 slack = p / 1e6;
        backed = backed > slack ? backed - slack : 0;
        uint256 cap = Math.mulDiv(Math.mulDiv(backed, 1e18, p), 1e18, 1e18 - c.gamma) / USDC_TO_WAD;

        uint256 filled = usdIn < cap ? usdIn : cap;
        if (filled == 0) return (false, 0);

        uint256 fee = Math.mulDiv(filled, c.gamma, 1e18);
        (uint256 alphaShare, uint256 betaShare, uint256 shareSupply) = CoreLib.splitFee(c, fee);
        ftOut = Math.mulDiv((filled - fee) * USDC_TO_WAD, p, 1e18);

        uint256 supplyBefore = c.ft.totalSupply();
        uint256 heldBefore = c.ft.balanceOf(address(this));
        c.hU += filled - fee;
        c.qU += alphaShare;
        c.bU += betaShare;
        c.zF -= ftOut;
        CoreLib.accrueRent(rentPerShare, ccy, betaShare, shareSupply);

        usdc.safeTransferFrom(msg.sender, address(this), usdIn);
        if (usdIn > filled) usdc.safeTransfer(msg.sender, usdIn - filled);
        IERC20(address(c.ft)).safeTransfer(to, ftOut);

        _assertFiatLocation(c, ccy, supplyBefore, heldBefore, ftOut, false);
        if (c.zF < floorZFL || c.zR < floorZRL) revert MetaVifi.OtcFloorsViolated(ccy);

        emit IMetaVifi.OtcFilled(ccy, true, msg.sender, p, usdIn, filled, ftOut, fee);
        return (true, ftOut);
    }

    /// @notice The branch `contraction` takes: route a fiat-in request through the parked book when
    /// the FMR is strictly below `P_R` (the mirror trigger).
    /// @dev The USD leg is the CORE's to pay, not this library's: the payout may need topping up
    /// out of the AYC venue, which a library cannot reach. This books the row and moves the fiat.
    function tryReverse(
        mapping(bytes32 => IMetaVifi.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => MetaVifi.Currency) storage currencies,
        bytes32 ccy,
        uint256 fiatIn
    ) external returns (bool routed, uint256 usdcOut, uint256 fee) {
        IMetaVifi.OtcState memory o = otcOf[ccy];
        if (o.premiumLimit == 0) return (false, 0, 0);

        MetaVifi.Currency storage c = CoreLib.currency(currencies, ccy);
        uint256 p = c.rateSource.rate() + o.premiumLimit;
        if (p >= CoreLib.pR(c)) return (false, 0, 0);

        (uint256 floorZFL, uint256 floorZRL) = _floors(c, o);
        // `x <= p*hU`: the Hub pays the gross, so its cash is the bound.
        uint256 cap = Math.mulDiv(p, c.hU, 1e6);
        uint256 filled = fiatIn < cap ? fiatIn : cap;
        if (filled == 0) return (false, 0, 0);

        uint256 gross = Math.mulDiv(filled, 1e18, p) / USDC_TO_WAD;
        fee = Math.mulDiv(gross, c.gamma, 1e18);
        (uint256 alphaShare, uint256 betaShare, uint256 shareSupply) = CoreLib.splitFee(c, fee);
        usdcOut = gross - fee;

        uint256 supplyBefore = c.ft.totalSupply();
        uint256 heldBefore = c.ft.balanceOf(address(this));
        c.zF += filled;
        c.hU -= gross;
        c.qU += alphaShare;
        c.bU += betaShare;
        CoreLib.accrueRent(rentPerShare, ccy, betaShare, shareSupply);

        IERC20(address(c.ft)).safeTransferFrom(msg.sender, address(this), fiatIn);
        if (fiatIn > filled) IERC20(address(c.ft)).safeTransfer(msg.sender, fiatIn - filled);

        _assertFiatLocation(c, ccy, supplyBefore, heldBefore, filled, true);
        if (c.zF < floorZFL || c.zR < floorZRL) revert MetaVifi.OtcFloorsViolated(ccy);

        emit IMetaVifi.OtcFilled(ccy, false, msg.sender, p, fiatIn, filled, usdcOut, fee);
        return (true, usdcOut, fee);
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

    /// @dev The fiat twin of `_assertRLocation`, the P step for a fill: no mint, no burn, and the
    /// core's fiat balance moves by exactly the fill's fiat leg.
    function _assertFiatLocation(
        MetaVifi.Currency storage c,
        bytes32 ccy,
        uint256 supplyBefore,
        uint256 heldBefore,
        uint256 fiatLeg,
        bool inbound
    ) private view {
        if (c.ft.totalSupply() != supplyBefore) {
            revert MetaVifi.OtcFiatLocationInvariantViolated(ccy);
        }
        uint256 expected = inbound ? heldBefore + fiatLeg : heldBefore - fiatLeg;
        if (c.ft.balanceOf(address(this)) != expected) revert MetaVifi.OtcFiatLocationInvariantViolated(ccy);
    }
}
