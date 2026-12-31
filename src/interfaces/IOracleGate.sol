// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Interface for the oracle gate, which judges proven prints and holds each currency's live rate
/// @dev An accepted print waits ACTIVATION_DELAY before the gate serves it, so a print published inside a
/// transaction never prices that transaction. A print that does not change the rate goes live at once
interface IOracleGate is IRateSource {
    /// @notice Emitted when the gate admits a currency at its governance genesis rate
    /// @param currencyId The currency, as keccak256(bytes(currencyName))
    /// @param genesisRate Fiat per USD, WAD. Not a proven print
    event OracleCurrencyRegistered(bytes32 indexed currencyId, uint256 genesisRate);

    /// @notice Emitted when the gate accepts a proven print, as the pending print or, if unchanged, as the
    /// live rate
    /// @param currencyId The currency
    /// @param rate The accepted rate, fiat per USD, WAD
    /// @param publishedAt The proof's signed observation time, Unix seconds
    /// @param windowTotal The move charged in the current window after this print, in bps
    /// @param activatesAt When the gate starts to serve the print, Unix seconds; now for an unchanged print
    event PrintAccepted(
        bytes32 indexed currencyId, uint256 rate, uint64 publishedAt, uint256 windowTotal, uint256 activatesAt
    );

    /// @notice Emitted when a poke commits a pending print whose delay has passed as the live rate
    /// @dev The views serve the print from its deadline on, before this event
    /// @param currencyId The currency
    /// @param rate The live rate, fiat per USD, WAD
    /// @param publishedAt The print's signed observation time, Unix seconds
    event PrintActivated(bytes32 indexed currencyId, uint256 rate, uint64 publishedAt);

    /// @notice Emitted when the gate judges a proven print and keeps its live rate and any pending print
    /// @param currencyId The currency
    /// @param reason Which guard check refused it
    /// @param offeredRate The refused print, fiat per USD, WAD; zero for NO_PRINT
    event PrintRejected(bytes32 indexed currencyId, DataTypes.RejectReason reason, uint256 offeredRate);

    /// @notice Emitted when the Guardian approves an anchor reset for one currency and one price range
    /// @dev Replaces any earlier approval of the currency. The approval is used up by the reset that names
    /// this exact range. A minPrint and maxPrint of both zero is a withdrawal: no print lies in that range,
    /// so no reset can use it. Monitors must read it as a withdrawal, not as an approval
    /// @param currencyId The currency
    /// @param minPrint The lowest print the reset may adopt, fiat per USD, WAD
    /// @param maxPrint The highest print the reset may adopt, fiat per USD, WAD
    /// @param expiresAt The first second at which the approval no longer holds, Unix seconds
    event AnchorResetApproved(bytes32 indexed currencyId, uint256 minPrint, uint256 maxPrint, uint64 expiresAt);

    /// @notice Emitted when the Curator adopts the latest proven print beyond the band as the pending print,
    /// under the Guardian's approval
    /// @dev The rate is the print OracleZk stored when the call executed, not the one in view when a delayed
    /// call was scheduled. The gate serves it ACTIVATION_DELAY after this event
    /// @param currencyId The currency
    /// @param rate The adopted print, fiat per USD, WAD
    /// @param publishedAt The print's signed observation time, Unix seconds
    event AnchorReset(bytes32 indexed currencyId, uint256 rate, uint64 publishedAt);

    /// @notice Emitted when the Curator sets a currency's guard, and at registration
    /// @param currencyId The currency
    /// @param bandBps The maximum move of one print, in bps
    /// @param moveBudgetBps The maximum sum of moves per window, in bps
    /// @param tauO The maximum print age, in seconds
    /// @param tauM The move window length, in seconds
    /// @param tauStale The live age after which the rate is stale, in seconds
    event GuardTuned(
        bytes32 indexed currencyId, uint256 bandBps, uint256 moveBudgetBps, uint256 tauO, uint256 tauM, uint256 tauStale
    );

