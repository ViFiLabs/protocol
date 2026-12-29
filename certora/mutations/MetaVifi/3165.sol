/* ── MUTATION MetaVifi #3165 ──────────────────────────────
 * @desc:   the reverse fill buys fiat at the mint price, which a lower print lowers, not at the street price. The prover's example uses quotients the code cannot give; the break is shown on exact integers by two independent calculations.
 * @rules:  hlMvAnOtcRoundTripAcrossAPrintPaysOutNoMoreThanItTook, hlMvAnOtcRoundTripAcrossAnyPrintPaysOutNoMoreThanItTook
 * @conf:   certora/confs/MetaVifi/MetaVifi_otc_round_trip/otc_slice_round_trip_free_quotients.conf
 * @target: certora/munged/lib/OtcLib.sol
 * Was:     (_quote, :517) return sBlock > ob.sLive ? sBlock : ob.sLive;
 * Now:     return mintPrice;
 * ────────────────────────────────────────────────────────────────────*/
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {SignedMath} from "@openzeppelin/contracts/utils/math/SignedMath.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {VARQMath} from "src/math/VARQMath.sol";
import {IOTCDesk} from "src/interfaces/core/IOTCDesk.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";

/// @notice The core's OTC desk. A forward fill sells parked FT for USDC into the hub; a reverse fill
/// buys FT into the parked books with hub dollars. Expansion and contraction try a fill first and send
/// the rest through VARQ
/// @dev Kept out of MetaVifi, which sits near the contract size limit. A door opens on the street price the
/// core recorded at the block's first touch, against the Allocator's absolute door price. A fill clears at the
/// core's own prices, never at a posted price: the mint price for a forward fill and the street price for a
/// reverse one, each on the vault's side of the block and live values. The supply ratio is never used as a
/// price
/// @dev A fill is also clipped to the bound on the desk's effect on nav() that IOTCDesk describes
/// @dev The setters bound the desk's reach: the reverse door's price against the rate the core serves, the fee a door
/// needs, and how much the desk can sell or pay. None of these reads the oracle at fill time
library OtcLib {
    /// @notice The highest either parked-book floor may be: the whole genesis book, WAD
    uint256 internal constant MAX_OTC_FLOOR = 1e18;

    /// @notice The basis-point denominator: 10_000 bps is 100%
    uint256 internal constant BPS = 10_000;

    /// @notice How far the live street price may sit from the block's, in bps of the block's, before both
    /// doors shut for the call
    uint256 internal constant TAU_BPS = 10;

    /// @notice The time over which the reverse high-water mark falls by one fee, seconds
    uint256 internal constant MARK_DECAY_PERIOD = 7 days;

    /// @notice The setter refuses a non-zero price below the live street price over this divisor
    uint256 internal constant MIN_PRICE_DIVISOR = 2;

    /// @notice The lowest fee a currency may have while a door price is posted, WAD: 20 bps
    uint256 internal constant MIN_OTC_GAMMA = 0.002e18;

    /// @notice How many fees below its reference the reverse door's price may sit
    uint256 internal constant REVERSE_FEE_MULTIPLE = 4;

    /// @notice The most the desk may be able to sell or pay, in bps of the currency's provision: the parked FT above
    /// its floor valued at the opening street price, and the hub
    uint256 internal constant MAX_CAPACITY_BPS = 2_500;

    /// @notice The value the snapshot's street price saturates at; a door never fills against it
    uint256 internal constant SATURATED = type(uint96).max;

    /// @notice The most the desk's fills may move nav(), in bps of nav(): the standing effect of each
    /// currency's desk fills, and their sum over the live currencies, stay within plus or minus this
    uint256 internal constant NAV_CAP_BPS = 5;

    /// @dev Bit offsets of the observer word's four fields, low to high
    uint256 private constant MARK_SHIFT = 96;
    uint256 private constant BLOCK_SHIFT = 192;
    uint256 private constant TIME_SHIFT = 224;

    /// @dev Storage slots of MetaVifi's float, aU, and currency registry, currencyIds. The core's storage is
    /// append-only, so they never move; the library reads them to value the whole core the way nav() does
    uint256 internal constant FLOAT_SLOT = 0;
    uint256 internal constant CURRENCY_IDS_SLOT = 5;

    /// @dev The largest magnitude, WAD, the closed-form clip works with: 1e36 is a trillion trillion tokens, far
    /// above any supply, and keeps the squares in the discriminant inside 256 bits
    uint256 private constant ROOT_LIMIT = 1e36;

    /// @dev The 4 of the discriminant b^2 - 4ac and the 2 of the root's numerator and denominator
    int256 private constant QUADRATIC_FOUR = 4;
    uint256 private constant QUADRATIC_TWO = 2;

    /// @dev The most times a clipped fill is re-measured against the exact booking maths before the desk gives
    /// the fill up. The closed-form size sits under the edge in every state tried, so the passes are a safety net.
    /// The reverse top-edge search has no closed form and measures at most this many fills
    uint256 private constant REFINE_PASSES = 8;

    /// @dev What the top-edge search divides the far end's excess by after each step that moves the near end
    int256 private constant CHORD_EXCESS_DIVISOR = 2;

    // A linked library has no storage base to hold its state, so the namespaced struct sits here.
    /// @custom:storage-location erc7201:vifi.storage.OtcLib
    struct OtcStorage {
        mapping(bytes32 ccy => uint256 word) snapshotOf;
        mapping(bytes32 ccy => DataTypes.OtcNet net) netOf;
    }

    bytes32 internal constant OTC_STORAGE_LOCATION = // FV: the client's ERC-7201 expression written as its value
        0xb91a4c3394f57809fcba1049dbe01a6e074232363dd60fc9dce83113ac279400; // FV: erc7201("vifi.storage.OtcLib")

    /// @dev The observer's reads for one call, kept in memory to stay inside the stack limit of the
    /// unoptimized coverage build
    struct Observation {
        DataTypes.OtcSnapshot w; // the observer word, after this call's update
        uint256 sLive; // the live street price, WAD
        uint256 rho; // the live vpAMM price, WAD
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       The controls                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Sets the Allocator's two door prices, WAD
    /// @dev A non-zero price needs a fee of at least MIN_OTC_GAMMA and a rate that is fresh with no print pending. It
    /// may not sit below half the live street price. The reverse price may not sit below the rate the core serves
    /// plus the currency's opening premium, less REVERSE_FEE_MULTIPLE fees. A door's capacity may not exceed
    /// MAX_CAPACITY_BPS of the provision. Zero is always allowed. Never writes the observer word
    function setPrices(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 ccy,
        uint256 pFwd,
        uint256 pRev
    ) external {
        DataTypes.Currency storage c = CoreLib.currency(currencies, ccy); // an unregistered id is refused by name
        DataTypes.OtcState storage o = otcOf[ccy];
        if (pFwd != 0 || pRev != 0) _checkPost(poolManager, c, ccy, pFwd, pRev, o.floorZF);
        o.pFwd = SafeCast.toUint128(pFwd);
        o.pRev = SafeCast.toUint128(pRev);
        emit IOTCDesk.OtcPricesSet(ccy, pFwd, pRev);
    }

    /// @notice Sets the Curator's two parked-book floors, as shares of each book's genesis level, WAD
    /// @dev Shares rather than levels, since the genesis books are recomputed per fill. Reverts above
    /// MAX_OTC_FLOOR, and, while the forward door is posted, when the floor leaves more than MAX_CAPACITY_BPS of the
    /// provision to sell. floorZR is recorded but does not bind: no fill moves the parked redemption tokens
    function setFloors(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32 ccy,
        uint256 floorZF,
        uint256 floorZR
    ) external {
        DataTypes.Currency storage c = CoreLib.currency(currencies, ccy); // an unregistered id is refused by name
        if (floorZF > MAX_OTC_FLOOR) revert Errors.Core__OtcFloorTooHigh(floorZF, MAX_OTC_FLOOR);
        if (floorZR > MAX_OTC_FLOOR) revert Errors.Core__OtcFloorTooHigh(floorZR, MAX_OTC_FLOOR);
        if (otcOf[ccy].pFwd != 0) _checkForwardCapacity(c, floorZF);
        // forge-lint: disable-next-line(unsafe-typecast) , the guard above proves the value fits uint128
        otcOf[ccy].floorZF = uint128(floorZF);
        // forge-lint: disable-next-line(unsafe-typecast) , the guard above proves the value fits uint128
        otcOf[ccy].floorZR = uint128(floorZR);
        emit IOTCDesk.OtcFloorsSet(ccy, floorZF, floorZR);
    }

    /// @notice Refuses a Curator or Allocator call that has moved the desk past MAX_CAPACITY_BPS of the provision
    /// @dev Run after the call's effects, so the revert undoes them. The forward cap is checked while the forward
    /// price is posted and the parked FT is above zFBefore, the hub cap while the reverse price is posted and the
    /// call added hubAdded dollars to the hub. A call that raised neither is never refused
    function checkMove(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        bytes32 ccy,
        uint256 zFBefore,
        uint256 hubAdded
    ) external view {
        DataTypes.Currency storage c = CoreLib.currency(currencies, ccy); // an unregistered id is refused by name
        DataTypes.OtcState storage o = otcOf[ccy];
        if (o.pFwd != 0 && c.zF > zFBefore) _checkForwardCapacity(c, o.floorZF);
        if (o.pRev != 0 && hubAdded != 0) _checkHub(c, c.hU);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     The routing branch                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The core's standing at a fill, read once before the fill: nav(), the filling currency's desk effect
    /// and the other live currencies' summed effect, the filling currency's exit curve, and the band the fill
    /// may leave the effect in. Kept in memory to stay inside the stack limit of the unoptimized coverage build
    struct Standing {
        bool ok; // every live currency's effect is defined
        uint256 navUsdc; // nav() before the fill, USDC 6 dp
        int256 effect; // the filling currency's effect, USDC 6 dp
        int256 others; // the other live currencies' effects summed, USDC 6 dp
        int256 usdcNet; // the filling currency's net USDC booked by desk fills, USDC 6 dp
        uint256 circ; // the filling currency's circulating fiat, WAD
        uint256 xR; // its vpAMM virtual redemption-token reserve, WAD
        uint256 yF; // its vpAMM virtual fiat reserve, WAD
        uint256 pRate; // its protocol rate, WAD
        uint256 eBase; // the exit value of its circulating fiat without the desk's net sale, WAD
        int256 hi; // the highest effect a fill may leave, USDC 6 dp
        int256 lo; // the lowest effect a reverse fill may leave, USDC 6 dp
    }

    /// @dev One live currency's reading for Standing
    struct Reading {
        bool ok;
        uint256 equity; // the currency's equity at exit value, WAD
        int256 effect; // its desk effect, USDC 6 dp
        int256 usdcNet;
        uint256 circ;
        uint256 xR;
        uint256 yF;
        uint256 pRate;
        uint256 eBase;
    }

    /// @dev _fillForward's working values, kept in memory to stay inside the stack limit of the
    /// unoptimized coverage build
    struct ForwardFillLocals {
        uint256 p;
        uint256 filled;
        uint256 fee;
        uint256 alphaShare;
        uint256 betaShare;
        uint256 liveShares;
        uint256 ftOut;
        Standing s;
    }

    /// @dev _fillReverse's working values, kept in memory for the same reason
    struct ReverseFillLocals {
        uint256 p;
        uint256 filled;
        uint256 fee;
        uint256 alphaShare;
        uint256 betaShare;
        uint256 liveShares;
        uint256 usdcOut;
        Standing s;
    }

    /// @notice The branch expansion tries first: fills as much of usdIn as the parked FT allows. Returns
    /// the USDC filled and the FT delivered; the core sends the rest through VARQ
    /// @dev Runs the observer before anything else. A zero return is a fall-through, not a refusal: the door
    /// is off or shut, the parked FT is at or below its floor, or the desk's standing effect on nav() leaves no
    /// room. The fill never sells the parked FT below its floor, and is clipped to the standing room. It books
    /// the fill and moves no tokens; the core collects and pays the whole swap once
    function tryForward(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 ccy,
        uint256 usdIn
    ) external returns (uint256 filled, uint256 ftOut) {
        DataTypes.Currency storage c = CoreLib.currency(currencies, ccy);
        DataTypes.OtcState storage o = otcOf[ccy];
        uint256 p = _admit(poolManager, c, ccy, o.pFwd, true);
        if (p == 0) return (0, 0);
        ForwardFillLocals memory f;
        f.p = p;
        f.s = _standing(poolManager, currencies, ccy);
        return _fillForward(o, rentPerShare, c, ccy, usdIn, f);
    }

    /// @notice The forward branch for an exact-out expansion: fills as much of the FT target ftOut as the
    /// parked FT allows. Returns the USDC taken and the FT delivered, never more than ftOut
    /// @dev Asks the exact-in fill for the USDC that would deliver the whole target and lets its cap clip
    /// it. Any FT above ftOut returns to the parked books; OtcFilled reports the fill before that
    function tryForwardExactOut(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 ccy,
        uint256 ftOut
    ) external returns (uint256 filled, uint256 otcFt) {
        DataTypes.Currency storage c = CoreLib.currency(currencies, ccy);
        DataTypes.OtcState storage o = otcOf[ccy];
        uint256 p = _admit(poolManager, c, ccy, o.pFwd, true);
        if (p == 0) return (0, 0);
        uint256 usdIn = VARQMath.grossUp(Math.mulDiv(ftOut, 1e6, p, Math.Rounding.Ceil), c.gamma);
        ForwardFillLocals memory f;
        f.p = p;
        f.s = _standing(poolManager, currencies, ccy);
        (filled, otcFt) = _fillForward(o, rentPerShare, c, ccy, usdIn, f);
        if (otcFt > ftOut) {
            uint256 surplus = otcFt - ftOut;
            c.zF += surplus;
            otcFt = ftOut;
            // The surplus never left the books, so the desk sold ftOut of fiat for the whole fill.
            _recordNet(ccy, -SafeCast.toInt256(surplus), 0);
        }
    }

    function _fillForward(
        DataTypes.OtcState storage o,
        mapping(bytes32 => uint256) storage rentPerShare,
        DataTypes.Currency storage c,
        bytes32 ccy,
        uint256 usdIn,
        ForwardFillLocals memory f
    ) private returns (uint256 filled, uint256 ftOut) {
        if (!f.s.ok) return (0, 0);
        // Scoped so the cap's locals leave the stack before the booking call; the unoptimized coverage
        // build has no slot to spare for them.
        {
            // One raw USDC unit's worth of FT is held back over the floor as spare margin.
            uint256 held = _floorZF(c, o.floorZF) + f.p / 1e6;
            uint256 backed = c.zF > held ? c.zF - held : 0;
            uint256 cap = Math.mulDiv(Math.mulDiv(backed, 1e18, f.p), 1e18, 1e18 - c.gamma) / USDC_TO_WAD;

            f.filled = usdIn < cap ? usdIn : cap;
        }
        f.filled = _clipForward(f.s, c.gamma, f.p, f.filled);
        if (f.filled == 0) return (0, 0);

        _bookForward(c, rentPerShare, ccy, f);
        emit IOTCDesk.OtcFilled(ccy, true, msg.sender, f.p, usdIn, f.filled, f.ftOut, f.fee);
        return (f.filled, f.ftOut);
    }

    /// @dev Books a forward fill: the net USDC to the hub, the fee split between the vault and the
    /// Guarantors, and the FT out of the parked books, then checks supply did not move. Split from
    /// _fillForward for stack depth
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
        _recordNet(ccy, SafeCast.toInt256(f.ftOut), SafeCast.toInt256(f.filled - f.fee));
        CoreLib.accrueRent(rentPerShare, ccy, f.betaShare, f.liveShares);

        _assertSupplyUnchanged(c, ccy, supplyBefore);
    }

    /// @notice The branch contraction tries first: fills as much of fiatIn as the hub can pay. Returns the
    /// FT filled and the USDC owed; the core sends the rest through VARQ
    /// @dev Runs the observer before anything else. No floor limits the fill, since it only adds to the
    /// parked FT; the hub's dollars and the desk's standing room bound it. It books the fill and moves no
    /// tokens; the core collects the FT and pays the USDC with the rest of the swap
    function tryReverse(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 ccy,
        uint256 fiatIn
    ) external returns (uint256 filled, uint256 usdcOut) {
        DataTypes.Currency storage c = CoreLib.currency(currencies, ccy);
        uint256 p = _admit(poolManager, c, ccy, otcOf[ccy].pRev, false);
        if (p == 0) return (0, 0);
        ReverseFillLocals memory f;
        f.p = p;
        f.s = _standing(poolManager, currencies, ccy);
        return _fillReverse(rentPerShare, c, ccy, fiatIn, f);
    }

    /// @notice The reverse branch for an exact-out contraction: fills as much of the USDC target usdcOut as
    /// the hub can pay. Returns the FT taken and the USDC paid, never more than usdcOut
    /// @dev Asks the exact-in fill for the FT that would pay the whole target and lets the hub's cap clip
    /// it. Any USDC above usdcOut returns to the hub; OtcFilled reports the fill before that
    function tryReverseExactOut(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => uint256) storage rentPerShare,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 ccy,
        uint256 usdcOut
    ) external returns (uint256 filled, uint256 otcUsdc) {
        DataTypes.Currency storage c = CoreLib.currency(currencies, ccy);
        uint256 p = _admit(poolManager, c, ccy, otcOf[ccy].pRev, false);
        if (p == 0) return (0, 0);
        uint256 fiatIn = Math.mulDiv(VARQMath.grossUp(usdcOut, c.gamma), p, 1e6, Math.Rounding.Ceil);
        ReverseFillLocals memory f;
        f.p = p;
        f.s = _standing(poolManager, currencies, ccy);
        (filled, otcUsdc) = _fillReverse(rentPerShare, c, ccy, fiatIn, f);
        // The gross less the fee equals usdcOut exactly while a fiat unit is worth under a raw USDC unit, so this
        // branch does not run; it stays as the mirror of the forward trim
        if (otcUsdc > usdcOut) {
            uint256 surplus = otcUsdc - usdcOut;
            c.hU += surplus;
            otcUsdc = usdcOut;
            // The surplus went back to the hub, so the fill booked that much less out of it.
            _recordNet(ccy, 0, SafeCast.toInt256(surplus));
        }
    }

    function _fillReverse(
        mapping(bytes32 => uint256) storage rentPerShare,
        DataTypes.Currency storage c,
        bytes32 ccy,
        uint256 fiatIn,
        ReverseFillLocals memory f
    ) private returns (uint256 filled, uint256 usdcOut) {
        if (!f.s.ok) return (0, 0);
        // The hub pays the gross, so its dollars bound the fill.
        uint256 cap = Math.mulDiv(f.p, c.hU, 1e6);
        f.filled = fiatIn < cap ? fiatIn : cap;
        f.filled = _clipReverse(f.s, f.p, f.filled);
        if (f.filled == 0) return (0, 0);

        _bookReverse(c, rentPerShare, ccy, f);
        emit IOTCDesk.OtcFilled(ccy, false, msg.sender, f.p, fiatIn, f.filled, f.usdcOut, f.fee);
        return (f.filled, f.usdcOut);
    }

    /// @dev Books a reverse fill: the FT into the parked books, the gross out of the hub and the fee split
    /// between the vault and the Guarantors, then checks supply did not move. Split from _fillReverse for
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
        _recordNet(ccy, -SafeCast.toInt256(f.filled), -SafeCast.toInt256(gross));
        CoreLib.accrueRent(rentPerShare, ccy, f.betaShare, f.liveShares);

        _assertSupplyUnchanged(c, ccy, supplyBefore);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Observer and doors                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Records the street price at the first core touch of a block and raises the reverse mark
    /// @dev Called by the core paths that move the street price without an OTC entry, before they move it, so the
    /// block's price is the one before the move
    function observe(IPoolManager poolManager, mapping(bytes32 => DataTypes.Currency) storage currencies, bytes32 ccy)
        external
    {
        _observe(poolManager, CoreLib.currency(currencies, ccy), ccy);
    }

    /// @dev Runs the observer, then the door's checks. Returns the door's clearing price, WAD, or zero when it
    /// does not fill
    function _admit(IPoolManager poolManager, DataTypes.Currency storage c, bytes32 ccy, uint256 price, bool forward)
        private
        returns (uint256 p)
    {
        Observation memory ob = _observe(poolManager, c, ccy);
        return _quote(c, ccy, price, forward, ob);
    }

    /// @dev Records the street price at the first core touch of a block and raises the reverse mark. Runs first
    /// in every OTC entry, before any pool move and whatever the door prices are, so a swap earlier in the block
    /// cannot change what the block's price is taken as. Does not revert on a large street price: one that
    /// overflows the word saturates the snapshot, which shuts both doors for the block
    function _observe(IPoolManager poolManager, DataTypes.Currency storage c, bytes32 ccy)
        private
        returns (Observation memory ob)
    {
        ob.rho = CoreLib.rho(poolManager, c);
        ob.sLive = CoreLib.pR(c) + ob.rho;
        mapping(bytes32 => uint256) storage words = _store().snapshotOf;
        uint256 stored = words[ccy];
        ob.w = _unpack(stored);

        // forge-lint: disable-next-line(unsafe-typecast) , only the low 32 bits of the block number are kept
        uint32 blockNow = uint32(block.number);
        bool inRange = ob.sLive < SATURATED;
        if (ob.w.blockLow != blockNow) {
            // forge-lint: disable-next-line(unsafe-typecast) , the saturation test above proves the value fits uint96
            ob.w.sBlock = inRange ? uint96(ob.sLive) : uint96(SATURATED);
            ob.w.blockLow = blockNow;
        }
        if (inRange && ob.sLive > markEff(ob.w.mark, ob.w.markTime, c.gamma)) {
            // forge-lint: disable-next-line(unsafe-typecast) , the saturation test above proves the value fits uint96
            ob.w.mark = uint96(ob.sLive);
            // forge-lint: disable-next-line(unsafe-typecast) , timestamps are kept to 32 bits and differenced with wrap
            ob.w.markTime = uint32(block.timestamp);
        }
        uint256 packed = _pack(ob.w);
        if (packed != stored) words[ccy] = packed;
    }

    /// @dev A door's clearing price, WAD, or zero when it does not fill. The checks run in this order: the door's
    /// price is set, the rate is usable, the block's price did not saturate, the live street price is within
    /// TAU_BPS of the block's, the block's price is at or above the door's, the core is not crossed, and for the
    /// reverse door the block's price is above the decayed mark less one fee. The observer has already written
    /// this block's price, so the block's snapshot is always current here
    function _quote(DataTypes.Currency storage c, bytes32 ccy, uint256 price, bool forward, Observation memory ob)
        private
        view
        returns (uint256 p)
    {
        if (price == 0) return 0;
        IRateSource source = c.rateSource;
        // A rate that is stale, or has a newer accepted print waiting, is not one the desk fills at.
        if (source.isStale(ccy) || source.isPending(ccy)) return 0;
        uint256 sBlock = ob.w.sBlock;
        if (sBlock == SATURATED) return 0;
        uint256 gap = ob.sLive > sBlock ? ob.sLive - sBlock : sBlock - ob.sLive;
        if (gap * BPS > sBlock * TAU_BPS) return 0;
        if (sBlock < price) return 0;
        uint256 rate = source.rate(ccy);
        uint256 mintPrice = rate + Math.mulDiv(CoreLib.lambda(c, rate), ob.rho, 1e18);
        if (mintPrice > ob.sLive) return 0;

        if (!forward) {
            // The block's price must be within one fee of the decayed mark. The threshold rounds up, against the fill.
            uint256 floor =
                Math.mulDiv(markEff(ob.w.mark, ob.w.markTime, c.gamma), 1e18 - c.gamma, 1e18, Math.Rounding.Ceil);
            if (sBlock < floor) return 0;
            // The vault buys the fiat at the higher of the block and live prices.
            return mintPrice; // MUTATION: the mint price, not the street price
        }
        // The vault sells the fiat at the lowest of the block price, the live price and the mint price.
        p = sBlock < ob.sLive ? sBlock : ob.sLive;
        return p < mintPrice ? p : mintPrice;
    }

    /// @notice Returns the reverse high-water mark after decay, WAD
    /// @dev The mark falls linearly by the currency's fee over MARK_DECAY_PERIOD, from the time it was last
    /// raised, and floors at zero. Rounds up, so the door it gates opens no earlier than the exact value would
    function markEff(uint256 mark, uint32 markTime, uint256 gamma) internal view returns (uint256) {
        uint32 elapsed;
        unchecked {
            // forge-lint: disable-next-line(unsafe-typecast) , only the low 32 bits of the timestamp are kept
            elapsed = uint32(block.timestamp) - markTime; // 32-bit wrap, correct for gaps under 136 years
        }
        uint256 cut = Math.mulDiv(mark, gamma * elapsed, 1e18 * MARK_DECAY_PERIOD);
        return cut >= mark ? 0 : mark - cut;
    }

    /// @notice Returns the observer word for ccy
    function snapshotOf(bytes32 ccy) internal view returns (DataTypes.OtcSnapshot memory) {
        return _unpack(_store().snapshotOf[ccy]);
    }

    function _store() private pure returns (OtcStorage storage $) {
        bytes32 location = OTC_STORAGE_LOCATION;
        assembly {
            $.slot := location
        }
    }

    function _unpack(uint256 word) private pure returns (DataTypes.OtcSnapshot memory w) {
        // forge-lint: disable-next-line(unsafe-typecast) , each field is the low bits of the shifted word by design
        w.sBlock = uint96(word);
        // forge-lint: disable-next-line(unsafe-typecast) , each field is the low bits of the shifted word by design
        w.mark = uint96(word >> MARK_SHIFT);
        // forge-lint: disable-next-line(unsafe-typecast) , each field is the low bits of the shifted word by design
        w.blockLow = uint32(word >> BLOCK_SHIFT);
        // forge-lint: disable-next-line(unsafe-typecast) , each field is the low bits of the shifted word by design
        w.markTime = uint32(word >> TIME_SHIFT);
    }

    function _pack(DataTypes.OtcSnapshot memory w) private pure returns (uint256) {
        return uint256(w.sBlock) | (uint256(w.mark) << MARK_SHIFT) | (uint256(w.blockLow) << BLOCK_SHIFT)
            | (uint256(w.markTime) << TIME_SHIFT);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    The standing nav cap                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Reads the core the way nav() does, in one loop, with every live currency's desk effect: the net USDC
    /// its fills booked less the exit value its net fiat sold added, fees left out. ok is false when any live
    /// currency's effect cannot be computed. Sets the band the fill may leave the effect in
    function _standing(IPoolManager poolManager, mapping(bytes32 => DataTypes.Currency) storage currencies, bytes32 ccy)
        private
        view
        returns (Standing memory s)
    {
        bytes32[] storage ids = _currencyIds();
        mapping(bytes32 => DataTypes.OtcNet) storage nets = _store().netOf;
        uint256 total = _float() * USDC_TO_WAD;
        uint256 n = ids.length;
        for (uint256 i = 0; i < n; i++) {
            bytes32 id = ids[i];
            DataTypes.Currency storage cj = currencies[id];
            // nav() leaves a terminated currency out, and so does the cap
            if (cj.terminated) continue;
            Reading memory r = _read(poolManager, cj, nets[id]);
            if (!r.ok) return s;
            total += r.equity;
            if (id == ccy) {
                s.effect = r.effect;
                s.usdcNet = r.usdcNet;
                s.circ = r.circ;
                s.xR = r.xR;
                s.yF = r.yF;
                s.pRate = r.pRate;
                s.eBase = r.eBase;
            } else {
                s.others += r.effect;
            }
        }
        s.ok = true;
        s.navUsdc = total / USDC_TO_WAD;
        int256 cap = SafeCast.toInt256(Math.mulDiv(s.navUsdc, NAV_CAP_BPS, BPS));
        int256 sum = s.effect + s.others;
        s.hi = SignedMath.min(SignedMath.max(cap, s.effect), SignedMath.max(cap, sum) - s.others);
        s.lo = SignedMath.max(SignedMath.min(-cap, s.effect), SignedMath.min(-cap, sum) - s.others);
    }

    /// @dev One live currency's equity at exit value and desk effect. The equity is nav()'s own term for the
    /// currency, with the same rounding; a currency with no redemption supply has no exit value
    function _read(IPoolManager poolManager, DataTypes.Currency storage c, DataTypes.OtcNet storage net)
        private
        view
        returns (Reading memory r)
    {
        uint256 assets = (c.sU + c.hU + c.qU) * USDC_TO_WAD;
        r.usdcNet = net.usdc;
        if (c.rt.totalSupply() == 0) {
            r.ok = true;
            r.equity = assets;
            r.effect = net.usdc;
            return r;
        }
        (, uint256 pooledF) = CoreLib.reserves(poolManager, c);
        uint256 supply = c.ft.totalSupply();
        if (supply < pooledF + c.zF) return r;
        r.circ = supply - pooledF - c.zF;
        (r.xR, r.yF) = CoreLib.curveReserves(poolManager, c);
        r.pRate = CoreLib.pR(c);
        (bool okNow, uint256 eNow) = _exitAt(r.circ, r.xR, r.yF, r.pRate);
        if (!okNow) return r;
        // The circulating fiat the core would have had if the desk had never sold
        int256 base = SafeCast.toInt256(r.circ) - int256(net.fiat);
        if (base < 0) return r;
        r.eBase = eNow;
        if (net.fiat != 0) {
            bool okBase;
            (okBase, r.eBase) = _exitAt(SafeCast.toUint256(base), r.xR, r.yF, r.pRate);
            if (!okBase) return r;
        }
        r.equity = assets > eNow ? assets - eNow : 0;
        r.effect = net.usdc - (SafeCast.toInt256(eNow) - SafeCast.toInt256(r.eBase)) / SafeCast.toInt256(USDC_TO_WAD);
        r.ok = true;
    }

    /// @dev The gross dollars an exit of circ fiat would redeem, rounded up to USDC precision as nav() rounds
    /// it. ok is false where the exit cannot be sized
    function _exitAt(uint256 circ, uint256 xR, uint256 yF, uint256 pRate)
        private
        pure
        returns (bool ok, uint256 value)
    {
        (bool solved, uint256 r) = ExitMath.tryOptimalR(circ, xR, yF, pRate);
        if (!solved) return (false, 0);
        return (true, Math.ceilDiv(r, USDC_TO_WAD) * USDC_TO_WAD);
    }

    /// @dev The currency's effect after a forward fill of filled USDC at price p, from the exact booking
    /// arithmetic. A forward fill adds the net USDC to the hub and puts the fiat it pays out into circulation
    function _afterForward(Standing memory s, uint256 gamma, uint256 p, uint256 filled)
        private
        pure
        returns (bool ok, int256 d)
    {
        uint256 net = filled - Math.mulDiv(filled, gamma, 1e18, Math.Rounding.Ceil);
        uint256 ftOut = Math.mulDiv(net * USDC_TO_WAD, p, 1e18);
        uint256 eAfter;
        (ok, eAfter) = _exitAt(s.circ + ftOut, s.xR, s.yF, s.pRate);
        if (!ok) return (false, 0);
        d = s.usdcNet + SafeCast.toInt256(net) - (SafeCast.toInt256(eAfter) - SafeCast.toInt256(s.eBase))
            / SafeCast.toInt256(USDC_TO_WAD);
    }

    /// @dev The currency's effect after a reverse fill of filled fiat at price p. A reverse fill pays the gross
    /// out of the hub and takes the fiat out of circulation
    function _afterReverse(Standing memory s, uint256 p, uint256 filled) internal pure returns (bool ok, int256 d) {
        if (filled > s.circ) return (false, 0);
        uint256 gross = Math.mulDiv(filled, 1e18, p) / USDC_TO_WAD;
        uint256 eAfter;
        (ok, eAfter) = _exitAt(s.circ - filled, s.xR, s.yF, s.pRate);
        if (!ok) return (false, 0);
        d = s.usdcNet - SafeCast.toInt256(gross) - (SafeCast.toInt256(eAfter) - SafeCast.toInt256(s.eBase))
            / SafeCast.toInt256(USDC_TO_WAD);
    }

    /// @dev The largest forward fill, at most filled0 USDC, that leaves the effect at or below the band's top.
    /// Zero when none can be sized
    function _clipForward(Standing memory s, uint256 gamma, uint256 p, uint256 filled0)
        private
        pure
        returns (uint256 filled)
    {
        if (filled0 == 0) return 0;
        (bool ok, int256 d) = _afterForward(s, gamma, p, filled0);
        if (!ok) return 0;
        if (d <= s.hi) return filled0;
        filled = _closedForward(s, gamma, p, filled0);
        for (uint256 k = 0; k < REFINE_PASSES; k++) {
            if (filled == 0) return 0;
            (ok, d) = _afterForward(s, gamma, p, filled);
            if (!ok) return 0;
            if (d <= s.hi) return filled;
            filled -= _cut(filled, d - s.hi, d - s.effect);
        }
        return 0;
    }

    /// @dev The largest reverse fill, at most filled0 fiat, that leaves the effect inside the band, at or above
    /// its bottom and at or below its top. Zero when none can be sized
    function _clipReverse(Standing memory s, uint256 p, uint256 filled0) internal pure returns (uint256 filled) {
        if (filled0 == 0) return 0;
        (bool ok, int256 d) = _afterReverse(s, p, filled0);
        if (!ok) return 0;
        if (d > s.hi) return _topReverse(s, p, filled0, d);
        if (d >= s.lo) return filled0;
        filled = _closedReverse(s, p, filled0);
        for (uint256 k = 0; k < REFINE_PASSES; k++) {
            if (filled == 0) return 0;
            (ok, d) = _afterReverse(s, p, filled);
            if (!ok) return 0;
            if (d >= s.lo) return filled;
            filled -= _cut(filled, s.lo - d, s.effect - d);
        }
        return 0;
    }

    /// @dev The largest reverse fill under fHigh whose effect is measured at or below the band's top, for a fill
    /// fHigh that leaves the effect at dHigh, above it. The effect is convex in the fill and starts at or below the
    /// top, so the chord from a fill at or below the top to one above it meets the top at or before the fill that
    /// does. Each step measures the chord's meeting point with the exact booking maths and keeps it only when the
    /// measurement is inside the band; the meeting point rounds down. Where the chord cannot move off the near end,
    /// as when the effect sits on the top, the middle of the bracket is measured instead. Each step that moves the
    /// near end halves the excess at the far end, so the bracket closes from both sides. Zero when no step lands
    /// inside the band
    function _topReverse(Standing memory s, uint256 p, uint256 fHigh, int256 dHigh)
        private
        pure
        returns (uint256 best)
    {
        uint256 fLow = 0;
        int256 dLow = s.effect;
        int256 excess = dHigh - s.hi;
        for (uint256 k = 0; k < REFINE_PASSES; k++) {
            uint256 room = SafeCast.toUint256(s.hi - dLow);
            uint256 f = fLow + Math.mulDiv(fHigh - fLow, room, room + SafeCast.toUint256(excess));
            // with no room at the near end the chord stays on it, while a fill past the effect's dip can be in band
            if (f <= fLow) f = fLow + (fHigh - fLow) / 2;
            if (f <= fLow) break;
            (, int256 d) = _afterReverse(s, p, f);
            if (d <= s.hi) {
                if (d >= s.lo) best = f;
                fLow = f;
                dLow = d;
                // the far end stays put, so its excess is cut to bring the next meeting point closer to the top
                int256 halved = excess / CHORD_EXCESS_DIVISOR;
                excess = halved == 0 ? int256(1) : halved;
            } else {
                fHigh = f;
                excess = d - s.hi;
            }
        }
    }

    /// @dev How much to take off a fill x that overshot the band by excess, when the effect moved by moved over
    /// the whole fill: the share of x that excess is of moved, rounded up and at least one unit. Takes all of x
    /// when the numbers do not support a cut
    function _cut(uint256 x, int256 excess, int256 moved) private pure returns (uint256) {
        if (excess <= 0 || moved <= 0) return x;
        uint256 cut = Math.mulDiv(x, SafeCast.toUint256(excess), SafeCast.toUint256(moved), Math.Rounding.Ceil);
        if (cut == 0) return 1;
        return cut > x ? x : cut;
    }

    /// @dev The forward fill that lands the effect on the band's top, in closed form and in the continuous
    /// exit value, rounded down. The exit value's own rounding moves it by a few raw units, which the clip's
    /// re-measurement settles. Zero when the quadratic has no usable root
    function _closedForward(Standing memory s, uint256 gamma, uint256 p, uint256 filled0)
        private
        pure
        returns (uint256)
    {
        int256 w = (s.usdcNet - s.hi) * SafeCast.toInt256(USDC_TO_WAD) + SafeCast.toInt256(s.eBase);
        (bool ok, uint256 u) = _root(s, p, w);
        if (!ok) return 0;
        int256 span = SafeCast.toInt256(u) - w;
        if (span <= 0) return 0;
        uint256 net = SafeCast.toUint256(span) / USDC_TO_WAD;
        uint256 filled = Math.mulDiv(net, 1e18, 1e18 - gamma);
        return filled < filled0 ? filled : filled0;
    }

    /// @dev The reverse fill that lands the effect on the band's bottom, in closed form, rounded down
    function _closedReverse(Standing memory s, uint256 p, uint256 filled0) private pure returns (uint256) {
        int256 w = (s.usdcNet - s.lo) * SafeCast.toInt256(USDC_TO_WAD) + SafeCast.toInt256(s.eBase);
        (bool ok, uint256 u) = _root(s, p, w);
        if (!ok) return 0;
        int256 span = w - SafeCast.toInt256(u);
        if (span <= 0) return 0;
        uint256 filled = Math.mulDiv(SafeCast.toUint256(span), p, 1e18);
        return filled < filled0 ? filled : filled0;
    }

    /// @dev The exit value u, in redemption tokens, at which a fill reaches its band edge: the root in (0, xR) of
    /// a*u^2 + b*u - k*xR = 0 with a = p - pR, k = circ - p*w and b = yF - a*xR + k, where w is the exit value the
    /// edge puts at a zero fill and p is the fill's price, fiat per USD. All in WAD
    function _root(Standing memory s, uint256 p, int256 w) private pure returns (bool ok, uint256 u) {
        int256 a = SafeCast.toInt256(p) - SafeCast.toInt256(s.pRate);
        int256 k = SafeCast.toInt256(s.circ) - _mulDivS(SafeCast.toInt256(p), w, 1e18);
        int256 b = SafeCast.toInt256(s.yF) - _mulDivS(a, SafeCast.toInt256(s.xR), 1e18) + k;
        int256 t = _mulDivS(a, k, 1e18);
        // Past this size the discriminant could overflow; no real currency is near it, and the clip gives up
        if (SignedMath.abs(b) > ROOT_LIMIT || SignedMath.abs(t) > ROOT_LIMIT || s.xR > ROOT_LIMIT) return (false, 0);
        int256 disc = b * b + QUADRATIC_FOUR * t * SafeCast.toInt256(s.xR);
        if (disc < 0) return (false, 0);
        uint256 sq = Math.sqrt(SafeCast.toUint256(disc));
        if (k > 0) {
            // The product form of the root: no cancellation, and sound for a of either sign
            int256 den = b + SafeCast.toInt256(sq);
            if (den <= 0) return (false, 0);
            u = Math.mulDiv(QUADRATIC_TWO * SafeCast.toUint256(k), s.xR, SafeCast.toUint256(den));
        } else {
            if (a <= 0 || b >= 0) return (false, 0);
            u = Math.mulDiv(sq + SignedMath.abs(b), 1e18, QUADRATIC_TWO * SafeCast.toUint256(a));
        }
        return (u < s.xR, u);
    }

    /// @dev x * y / d with the sign of the product, rounded toward zero
    function _mulDivS(int256 x, int256 y, uint256 d) private pure returns (int256) {
        uint256 m = Math.mulDiv(SignedMath.abs(x), SignedMath.abs(y), d);
        return (x < 0) != (y < 0) ? -SafeCast.toInt256(m) : SafeCast.toInt256(m);
    }

    /// @dev Adds one fill's net fiat and net USDC to the currency's running desk totals
    function _recordNet(bytes32 ccy, int256 dFiat, int256 dUsdc) private {
        DataTypes.OtcNet storage net = _store().netOf[ccy];
        net.fiat = SafeCast.toInt128(int256(net.fiat) + dFiat);
        net.usdc = SafeCast.toInt128(int256(net.usdc) + dUsdc);
    }

    /// @dev The core's float, aU, read from its fixed slot
    function _float() private view returns (uint256 v) {
        uint256 slot = FLOAT_SLOT;
        assembly {
            v := sload(slot)
        }
    }

    /// @dev The core's currency registry, currencyIds, at its fixed slot
    function _currencyIds() private pure returns (bytes32[] storage ids) {
        uint256 slot = CURRENCY_IDS_SLOT;
        assembly {
            ids.slot := slot
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Internals                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The checks a non-zero post passes, in order: the fee, the rate, the live street price, the reverse
    /// reference and the capacity of each door that is posted
    function _checkPost(
        IPoolManager poolManager,
        DataTypes.Currency storage c,
        bytes32 ccy,
        uint256 pFwd,
        uint256 pRev,
        uint256 floorZF
    ) private view {
        if (c.gamma < MIN_OTC_GAMMA) revert Errors.Core__OtcFeeTooLow(c.gamma, MIN_OTC_GAMMA);
        IRateSource source = c.rateSource;
        if (source.isStale(ccy) || source.isPending(ccy)) revert Errors.Core__OtcRateNotUsable();
        uint256 minPrice = (CoreLib.pR(c) + CoreLib.rho(poolManager, c)) / MIN_PRICE_DIVISOR;
        if (pFwd != 0) {
            if (pFwd < minPrice) revert Errors.Core__OtcPriceTooLow(pFwd, minPrice);
            _checkForwardCapacity(c, floorZF);
        }
        if (pRev != 0) {
            if (pRev < minPrice) revert Errors.Core__OtcPriceTooLow(pRev, minPrice);
            _checkReversePrice(c, source.rate(ccy), pRev);
            _checkHub(c, c.hU);
        }
    }

    /// @dev Reverts when pRev is below the served rate plus the opening premium, less REVERSE_FEE_MULTIPLE fees. The
    /// bound rounds up, against the post. The factory caps the fee at 5%, so the cut never reaches the whole sum
    function _checkReversePrice(DataTypes.Currency storage c, uint256 rate, uint256 pRev) private view {
        uint256 minPRev = Math.mulDiv(rate + c.premium, 1e18 - REVERSE_FEE_MULTIPLE * c.gamma, 1e18, Math.Rounding.Ceil);
        if (pRev < minPRev) revert Errors.Core__OtcReverseBelowReference(pRev, minPRev);
    }

    /// @dev The most the desk may be able to sell or pay, USDC 6 dp
    function _maxCapacity(DataTypes.Currency storage c) private view returns (uint256) {
        return Math.mulDiv(c.provision, MAX_CAPACITY_BPS, BPS);
    }

    /// @dev Reverts when the parked FT a forward fill could sell above floorZF, valued in USDC at the street price the
    /// currency opened at, exceeds the capacity cap. Rounds up, against the post
    function _checkForwardCapacity(DataTypes.Currency storage c, uint256 floorZF) private view {
        uint256 held = _floorZF(c, floorZF);
        uint256 backed = c.zF > held ? c.zF - held : 0;
        uint256 capacity = Math.mulDiv(backed, 1e18, (c.genesisOr + c.premium) * USDC_TO_WAD, Math.Rounding.Ceil);
        uint256 maxCapacity = _maxCapacity(c);
        if (capacity > maxCapacity) revert Errors.Core__OtcForwardCapacityTooHigh(capacity, maxCapacity);
    }

    /// @dev Reverts when hub, USDC 6 dp, exceeds the capacity cap
    function _checkHub(DataTypes.Currency storage c, uint256 hub) private view {
        uint256 maxHub = _maxCapacity(c);
        if (hub > maxHub) revert Errors.Core__OtcHubTooHigh(hub, maxHub);
    }

    /// @dev The parked FT a forward fill may not sell below: floorZF of the genesis parked FT
    function _floorZF(DataTypes.Currency storage c, uint256 floorZF) private view returns (uint256) {
        return Math.mulDiv(floorZF, _genesisZF(c), 1e18);
    }

    /// @dev The parked FT at genesis, recomputed from the currency's registration parameters rather than stored
    function _genesisZF(DataTypes.Currency storage c) private view returns (uint256) {
        return GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer).zF;
    }

    /// @dev A fill's invariant check: it mints and burns no FT. That the parked FT stays backed is checked
    /// by the calling swap's own location check
    function _assertSupplyUnchanged(DataTypes.Currency storage c, bytes32 ccy, uint256 supplyBefore) private view {
        if (c.ft.totalSupply() != supplyBefore) revert Errors.Core__OtcFiatLocationInvariantViolated(ccy);
    }
}
