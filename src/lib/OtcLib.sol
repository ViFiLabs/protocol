// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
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

    /// @notice The value the snapshot's street price saturates at; a door never fills against it
    uint256 internal constant SATURATED = type(uint96).max;

    /// @dev Bit offsets of the observer word's four fields, low to high
    uint256 private constant MARK_SHIFT = 96;
    uint256 private constant BLOCK_SHIFT = 192;
    uint256 private constant TIME_SHIFT = 224;

    // A linked library has no storage base to hold its state, so the namespaced struct sits here.
    /// @custom:storage-location erc7201:vifi.storage.OtcLib
    struct OtcStorage {
        mapping(bytes32 ccy => uint256 word) snapshotOf;
    }

    bytes32 private constant OTC_STORAGE_LOCATION =
        keccak256(abi.encode(uint256(keccak256("vifi.storage.OtcLib")) - 1)) & ~bytes32(uint256(0xff));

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
    /// @dev Reverts on a non-zero price while the currency's fee is zero, and on a non-zero price below half the
    /// live street price. Never writes the observer word
    function setPrices(
        mapping(bytes32 => DataTypes.OtcState) storage otcOf,
        mapping(bytes32 => DataTypes.Currency) storage currencies,
        IPoolManager poolManager,
        bytes32 ccy,
        uint256 pFwd,
        uint256 pRev
    ) external {
        DataTypes.Currency storage c = CoreLib.currency(currencies, ccy); // an unregistered id is refused by name
        if (pFwd != 0 || pRev != 0) {
            if (c.gamma == 0) revert Errors.Core__OtcNeedsFee();
            uint256 minPrice = (CoreLib.pR(c) + CoreLib.rho(poolManager, c)) / MIN_PRICE_DIVISOR;
            if (pFwd != 0 && pFwd < minPrice) revert Errors.Core__OtcPriceTooLow(pFwd, minPrice);
            if (pRev != 0 && pRev < minPrice) revert Errors.Core__OtcPriceTooLow(pRev, minPrice);
        }
        DataTypes.OtcState storage o = otcOf[ccy];
        o.pFwd = SafeCast.toUint128(pFwd);
        o.pRev = SafeCast.toUint128(pRev);
        emit IOTCDesk.OtcPricesSet(ccy, pFwd, pRev);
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
    }

    /// @notice The branch expansion tries first: fills as much of usdIn as the parked FT allows. Returns
    /// the USDC filled and the FT delivered; the core sends the rest through VARQ
    /// @dev Runs the observer before anything else. A zero return is a fall-through, not a refusal: the door
    /// is off or shut, or the parked FT is at or below its floor. The fill never sells the parked FT below its
    /// floor. It books the fill and moves no tokens; the core collects and pays the whole swap once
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
        return _fillForward(o, rentPerShare, c, ccy, usdIn, p);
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
        (filled, otcFt) = _fillForward(o, rentPerShare, c, ccy, usdIn, p);
        if (otcFt > ftOut) {
            c.zF += otcFt - ftOut;
            otcFt = ftOut;
        }
    }

    function _fillForward(
        DataTypes.OtcState storage o,
        mapping(bytes32 => uint256) storage rentPerShare,
        DataTypes.Currency storage c,
        bytes32 ccy,
        uint256 usdIn,
        uint256 p
    ) private returns (uint256 filled, uint256 ftOut) {
        ForwardFillLocals memory f;
        f.p = p;
        // Scoped so the cap's locals leave the stack before the booking call; the unoptimized coverage
        // build has no slot to spare for them.
        {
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
        CoreLib.accrueRent(rentPerShare, ccy, f.betaShare, f.liveShares);

        _assertSupplyUnchanged(c, ccy, supplyBefore);
    }

    /// @notice The branch contraction tries first: fills as much of fiatIn as the hub can pay. Returns the
    /// FT filled and the USDC owed; the core sends the rest through VARQ
    /// @dev Runs the observer before anything else. No floor limits the fill, since it only adds to the
    /// parked FT; the hub's dollars bound it. It books the fill and moves no tokens; the core collects the FT
    /// and pays the USDC with the rest of the swap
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
        return _fillReverse(rentPerShare, c, ccy, fiatIn, p);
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
        (filled, otcUsdc) = _fillReverse(rentPerShare, c, ccy, fiatIn, p);
        if (otcUsdc > usdcOut) {
            c.hU += otcUsdc - usdcOut;
            otcUsdc = usdcOut;
        }
    }

    function _fillReverse(
        mapping(bytes32 => uint256) storage rentPerShare,
        DataTypes.Currency storage c,
        bytes32 ccy,
        uint256 fiatIn,
        uint256 p
    ) private returns (uint256 filled, uint256 usdcOut) {
        ReverseFillLocals memory f;
        f.p = p;
        // The hub pays the gross, so its dollars bound the fill.
        uint256 cap = Math.mulDiv(f.p, c.hU, 1e6);
        f.filled = fiatIn < cap ? fiatIn : cap;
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
    /// cannot change what the block's price is taken as. Never reverts on the size of the street price: one that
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
            return sBlock > ob.sLive ? sBlock : ob.sLive;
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
    /*                          Internals                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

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