    /// @notice Sets up the gate's proxy: creates the OracleZk proxy this gate works with
    /// @dev Runs once, inside the proxy's construction. The implementation itself can never be initialized
    /// @param zkLogic The OracleZk logic, built with the same core
    function initialize(address zkLogic) external;

    /// @notice Admits a currency, seeding its live rate and guard. No proof is needed
    /// @dev Curator only, one call per currency. The genesis rate is a governance decision taken as given
    /// within the admitted rates, strictly above RATE_FLOOR and strictly below RATE_CEILING, and it starts the
    /// staleness clock now, so a currency with no accepted proof becomes stale after tauStale.
    /// Proofs can move the rate only after bindProofRequest
    /// @param currencyId The currency, as keccak256(bytes(currencyName)), as in ViFiFactory
    /// @param genesisRate Fiat per USD, WAD. A governance seed, not a proven print; reverts outside the
    /// admitted rates
    /// @param limits The bps limits and durations in seconds, within the compiled bounds
    function registerCurrency(bytes32 currencyId, uint256 genesisRate, DataTypes.OracleGuardParams calldata limits)
        external;

    /// @notice Binds or replaces a registered currency's proof request; prints must carry a zk proof of it
    /// @dev Curator only. A later call replaces the request, so a currency survives its source changing its
    /// API. Only a proof of the exact bound request can publish, so a submitter cannot pick another number
    /// from the same site. Until the first call, OracleZk refuses every publish for the currency and the gate
    /// holds the genesis rate. The factory admits a currency only once this is bound (isBound). Each call
    /// deletes OracleZk's stored print and the gate's pending print, and takes the pending print's charge
    /// back if its window is still open; a pending reset is deleted too, and its charge stays spent. It keeps
    /// the live rate and its clock, including a pending print whose delay has passed, which the gate already
    /// serves. A new proof must then be newer than every print the gate has accepted, a dropped one included
    /// @param currencyId The registered currency
    /// @param request The Reclaim verifier, the date format of the source, the oldest source observation a print
    /// may carry in seconds (from one day up to the gate's longest tauStale, else OracleZk refuses the call
    /// with OracleZk__SourceAgeOutOfRange), the HTTPS prefix, and the hash of the exact request JSON
    function bindProofRequest(bytes32 currencyId, DataTypes.RateProofRequestParams calldata request) external;

    /// @notice Commits a pending print whose delay has passed, then judges the currency's latest published
    /// print against the live rate
    /// @dev Permissionless. The gate reads the print from its own OracleZk, so a caller cannot supply a rate;
    /// it can only ask the gate to judge a print that is already proven. OracleZk.publishRate calls this in
    /// the publishing transaction. Anyone may call it again: after a Curator retune to re-judge a rejected
    /// print, or after a deadline to commit the pending print, which the OTC desk waits for. The band and
    /// the move budget are measured from the live rate. An accepted print becomes the pending print and goes
    /// live ACTIVATION_DELAY later by time alone: rate and isStale serve it from its deadline with or without
    /// a poke, while isPending stays true until a poke commits it. A newer accepted print replaces the
    /// pending one and keeps its deadline; the replaced print's charge is taken back first if its window is
    /// still open. A print that fails
    /// leaves the pending print in place, and a later poke judges it against that print once it is live. A
    /// newer unchanged print goes live at once, refreshes freshness without spending budget and replaces any
    /// pending print other than a reset. Until a resetAnchor print's deadline, every newer fresh print is
    /// refused with PENDING_RESET and stays stored; from the deadline a poke commits the reset first and then
    /// judges the stored print against it. A print at or below RATE_FLOOR or at or above RATE_CEILING is
    /// refused with OUT_OF_RANGE, never pending and never live, and the live rate then ages like any rate
    /// with no accepted print. A print signed under a verifier epoch that is no longer current
    /// reads as no print (NO_PRINT) until a proof signed under the current epoch is published. Reverts only
    /// for an unregistered currency, or when the bound verifier reverts on currentEpoch while a print is
    /// stored. In that case a matured pending print is not committed: rate and isStale still serve it, but
    /// isPending stays true and the OTC desk stays shut until a Curator rebind clears the stored print. A
    /// rejected print changes no state other than the commit
    /// @param currencyId The registered currency
    /// @return accepted True when the print passed the freshness, range, band and move-budget checks. False with
    /// ALREADY_ACCEPTED when no newer print exists, also for a poke that only commits a pending print
    /// @return newRate The accepted rate, fiat per USD, WAD; zero when rejected. Unless it equals the live
    /// rate, the gate serves it only from the deadline in PrintAccepted. A proof establishes where a rate
    /// came from, not that it is correct
    /// @return reason Why the print was rejected; NONE on acceptance
    function poke(bytes32 currencyId) external returns (bool accepted, uint256 newRate, DataTypes.RejectReason reason);

