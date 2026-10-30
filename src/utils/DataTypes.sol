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
        uint256 maxAge; // Maximum price age, seconds.
        uint256 freezeWindow; // How long a silent venue closes the vault's price doors, seconds.
    }

    /// @dev The exposure-cap ramp, fixed at construction. Each bound is a share of AUM when the cap is written.
    struct RampParams {
        uint256 initialBps; // Largest cap at listing, bps.
        uint256 stepBps; // Largest raise in one step, bps.
        uint256 ceilingBps; // Largest cap, bps.
        uint256 window; // Shortest time between two raises, seconds.
    }

    struct AycRegistry {
        address[] venues;
        mapping(address venue => bool listed) listed;
        mapping(address venue => AdmissionParams params) params;
        mapping(address venue => uint256 since) silentSince; // First mark that saw it silent.
        RampParams ramp;
        mapping(address venue => uint256 raisedAt) capRaisedAt; // Listing or last cap raise.
        bool exemptionSpent; // The first listing in the core's life skips the ramp, once.
        mapping(address venue => bool closed) closed; // A step to zero closed it until it is delisted.
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Oracle types                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The one approved Reclaim proof request for a currency: the verifier, the URL prefix,
    ///         and the hash of the exact request JSON. The Curator binds it and may replace it.
    /// @dev A trust anchor, not policy: it decides what the gate measures, not how tightly.
    struct RateProofRequestParams {
        address verifier; // Reclaim verifier the proof must pass.
        string trustedUrlPrefix; // HTTPS prefix the proof's request URL must start with.
        bytes32 parametersHash; // keccak256 of the exact request JSON the proof must sign.
    }

    /// @notice The latest proven print for one currency, as OracleZk published it.
    /// @dev Proven origin only. The gate may still reject it; never price off it directly.
    struct OraclePrint {
        uint128 rate; // Fiat per USD, 18 decimals.
        uint64 publishedAt; // Signed observation time, Unix seconds.
    }

    /// @notice The Curator-tunable guard for one currency.
    /// @dev Each value moves only inside the gate's compiled bounds, and tauStale must exceed tauO.
    struct OracleGuardParams {
        uint64 bandBps; // Maximum move of one print against the accepted rate, bps.
        uint64 moveBudgetBps; // Maximum sum of absolute moves per window, bps.
        uint64 tauO; // Maximum age of a print's observation, seconds.
        uint64 tauM; // Length of the fixed move window, seconds.
        uint64 tauStale; // Maximum age of the last acceptance before lambda = 1, seconds.
    }

    /// @notice Everything the gate keeps for one currency: its guard, its anchor, and its window.
    /// @dev A zero acceptedRate means the currency is not registered.
    struct OracleGateState {
        OracleGuardParams guard;
        uint128 acceptedRate; // Fiat per USD, 18 decimals.
        uint64 acceptedAt; // Last acceptance, Unix seconds; registration starts this clock.
        uint64 acceptedPublishedAt; // Signed time behind acceptedRate; zero at genesis.
        uint64 windowEnd; // End of the current move window, Unix seconds.
        uint64 moveAccumBps; // Absolute moves spent in the current window, bps, rounded up.
    }

    /// @notice Why the gate kept its last accepted rate instead of the latest print.
    enum RejectReason {
        NONE,
        NO_PRINT,
        ALREADY_ACCEPTED,
        STALE_PUBLICATION,
        DEVIATION,
        MOVE_BUDGET
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Termination types                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice One currency's theta breach clock, packed into one slot.
    /// @dev `ThetaClockLib` moves it. All times are Unix seconds.
    struct ThetaClock {
        uint40 breachedAt; // Start of the open breach record; zero means no record.
        uint40 since; // Start of the current stretch: below the floor if `below`, else a recovery.
        uint40 heldSince; // Start of the recovery that the current stretch below interrupted.
        uint40 belowFor; // Seconds below the floor in the stretches that ended, paused time included.
        uint40 pausedFor; // Paused seconds inside stretches below the floor.
        uint40 pauseStartedAt; // Start of the pauses not yet settled against the stretch below; zero = none.
        bool below; // True while theta is below the floor.
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        OTC desk types                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice One currency's OTC desk state: the Allocator's premium limit and the Curator's floors
    struct OtcState {
        uint128 premiumLimit; // fiat per USD, WAD, over the oracle rate; zero means the desk does not fill
        uint128 floorZF; // share of the parked FT book at genesis a forward fill may not sell below, WAD
        uint128 floorZR; // share of the parked redemption book at genesis, WAD; recorded but never binds
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Termination types                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Where a currency stands on its theta breach clock, as the clock's sync reports it
    enum ThetaOutcome {
        Sound, // theta is at or above the floor; any breach on record was cleared
        Checkpointed, // a new breach was recorded and the grace window started
        Curing, // a recorded breach is still inside its grace window
        Closed // the grace window passed; enforceTermination terminates the currency on this outcome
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
    /// @dev The field order is the storage layout: append new fields at the end, never insert or reorder.
    /// currency(id) copies the whole struct, so add new per-currency state as a mapping where possible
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
    }
}
