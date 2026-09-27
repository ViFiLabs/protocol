// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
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

    /// @dev `tryForward`'s working scalars, grouped so both halves keep them in memory rather
    /// than on the stack: the fee split, the ledger operands and the checkpoints together are
    /// more slots than the EVM exposes, and the optimizer-off, `viaIR`-off build `forge coverage`
    /// compiles with cannot spill them for us.
    struct ForwardFillLocals {
        uint256 p;
        uint256 filled;
        uint256 usdIn;
        uint256 floorZFL;
        uint256 floorZRL;
        uint256 fee;
        uint256 alphaShare;
        uint256 betaShare;
        uint256 shareSupply;
        uint256 ftOut;
        uint256 supplyBefore;
        uint256 heldBefore;
    }

    /// @dev `tryReverse`'s working scalars, grouped for the reason `ForwardFillLocals` is.
    struct ReverseFillLocals {
        uint256 p;
        uint256 filled;
        uint256 fiatIn;
        uint256 floorZFL;
        uint256 floorZRL;
        uint256 gross;
        uint256 fee;
        uint256 alphaShare;
        uint256 betaShare;
        uint256 shareSupply;
        uint256 usdcOut;
        uint256 supplyBefore;
        uint256 heldBefore;
    }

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
        MetaVifi.Currency storage c;
        ForwardFillLocals memory f;
        // The trigger and the cap are scoped: `o` and the cap local die here, so the frame at the
        // settle call carries only `c` and `f`. That is the one slot the optimizer-off, `viaIR`-off
        // build `forge coverage` compiles with does not have to spare.
        {
            IMetaVifi.OtcState memory o = otcOf[ccy];
            if (o.premiumLimit == 0) return (false, 0);
            c = CoreLib.currency(currencies, ccy);
            // The premium is relative to a live O_R. On a stale rate the fill falls to the normal
            // path, as the mint does to lambda = 1.
            if (c.rateSource.isStale(ccy)) return (false, 0);
            f.p = c.rateSource.rate(ccy) + o.premiumLimit;
            if (f.p <= CoreLib.pR(c)) return (false, 0);

            uint256 cap;
            (f.floorZFL, f.floorZRL, cap) = _floorsAndCap(c, o, f.p);
            f.filled = usdIn < cap ? usdIn : cap;
        }
        if (f.filled == 0) return (false, 0);

        f.usdIn = usdIn;

        return (true, _settleForward(c, rentPerShare, ccy, f, to, usdc));
    }

    /// @dev `tryForward`'s post-`filled` half: the fee split, the four ledger writes, the pull of
    /// `usdIn` and the push of `ftOut`, the fiat-location check, the floor check and the event.
    /// Split out so `tryForward`'s frame is only the trigger and the cap, and this one carries its
    /// inputs as a `ForwardFillLocals` pointer rather than as five stack slots - the tighter of the two
    /// frames is the one the optimizer-off, `viaIR`-off build `forge coverage` compiles with.
    function _settleForward(
        MetaVifi.Currency storage c,
        mapping(bytes32 => uint256) storage rentPerShare,
        bytes32 ccy,
        ForwardFillLocals memory f,
        address to,
        IERC20 usdc
    ) private returns (uint256 ftOut) {
        f.fee = Math.mulDiv(f.filled, c.gamma, 1e18);
        (f.alphaShare, f.betaShare, f.shareSupply) = CoreLib.splitFee(c, f.fee);
        f.ftOut = Math.mulDiv((f.filled - f.fee) * USDC_TO_WAD, f.p, 1e18);

        f.supplyBefore = c.ft.totalSupply();
        f.heldBefore = c.ft.balanceOf(address(this));
        c.hU += f.filled - f.fee;
        c.qU += f.alphaShare;
        c.bU += f.betaShare;
        c.zF -= f.ftOut;
        CoreLib.accrueRent(rentPerShare, ccy, f.betaShare, f.shareSupply);

        usdc.safeTransferFrom(msg.sender, address(this), f.usdIn);
        if (f.usdIn > f.filled) usdc.safeTransfer(msg.sender, f.usdIn - f.filled);
        IERC20(address(c.ft)).safeTransfer(to, f.ftOut);

        _assertFiatLocation(c, ccy, f.supplyBefore, f.heldBefore, f.ftOut, false);
        if (c.zF < f.floorZFL || c.zR < f.floorZRL) revert MetaVifi.OtcFloorsViolated(ccy);

        emit IMetaVifi.OtcFilled(ccy, true, msg.sender, f.p, f.usdIn, f.filled, f.ftOut, f.fee);
        return f.ftOut;
    }

    /// @dev This chain's floors and the forward fill's per-trade cap, in one place. The cap is the
    /// `Z_F` above its floor, less one raw USDC unit's worth of fiat: the fee's own floor leaves a
    /// residue of up to one raw unit, which multiplies through `p` and could land the leg past the
    /// floor. Grouped here so `tryForward`'s frame does not carry the two throwaway locals
    /// (`backed`, `slack`), which is the one slot too deep for the optimizer-off, `viaIR`-off build
    /// `forge coverage` compiles with.
    function _floorsAndCap(MetaVifi.Currency storage c, IMetaVifi.OtcState memory o, uint256 p)
        private
        view
        returns (uint256 floorZFL, uint256 floorZRL, uint256 cap)
    {
        (floorZFL, floorZRL) = _floors(c, o);
        uint256 backed = c.zF > floorZFL ? c.zF - floorZFL : 0;
        uint256 slack = p / 1e6;
        backed = backed > slack ? backed - slack : 0;
        cap = Math.mulDiv(Math.mulDiv(backed, 1e18, p), 1e18, 1e18 - c.gamma) / USDC_TO_WAD;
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
        MetaVifi.Currency storage c;
        ReverseFillLocals memory f;
        // The trigger and the cap are scoped for the reason `tryForward`'s are.
        {
            IMetaVifi.OtcState memory o = otcOf[ccy];
            if (o.premiumLimit == 0) return (false, 0, 0);
            c = CoreLib.currency(currencies, ccy);
            // A stale rate falls to the normal path, for `tryForward`'s reason.
            if (c.rateSource.isStale(ccy)) return (false, 0, 0);
            f.p = c.rateSource.rate(ccy) + o.premiumLimit;
            if (f.p >= CoreLib.pR(c)) return (false, 0, 0);

            (f.floorZFL, f.floorZRL) = _floors(c, o);
            // `x <= p*hU`: the Hub pays the gross, so its cash is the bound.
            uint256 cap = Math.mulDiv(f.p, c.hU, 1e6);
            f.filled = fiatIn < cap ? fiatIn : cap;
        }
        if (f.filled == 0) return (false, 0, 0);

        f.fiatIn = fiatIn;

        (usdcOut, fee) = _settleReverse(c, rentPerShare, ccy, f);
        return (true, usdcOut, fee);
    }

    /// @dev `tryReverse`'s post-`filled` half: the gross and fee, the four ledger writes, the pull
    /// of `fiatIn` and the refund of any surplus, the fiat-location check, the floor check and the
    /// event. Split out for the reason `_settleForward` is, with its inputs in a `ReverseFillLocals`.
    function _settleReverse(
        MetaVifi.Currency storage c,
        mapping(bytes32 => uint256) storage rentPerShare,
        bytes32 ccy,
        ReverseFillLocals memory f
    ) private returns (uint256 usdcOut, uint256 fee) {
        f.gross = Math.mulDiv(f.filled, 1e18, f.p) / USDC_TO_WAD;
        f.fee = Math.mulDiv(f.gross, c.gamma, 1e18);
        (f.alphaShare, f.betaShare, f.shareSupply) = CoreLib.splitFee(c, f.fee);
        f.usdcOut = f.gross - f.fee;

        f.supplyBefore = c.ft.totalSupply();
        f.heldBefore = c.ft.balanceOf(address(this));
        c.zF += f.filled;
        c.hU -= f.gross;
        c.qU += f.alphaShare;
        c.bU += f.betaShare;
        CoreLib.accrueRent(rentPerShare, ccy, f.betaShare, f.shareSupply);

        IERC20(address(c.ft)).safeTransferFrom(msg.sender, address(this), f.fiatIn);
        if (f.fiatIn > f.filled) IERC20(address(c.ft)).safeTransfer(msg.sender, f.fiatIn - f.filled);

        _assertFiatLocation(c, ccy, f.supplyBefore, f.heldBefore, f.filled, true);
        if (c.zF < f.floorZFL || c.zR < f.floorZRL) revert MetaVifi.OtcFloorsViolated(ccy);

        emit IMetaVifi.OtcFilled(ccy, false, msg.sender, f.p, f.fiatIn, f.filled, f.usdcOut, f.fee);
        (usdcOut, fee) = (f.usdcOut, f.fee);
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