    /// @notice Approves one anchor reset of a currency to a print inside a price range
    /// @dev Guardian only, acts at once. The approval is for this currency and this exact range, holds for
    /// RESET_APPROVAL_LAPSE, and the reset that names the range uses it up. A new approval of the currency
    /// replaces the earlier one and restarts the lapse, so approving the range 0 to 0, in which no print
    /// lies, withdraws it. It adopts no print and moves no rate: the Curator's resetAnchor does. Approve a
    /// tight range around the rate the official source shows, since the reset adopts whatever print inside
    /// it OracleZk stores when the Curator executes
    /// @param currencyId The registered currency
    /// @param minPrint The lowest print to approve, fiat per USD, WAD
    /// @param maxPrint The highest print to approve, fiat per USD, WAD; at least minPrint
    function approveAnchorReset(bytes32 currencyId, uint256 minPrint, uint256 maxPrint) external;

    /// @notice Adopts the latest proven print as the pending print when it lies outside the band of the live
    /// rate, so the gate can follow a real step larger than the widest band in one move
    /// @dev Curator only, and only under the Guardian's approval of this currency and this exact range, so
    /// the Curator alone cannot move the rate beyond the band. Without an approval, with an expired one or
    /// with a different range it reverts, each with its own error. A reset that reverts leaves the approval
    /// in place; one that succeeds uses it up. A delayed Curator schedules it and the Guardian can cancel it
    /// during the delay.
    /// The print adopted is the one OracleZk stores when the call executes, not when it was scheduled, and
    /// anyone can publish a newer or older proof before then. So publish a fresh proof in the same
    /// transaction as the call, and give a range that holds every rate both signers accept. The print must
    /// be nonzero, within the admitted rates, newer than the live and any pending print, no older than tauO,
    /// inside the range and outside the band of the live rate; each refusal has its own error. A print
    /// signed under a retired verifier epoch counts as no print, so publish the fresh proof first. The
    /// print's signed time becomes
    /// the order key, so an older proof cannot publish afterwards. It replaces any pending print, which gives
    /// its charge back first, and waits a full ACTIVATION_DELAY of its own: rate and isStale serve it from
    /// its deadline, and isPending, which shuts the OTC desk, stays true until a poke commits it. It charges
    /// the current window's whole move budget, so ordinary prints cannot move the rate again before that
    /// window ends. The move budget does not limit later resets.
    /// If this window ends before the reset's deadline, its charge expires before the reset goes live.
    /// The approved range, the Curator's execution delay and the Guardian's approval and veto bound each
    /// reset. Nothing gives the charge back. No poke replaces it. A rebind before its deadline deletes it and
    /// keeps the charge; a rebind after its deadline commits it. A proof establishes where a rate came from,
    /// not that it is correct
    /// @param currencyId The registered currency
    /// @param minPrint The lowest print accepted, fiat per USD, WAD; the range the Guardian approved
    /// @param maxPrint The highest print accepted, fiat per USD, WAD; the range the Guardian approved
    function resetAnchor(bytes32 currencyId, uint256 minPrint, uint256 maxPrint) external;

