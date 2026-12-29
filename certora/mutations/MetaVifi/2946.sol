/* ── MUTATION MetaVifi #2946 ──────────────────────────────
 * @desc:   an expansion's mint charges its fee twice, so less of the caller's USDC mints.
 * @rules:  rcMvTheDeskCanPartlyFillAnExpansionAtOnePoint, rcMvAnExpansionWithTheDeskShutGivesTheVarqLegsFtAtOnePoint
 * @conf:   certora/confs/MetaVifi/MetaVifi_high_level/high_level_otc_opening_price_point.conf
 * @target: src/lib/MintLib.sol
 * Was:     (mint, :106) uint256 fee = Math.mulDiv(usdcIn, c.gamma, 1e18, Math.Rounding.Ceil); // on the gross input, rounded up
 * Now:     uint256 fee = Math.mulDiv(usdcIn, 2 * c.gamma, 1e18, Math.Rounding.Ceil);
 * ────────────────────────────────────────────────────────────────────*/
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IVARQ} from "src/interfaces/core/IVARQ.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {VARQLib} from "src/lib/VARQLib.sol";
import {AirlockLib} from "src/lib/AirlockLib.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The two doors that mint a VARQ pair into the parked books and then place it: expansion sells the
/// minted redemption tokens into the vpAMM, addDepth pushes both minted legs into the vpAMM position. Both
/// share one mint
/// @dev External library functions reached by delegatecall, so address(this) is the core and every write lands
/// in the core's storage. The core keeps every gate, the float, the token transfers and the invariant checks
/// that close each door; these functions carry only the effects between them. Neither writes the float.
/// Kept out of MetaVifi to keep it under the contract size limit
library MintLib {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    External functions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Runs an expansion's OTC leg, mints what OTC did not fill, and sells the minted redemption tokens
    /// into the vpAMM. Returns the gross USDC the caller owes and the FT to pay out, the OTC leg included
    /// @dev Reverts with Core__ZeroAmount on a zero amount. Moves no USDC and pays out no FT: the core collects the
    /// USDC through the caller's callback and pays the FT after this returns
    function expansion(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id,
        int256 amount,
        address recipient
    ) external returns (uint256 usdcIn, uint256 ftOut) {
        if (amount == 0) revert Errors.Core__ZeroAmount();
        DataTypes.Currency storage c = CoreLib.currency(currencies, id);

        (uint256 filled, uint256 otcFt, uint256 rest) =
            _forward(otcOf, rentPerShare, currencies, poolManager, id, amount);
        usdcIn = filled + rest;
        if (rest > 0) {
            (uint256 mintedF, uint256 mintedR,) = mint(currencies, rentPerShare, id, rest); // what OTC did not fill
            uint256 swapF = VARQLib.swapRForF(poolManager, c, mintedR);
            c.zR -= mintedR; // the minted redemption tokens leave the parked book for the pool
            c.zF += swapF; // the fiat tokens the pool swapped back
            ftOut = mintedF + swapF;
            c.zF -= ftOut; // paid out by the core after this returns
        }
        ftOut += otcFt;
        if (amount > 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , the branch is positive, so the cast is exact
            uint256 want = uint256(amount);
            if (ftOut < want) revert Errors.Core__ExactOutShortfall(ftOut, want);
            c.zF += ftOut - want; // the rounding surplus stays parked
            ftOut = want;
        }

        if (rest > 0) emit IVARQ.Expansion(id, recipient, rest, ftOut - otcFt);
    }

    /// @notice Mints a VARQ pair against usdcFromHub of id's hub and pushes it into the vpAMM position at the
    /// pool's own price. Returns the redemption and fiat tokens pooled, WAD
    /// @dev No gate of its own: MetaVifi.addDepth checks the hub, the cooldown and the NAV before the call, and
    /// the token locations and the NAV move after it
    function addDepth(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id,
        uint256 usdcFromHub
    ) external returns (uint256 rPooled, uint256 fPooled) {
        DataTypes.Currency storage c = currencies[id];
        OtcLib.observe(poolManager, currencies, id); // the mint below can move the street price

        // === LEG 1: mint to the parked books. The hub pays; the escrow and both parked books grow.
        c.hU -= usdcFromHub;
        (uint256 mintedF, uint256 mintedR) = mintLegs(c, id, usdcFromHub);

        // === LEG 2: the balanced push. It moves tokens the core already holds from the parked books
        // into the position at the pool's own price, so supply and the pool price do not change.
        (rPooled, fPooled) = AirlockLib.pushvpAMM(poolManager, c, mintedR, mintedF);
        c.zR -= rPooled;
        c.zF -= fPooled;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Internal functions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The user-funded mint behind expansion: takes the fee off usdcIn, books the two fee shares, and mints
    /// the net into id's parked books through mintLegs
    /// @dev The fee is charged here and not in mintLegs, which addDepth shares and which charges none. It is on
    /// the gross input and rounds in the protocol's favour; the escrow and the two fee books sum to usdcIn
    /// exactly. It moves no USDC: expansion's caller pays it afterwards through its callback
    function mint(
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        mapping(bytes32 => uint256) storage rentPerShare,
        bytes32 id,
        uint256 usdcIn
    ) internal returns (uint256 ftOut, uint256 rtOut, DataTypes.Currency storage c) {
        c = CoreLib.currency(currencies, id);
        uint256 fee = Math.mulDiv(usdcIn, 2 * c.gamma, 1e18, Math.Rounding.Ceil); // MUTATION: the mint takes the fee twice
        (uint256 alphaShare, uint256 betaShare, uint256 liveShares) = CoreLib.splitFee(c, fee);

        c.qU += alphaShare; // the vault's share
        c.bU += betaShare; // the Guarantors' share
        CoreLib.accrueRent(rentPerShare, id, betaShare, liveShares); // the same dollars, per live Guarantor share

        (ftOut, rtOut) = mintLegs(c, id, usdcIn - fee); // only the net input mints
    }

    /// @dev Mints a VARQ pair into id's parked books against usdcIn of new escrow, with no funding attached:
    /// expansion pays it from the caller and addDepth from the hub. The fiat leg is usdcIn at the oracle rate
    /// at every lambda. The redemption leg rounds down and resumes at par once the crossing or headroom
    /// limit binds. Headroom is derived from escrow and redemption supply, so it needs no separate credit
    /// @dev The budget is read before any effect, because the effects change what it reads. The two mints are
    /// the core's own tokens minted to itself, so they call out to nothing
    function mintLegs(DataTypes.Currency storage c, bytes32 id, uint256 usdcIn)
        internal
        returns (uint256 ftOut, uint256 rtOut)
    {
        uint256 rate = c.rateSource.rate(id); // the oracle rate, from the currency's own source
        uint256 deltaU = usdcIn * USDC_TO_WAD;
        ftOut = Math.mulDiv(deltaU, rate, 1e18); // the fiat leg, at the oracle rate whatever lambda is
        rtOut = CoreLib.fundedR(c, deltaU, CoreLib.lambda(c, rate)); // the redemption leg, scaled and capped

        c.sU += usdcIn;
        c.zR += rtOut;
        c.zF += ftOut;

        c.ft.mint(address(this), ftOut);
        c.rt.mint(address(this), rtOut);
    }

    /// @dev VARQLib.forward in a stack frame of its own: expansion runs out of stack without it in the
    /// unoptimized build forge coverage compiles
    function _forward(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 id,
        int256 amount
    ) private returns (uint256 filled, uint256 otcFt, uint256 rest) {
        return VARQLib.forward(otcOf, rentPerShare, currencies, poolManager, id, amount);
    }
}
