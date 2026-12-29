// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {FT} from "src/tokens/FT.sol";
import {RT} from "src/tokens/RT.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";

library DataTypes {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         AYC types                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev How a venue read ends: a trusted value, an answer with a stale or future price time,
    /// or no answer.
    enum VenueState {
        Trusted,
        Stale,
        Unreadable
    }

    struct AdmissionParams {
        uint256 exposureCap; // Remaining principal, USDC 6 decimals.
        uint256 maxGainBps; // Maximum admitted gain over principal, bps.
        uint256 maxGainRateBps; // Fastest admitted gain, bps of the venue's base a year.
        uint256 maxAge; // Maximum price age, seconds.
        uint256 freezeWindow; // How long a silent venue closes the vault's price doors, seconds.
        uint256 readGas; // Gas the core forwards to each of the venue's reads, at least the compiled floor.
        uint256 writeGas; // Gas the core forwards to the venue's exact withdrawal, at least the compiled floor.
    }

    /// @dev The exposure-cap ramp, set once at initialize. Each bound is a share of AUM when the cap is written.
    /// It is held inside AycRegistry, so a member added here moves every core slot after it.
    struct RampParams {
        uint256 initialBps; // Largest cap at listing, bps.
        uint256 stepBps; // Largest raise in one step, bps.
        uint256 ceilingBps; // Largest cap, bps.
        uint256 window; // Shortest time between two raises, seconds.
    }

    /// @dev Held inline in the middle of the core's storage, so a member added here can move every slot after it.
    struct AycRegistry {
        address[] venues;
        mapping(address venue => bool listed) listed;
        mapping(address venue => AdmissionParams params) params;
        mapping(address venue => uint256 since) silentSince; // First mark that saw it silent.
        RampParams ramp;
        mapping(address venue => uint256 raisedAt) capRaisedAt; // Listing or last cap raise.
        bool exemptionSpent; // The first listing in the core's life skips the ramp, once.
        mapping(address venue => bool closed) closed; // A step to zero closed it until it is delisted.
        uint256 pendingGain; // Paid-out venue gain waiting for the next mark.
        mapping(address venue => uint256 bound) roundingBound; // Max raw USDC unit lost to quote rounding.
        mapping(address venue => bool covered) roundingCovered; // Listed venue has received a deposit.
        uint256 roundingLiability; // Sum of bounds for funded, listed venues.
        uint256 roundingReserve; // High-water buffer carved from the unreserved float.
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Oracle types                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice How a source writes the date of its observation.
    /// @dev Both readers take the date's UTC midnight. The format is part of the request, so it is bound
    ///      and replaced together with the request hash.
    enum SourceDateFormat {
        MonthNameDayYear, // Full month name, two-digit day, four-digit year, joined by dashes.
        IsoDate // Year, month and day in digits joined by dashes; a 'T' or space and a time may follow and are ignored.
    }

    /// @notice The one approved Reclaim proof request for a currency: the verifier, how the source
    ///         writes its date, the longest age of that date, the URL prefix, and the hash of the exact
    ///         request JSON. The Curator binds it and may replace it.
    /// @dev A trust anchor, not policy: it decides what the gate measures, not how tightly. The date
    ///      format and age are the source's own: a source that publishes on working days needs a longer
    ///      age than one that publishes daily.
    struct RateProofRequestParams {
        address verifier; // Reclaim verifier the proof must pass.
        SourceDateFormat dateFormat; // How the proof's date capture is written.
        uint64 maxSourceAge; // Oldest source observation a print may carry, seconds.
        string trustedUrlPrefix; // HTTPS prefix the proof's request URL must start with.
        bytes32 parametersHash; // keccak256 of the exact request JSON the proof must sign.
    }

    /// @notice The latest proven print for one currency, as OracleZk published it.
    /// @dev Proven origin only. The gate may still reject it; never price off it directly.
    struct OraclePrint {
        uint128 rate; // Fiat per USD, 18 decimals.
        uint64 publishedAt; // Signed observation time, Unix seconds.
        uint32 epoch; // The verifier epoch the claim named when the print was stored.
        uint32 observedDay; // The source's observation date, in whole days since 1970-01-01 UTC.
    }

    /// @notice The Curator-tunable guard for one currency.
    /// @dev Each value moves only inside the gate's compiled bounds, and tauStale must exceed tauO.
    struct OracleGuardParams {
        uint64 bandBps; // Maximum move of one print against the live rate, bps.
        uint64 moveBudgetBps; // Maximum sum of absolute moves per window, bps.
        uint64 tauO; // Maximum age of a print's observation, seconds.
        uint64 tauM; // Length of the fixed move window, seconds.
        uint64 tauStale; // Maximum age of the live rate before isStale returns true, seconds.
    }

    /// @notice Everything the gate keeps for one currency: its guard, its live rate, its pending print,
    /// and its move window.
    /// @dev A zero acceptedRate means the currency is not registered. An accepted print waits in the
    /// pending fields and goes live at pendingDeadline; a poke then copies it into the accepted fields.
    /// Until that poke, the stored accepted fields can lag the rate the gate serves. A Curator reset waits
    /// in the same fields, with pendingReset set.
    struct OracleGateState {
        OracleGuardParams guard;
        uint128 acceptedRate; // Live rate, fiat per USD, 18 decimals.
        uint64 acceptedAt; // When the live rate went live, Unix seconds; registration starts this clock.
        uint64 acceptedPublishedAt; // Signed time behind acceptedRate; zero at genesis.
        uint64 windowEnd; // End of the current move window, Unix seconds.
        uint64 moveAccumBps; // Absolute moves charged in the current window, bps, rounded up.
        uint128 pendingRate; // Accepted print waiting to go live, fiat per USD, 18 decimals; zero if none.
        uint64 pendingDeadline; // When the pending print goes live, Unix seconds; ordinary replacements keep it, resets do not.
        uint64 pendingPublishedAt; // Signed time behind pendingRate.
        uint64 pendingChargeWindowEnd; // windowEnd of the window holding the pending charge; zero for a reset.
        uint32 pendingChargeBps; // The pending print's move from the live rate, bps, rounded up; zero for a reset.
        bool pendingReset; // True while the pending print is a Curator reset, which no poke replaces.
    }

    /// @notice The Guardian's approval of one anchor reset for one currency.
    /// @dev A zero approvedAt means no approval stands. The Curator's reset must name this exact range, and
    /// it uses the approval up.
    struct OracleResetApproval {
        uint256 minPrint; // Lowest print the reset may adopt, fiat per USD, 18 decimals.
        uint256 maxPrint; // Highest print the reset may adopt, fiat per USD, 18 decimals.
        uint64 approvedAt; // When the Guardian approved, Unix seconds; zero if none stands.
    }

    /// @notice Why the gate did not accept the latest print, keeping its live rate and any pending print.
    enum RejectReason {
        NONE,
        NO_PRINT,
        ALREADY_ACCEPTED,
        STALE_PUBLICATION,
        DEVIATION,
        MOVE_BUDGET,
        PENDING_RESET,
        OUT_OF_RANGE
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Termination types                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice One currency's theta breach clock, packed into one slot.
    /// @dev `ThetaClockLib` moves it. A stretch is an unbroken period with theta on one side of the floor.
    /// Besides `belowFor`, only the open stretch and the recovery it cut are stored. When a stretch below
    /// ends, it and the recovery it cut are folded into `belowFor`. A stretch below that lasted no time
    /// is dropped instead, and the recovery it cut goes on. Timestamps are Unix seconds and durations are
    /// seconds. Read the net breach time through `ThetaClockLib.breachTime`, not from `belowFor` alone.
    struct ThetaClock {
        uint40 breachedAt; // Start of the open breach record; zero means no record.
        uint40 since; // Start of the current stretch: below the floor if `below`, else a recovery.
        uint40 heldSince; // Start of the recovery that the current stretch below cut; zero = none.
        uint40 belowFor; // Net breach total saved when the last stretch below ended, capped at the grace window.
        uint40 pausedFor; // Paused seconds settled inside the current stretch below the floor.
        uint40 pauseStartedAt; // Start of the pauses not yet settled against the stretch below; zero = none.
        bool below; // True while the open stretch is below the floor; else a recovery, or no record if breachedAt = 0.
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        OTC desk types                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice One currency's OTC desk state: the Allocator's two door prices and the Curator's floors
    struct OtcState {
        uint128 pFwd; // fiat per USD, WAD, absolute; the forward door opens while the street price is at or above it; zero is off
        uint128 floorZF; // share of the parked FT book at genesis a forward fill may not sell below, WAD
        uint128 floorZR; // DEPRECATED: recorded but never binds, since no fill moves the parked redemption tokens
        uint128 pRev; // fiat per USD, WAD, absolute; the reverse door opens while the street price is at or above it; zero is off
    }

    /// @notice One currency's OTC observer word: the street price at the block's first core touch and the
    /// reverse high-water mark
    struct OtcSnapshot {
        uint96 sBlock; // street price at the first core touch in block blockLow, fiat per USD, WAD; saturated at the uint96 maximum
        uint96 mark; // the highest street price the observer has seen, WAD, before decay
        uint32 blockLow; // low 32 bits of the block number sBlock was taken in
        uint32 markTime; // timestamp the mark was last raised
    }

    /// @notice What one currency's desk fills add up to, kept apart from the currency's own books
    struct OtcNet {
        int128 fiat; // net fiat the desk sold: forward fills add the fiat paid out, reverse fills subtract the fiat taken in, WAD
        int128 usdc; // net USDC the fills booked to the hub: forward fills add the net of the fee, reverse fills subtract the gross paid out, USDC 6 dp
    }

    /// @notice Why an OTC door fills or refuses, in the order the door checks run
    enum OtcDoor {
        Open, // every check passes
        Off, // the door's posted price is zero
        RateClosed, // the rate is stale or an oracle print is pending
        Saturated, // the street price overflowed the snapshot word
        Moved, // the live street price is more than 10 bps from the block's
        PriceAboveStreet, // the block's street price is below the door's posted price
        Crossed, // the mint price is above the live street price
        BelowMark // reverse only: the block's street price is below the decayed mark less one fee
    }

    /// @notice The lens's read of one currency's OTC desk, as the next fill in this block would see it
    struct OtcDeskView {
        uint256 pFwd; // the forward door's posted price, WAD; zero is off
        uint256 pRev; // the reverse door's posted price, WAD; zero is off
        uint256 sBlock; // the street price the block's first touch records, WAD
        uint256 sLive; // the live street price, WAD
        uint256 mpLive; // the live mint price, WAD
        uint256 markEff; // the high-water mark after decay, WAD
        OtcDoor fwdDoor; // the forward door's first failing check, or Open
        OtcDoor revDoor; // the reverse door's first failing check, or Open
        uint256 reverseReopensAt; // when the reverse band passes at the current street price: now if it does, max uint if never
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Termination types                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Where a currency stands on its theta breach clock, as the clock's sync reports it
    enum ThetaOutcome {
        Sound, // no breach record is open: theta is at or above the floor and any saved total has run out
        Checkpointed, // a new breach was recorded and the grace window started
        Curing, // a breach record is open and termination is not due
        Closed // below the floor with a net breach total at or above the grace window
    }

    /// @notice What the loss and termination paths in TerminationLib need from the core and cannot read for
    /// themselves: two immutables and the float's books, passed by value
    struct CoreContext {
        IPoolManager poolManager; // the core's PoolManager
        IERC20 usdc; // the core's USDC
        uint256 aU; // the float, USDC 6 dp
        uint256 aResU; // the part of the float reserved for burned vault shares, USDC 6 dp
        uint256 tU; // manager fees booked and not yet collected, USDC 6 dp
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Registry types                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice One currency's registry entry
    /// @dev The field order is the storage layout. Once deployed, add no field: it changes registerCurrency and
    /// currency, which the bound contracts call. Use a mapping for new per-currency state
    struct Currency {
        FT ft; // the currency's fiat token
        RT rt; // its redemption token
        IRateSource rateSource; // the oracle for its reference rate
        PoolKey vpammKey; // the vpAMM pool, fiat token against redemption token
        bool ftIsCurrency0; // whether the fiat token is currency0 in vpammKey
        PoolKey ssammKey; // the ssAMM pool, fiat token against the Issuer's rwaFiat
        address rwaFiat; // the Issuer's real-world fiat token
        address issuer; // the Issuer
        uint256 provision; // the genesis provision, USDC 6 dp
        uint256 premium; // the vpAMM's opening price, WAD, above zero
        uint256 buffer; // the share of the provision held as headroom at genesis, WAD, below 1
        uint256 gamma; // the fee rate, WAD
        uint256 alphaBps; // the vault's share of the fee, bps; the Guarantor is owed the rest
        uint256 genesisOr; // the reference rate genesis was built at, WAD
        uint256 sU; // dollars escrowed behind the currency's tokens, USDC 6 dp
        uint256 zF; // parked fiat tokens, WAD
        uint256 zR; // parked redemption tokens, WAD
        uint256 hU; // the hub: dollars committed to the currency and not yet used, USDC 6 dp
        uint256 qU; // the vault's share of fees, USDC 6 dp
        uint256 bU; // the Guarantor's share of fees, owed as rent, USDC 6 dp
        bool terminated; // true once the currency is terminated; it then only pays claims
        uint256 lockedD; // the rate fixed at termination, which every claim settles at, WAD
        PoolKey varqKey; // the VARQ pool, USDC against the fiat token, where expansions and contractions run
        uint256 xR; // redemption tokens the core holds in its vpAMM position, WAD
        uint256 bLossU; // rent a loss wrote off and its Guarantors have not yet claimed, USDC 6 dp
        uint256 sLossU; // holders' claims a loss wrote off and their holders have not yet claimed, USDC 6 dp
    }

    /// @dev A vpAMM pool's two reserves in the pool key's currency order, token units
    struct PoolReserves {
        uint128 reserve0;
        uint128 reserve1;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Upgrade types                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Which contract around the core a logic contract is for
    /// @dev Append-only: an ordinal is never reused or moved. Unset is the zero value and names no contract
    enum UpgradeKind {
        Unset,
        ssAMMHook,
        VARQHook,
        vpAMMHook,
        Keeper,
        Factory,
        OracleGate,
        OracleZk,
        Lens
    }
}