    /// @notice Sets all of a currency's guard values at once, within their compiled bounds
    /// @dev Curator only. Keeps the live rate, the clock, the spent budget and the current window end. A
    /// changed tauM applies after the current window. No tuning call clears spent budget. A spent budget can
    /// leave the currency stale when tauM plus tauO plus ACTIVATION_DELAY exceeds tauStale. A pending print
    /// stays pending as it was judged and goes live at its deadline; the new guard applies to the next print
    /// @param currencyId The registered currency
    /// @param limits The bps limits and durations in seconds. tauStale must exceed tauO and the
    /// per-print band must fit within the move budget
    function setGuard(bytes32 currencyId, DataTypes.OracleGuardParams calldata limits) external;

    /// @notice Sets a currency's per-print band within its compiled bounds
    /// @dev Curator only. Does not clear the spent move budget or restart the live clock
    /// @param currencyId The registered currency
    /// @param bandBps The maximum absolute change of one print, in bps, at most the move budget
    function setBandBps(bytes32 currencyId, uint64 bandBps) external;

    /// @notice Sets a currency's move budget within its compiled bounds
    /// @dev Curator only. Does not clear the spent move budget or restart the live clock
    /// @param currencyId The registered currency
    /// @param moveBudgetBps The maximum total absolute change per window, in bps, at least the per-print band
    function setMoveBudgetBps(bytes32 currencyId, uint64 moveBudgetBps) external;

    /// @notice Sets a currency's maximum observation age within its compiled bounds
    /// @dev Curator only. Does not clear the spent move budget or restart the live clock
    /// @param currencyId The registered currency
    /// @param tauO The maximum signed observation age, in seconds
    function setTauO(bytes32 currencyId, uint64 tauO) external;

    /// @notice Sets a currency's move window within its compiled bounds
    /// @dev Curator only. Does not clear the spent move budget or restart the live clock. A spent budget
    /// can leave the currency stale when tauM plus tauO plus ACTIVATION_DELAY exceeds tauStale
    /// @param currencyId The registered currency
    /// @param tauM The length of future fixed windows, in seconds
    function setTauM(bytes32 currencyId, uint64 tauM) external;

    /// @notice Sets a currency's staleness bound within its compiled bounds
    /// @dev Curator only. Does not clear the spent move budget or restart the live clock
    /// @param currencyId The registered currency
    /// @param tauStale The maximum live age before the rate is stale, in seconds
    function setTauStale(bytes32 currencyId, uint64 tauStale) external;

    /// @notice Returns a currency's full stored gate state: guard, live rate, pending print, clock and move
    /// window
    /// @dev Raw storage, not the served rate. Once a pending print's deadline has passed, rate and isStale
    /// serve it while these fields still show it as pending, until a poke commits it. Read rate and isStale
    /// for pricing and funding
    /// @param currencyId The currency
    /// @return state The stored state; all zero if the currency is not registered
    function currencyState(bytes32 currencyId) external view returns (DataTypes.OracleGateState memory state);

    /// @notice Returns the signed time of the newest print the gate has accepted, pending, live or dropped by a
    /// rebind
    /// @dev OracleZk refuses a proof that is not newer than this, so a print the gate rejected never blocks
    /// an older proof the gate has not judged
    /// @param currencyId The currency
    /// @return publishedAt Unix seconds; zero before the first accepted print
    function lastAcceptedPublishedAt(bytes32 currencyId) external view returns (uint64 publishedAt);

    /// @notice Returns the Guardian's standing anchor reset approval for a currency
    /// @dev The approval stays in storage after it lapses until the next approval replaces it, so check
    /// approvedAt against RESET_APPROVAL_LAPSE. A reset uses it up, which zeroes it
    /// @param currencyId The currency
    /// @return approval The approved range and the time of approval; approvedAt is zero if none stands
    function resetApproval(bytes32 currencyId) external view returns (DataTypes.OracleResetApproval memory approval);

    /// @notice Returns the chain's OracleZk proxy, created when this gate was set up
    /// @return value The OracleZk address
    function zk() external view returns (address value);

    /// @notice Returns whether a currency has a proof request bound, so proofs can move its rate
    /// @param currencyId The currency
    /// @return bound True once bindProofRequest has run for the currency
    function isBound(bytes32 currencyId) external view returns (bool bound);
}
