// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Interface for the oracle gate, which judges proven prints and holds each currency's accepted rate
interface IOracleGate is IRateSource {
    /// @notice Emitted when the gate admits a currency at its governance genesis rate
    /// @param currencyId The currency, as keccak256(bytes(currencyName))
    /// @param genesisRate Fiat per USD, WAD. Not a proven print
    event OracleCurrencyRegistered(bytes32 indexed currencyId, uint256 genesisRate);

    /// @notice Emitted when the gate accepts a proven print as the currency's rate
    /// @param currencyId The currency
    /// @param rate The accepted rate, fiat per USD, WAD
    /// @param publishedAt The proof's signed observation time, Unix seconds
    /// @param windowTotal The move spent in the current window after this print, in bps
    event PrintAccepted(bytes32 indexed currencyId, uint256 rate, uint64 publishedAt, uint256 windowTotal);

    /// @notice Emitted when the gate judges a proven print and keeps the last accepted rate
    /// @param currencyId The currency
    /// @param reason Which guard check refused it
    /// @param offeredRate The refused print, fiat per USD, WAD; zero for NO_PRINT
    event PrintRejected(bytes32 indexed currencyId, DataTypes.RejectReason reason, uint256 offeredRate);

    /// @notice Emitted when the Curator sets a currency's guard, and at registration
    /// @param currencyId The currency
    /// @param bandBps The maximum move of one print, in bps
    /// @param moveBudgetBps The maximum sum of moves per window, in bps
    /// @param tauO The maximum print age, in seconds
    /// @param tauM The move window length, in seconds
    /// @param tauStale The acceptance age after which the rate is stale, in seconds
    event GuardTuned(
        bytes32 indexed currencyId, uint256 bandBps, uint256 moveBudgetBps, uint256 tauO, uint256 tauM, uint256 tauStale
    );

    /// @notice Admits a currency, seeding its accepted rate and guard. No proof is needed
    /// @dev Curator only, one call per currency. The genesis rate is a governance decision taken as given,
    /// and it starts the staleness clock now, so a currency with no accepted proof degrades after tauStale.
    /// Proofs can move the rate only after bindProofRequest
    /// @param currencyId The currency, as keccak256(bytes(currencyName)), as in ViFiFactory
    /// @param genesisRate Fiat per USD, WAD. A governance seed, not a proven print
    /// @param limits The bps limits and durations in seconds, within the compiled bounds
    function registerCurrency(bytes32 currencyId, uint256 genesisRate, DataTypes.OracleGuardParams calldata limits)
        external;

    /// @notice Binds or replaces a registered currency's proof request; prints must carry a zk proof of it
    /// @dev Curator only. A later call replaces the request, so a currency survives its source changing its
    /// API. Only a proof of the exact bound request can publish, so a submitter cannot pick another number
    /// from the same site. Until the first call, OracleZk refuses every publish for the currency and the gate
    /// holds the genesis rate. The factory admits a currency only once this is bound (isBound)
    /// @param currencyId The registered currency
    /// @param request The Reclaim verifier, the HTTPS prefix, and the hash of the exact request JSON
    function bindProofRequest(bytes32 currencyId, DataTypes.RateProofRequestParams calldata request) external;

    /// @notice Judges a currency's latest published print, accepting it or holding the last rate
    /// @dev Permissionless. The gate reads the print from its own OracleZk, so a caller cannot supply a rate;
    /// it can only ask the gate to judge a print that is already proven. OracleZk.publishRate calls this in
    /// the publishing transaction, and anyone may call it again, for example after a Curator retune, to
    /// re-judge a rejected print. A newer unchanged print can refresh freshness without spending budget.
    /// Reverts only for an unregistered currency. A rejected print changes no state
    /// @param currencyId The registered currency
    /// @return accepted True when the print passed the freshness, band and move-budget checks
    /// @return newRate The accepted rate, fiat per USD, WAD; zero when rejected. A proof establishes where a
    /// rate came from, not that it is correct
    /// @return reason Why the print was rejected; NONE on acceptance
    function poke(bytes32 currencyId) external returns (bool accepted, uint256 newRate, DataTypes.RejectReason reason);

    /// @notice Sets all of a currency's guard values at once, within their compiled bounds
    /// @dev Curator only. Keeps the accepted rate, the clock, the spent budget and the current window end. A
    /// changed tauM applies after the current window. No tuning call clears spent budget. A spent budget can
    /// leave the currency stale when tauM plus tauO exceeds tauStale
    /// @param currencyId The registered currency
    /// @param limits The bps limits and durations in seconds. tauStale must exceed tauO and the
    /// per-print band must fit within the move budget
    function setGuard(bytes32 currencyId, DataTypes.OracleGuardParams calldata limits) external;

    /// @notice Sets a currency's per-print band within its compiled bounds
    /// @dev Curator only. Does not clear the spent move budget or refresh the acceptance time
    /// @param currencyId The registered currency
    /// @param bandBps The maximum absolute change of one print, in bps, at most the move budget
    function setBandBps(bytes32 currencyId, uint64 bandBps) external;

    /// @notice Sets a currency's move budget within its compiled bounds
    /// @dev Curator only. Does not clear the spent move budget or refresh the acceptance time
    /// @param currencyId The registered currency
    /// @param moveBudgetBps The maximum total absolute change per window, in bps, at least the per-print band
    function setMoveBudgetBps(bytes32 currencyId, uint64 moveBudgetBps) external;

    /// @notice Sets a currency's maximum observation age within its compiled bounds
    /// @dev Curator only. Does not clear the spent move budget or refresh the acceptance time
    /// @param currencyId The registered currency
    /// @param tauO The maximum signed observation age, in seconds
    function setTauO(bytes32 currencyId, uint64 tauO) external;

    /// @notice Sets a currency's move window within its compiled bounds
    /// @dev Curator only. Does not clear the spent move budget or refresh the acceptance time. A spent budget
    /// can leave the currency stale when tauM plus tauO exceeds tauStale
    /// @param currencyId The registered currency
    /// @param tauM The length of future fixed windows, in seconds
    function setTauM(bytes32 currencyId, uint64 tauM) external;

    /// @notice Sets a currency's staleness bound within its compiled bounds
    /// @dev Curator only. Does not clear the spent move budget or refresh the acceptance time
    /// @param currencyId The registered currency
    /// @param tauStale The maximum acceptance age before funding degrades, in seconds
    function setTauStale(bytes32 currencyId, uint64 tauStale) external;

    /// @notice Returns a currency's full gate state: guard, anchor, clock and move window
    /// @dev The accepted rate may be stale; check isStale before trusting it for funding
    /// @param currencyId The currency
    /// @return state The stored state; all zero if the currency is not registered
    function currencyState(bytes32 currencyId) external view returns (DataTypes.OracleGateState memory state);

    /// @notice Returns the chain's OracleZk, deployed by this gate's constructor
    /// @return value The OracleZk address
    function zk() external view returns (address value);

    /// @notice Returns whether a currency has a proof request bound, so proofs can move its rate
    /// @param currencyId The currency
    /// @return bound True once bindProofRequest has run for the currency
    function isBound(bytes32 currencyId) external view returns (bool bound);
}
