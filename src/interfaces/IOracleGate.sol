// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IRateSource} from "src/interfaces/IRateSource.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @dev The gate's events are declared on `IMetaVifi`, the protocol's one event surface.
interface IOracleGate is IRateSource {
    /**
     * @notice Admit a currency: seed its accepted rate and guard. No proof is needed.
     * @dev    Curator-only, one call per currency. The genesis rate is a governance decision,
     *         taken as given (core-maths Definition 10), and starts the staleness clock now, so a
     *         currency with no accepted proof degrades after tauStale. Proofs can move the rate
     *         only after bindProofRequest.
     * @param  currencyId  keccak256(bytes(currencyName)), as in ViFiFactory.
     * @param  genesisRate Fiat per USD, 18 decimals. A governance seed, not a proven print.
     * @param  limits      Bps limits and durations in seconds, within the compiled bounds.
     */
    function registerCurrency(bytes32 currencyId, uint256 genesisRate, DataTypes.OracleGuardParams calldata limits)
        external;

    /**
     * @notice Bind or replace a registered currency's proof request; prints must carry a zk proof of it.
     * @dev    Curator-only. A later call replaces the request, so a currency survives its source
     *         changing its API. Only a proof of the exact bound request can publish, so a submitter
     *         cannot pick another number from the same site. Until the first call, OracleZk refuses
     *         every publish for the currency and the gate holds the genesis rate. The factory
     *         admits a currency only once this is bound (`isBound`).
     * @param  currencyId Registered currency identifier.
     * @param  request    Reclaim verifier, HTTPS prefix, and hash of the exact request JSON.
     */
    function bindProofRequest(bytes32 currencyId, DataTypes.RateProofRequestParams calldata request) external;

    /**
     * @notice Validate a currency's latest published print and accept it or hold the last rate.
     * @dev    Permissionless. The gate reads the print from its own OracleZk, so a caller cannot
     *         supply a rate; it can only ask the gate to judge a print that is already proven.
     *         OracleZk.publishRate calls this in the publishing transaction. Anyone may call it again,
     *         for example after a Curator retune, to re-judge a print the gate rejected.
     *         Reverts only for an unregistered currency. A rejected print changes no state.
     *         Moves round up to bps and accumulate as absolute moves, not net displacement.
     * @param  currencyId Registered currency identifier.
     * @return accepted True when the print passed freshness, band, and move-budget checks.
     * @return newRate  The accepted rate, fiat per USD, 18 decimals; zero when rejected. A proof
     *                  establishes origin, not correctness.
     * @return reason   Why the print was rejected; NONE on acceptance.
     */
    function poke(bytes32 currencyId) external returns (bool accepted, uint256 newRate, DataTypes.RejectReason reason);

    /**
     * @notice Set all of a currency's guard values atomically within their compiled bounds.
     * @dev    Curator-only. Keeps the accepted rate, clock, spent budget, and current window end.
     *         A changed tauM applies after the current window. No tuning call clears spent budget.
     * @param  currencyId Registered currency identifier.
     * @param  limits     Bps limits and durations in seconds. tauStale must exceed tauO.
     */
    function setGuard(bytes32 currencyId, DataTypes.OracleGuardParams calldata limits) external;

    /**
     * @notice Tune a currency's per-print band within its compiled bounds.
     * @dev    Curator-only. Does not clear the spent move budget or refresh acceptance time.
     * @param  currencyId Registered currency identifier.
     * @param  bandBps    Maximum per-print absolute change, bps.
     */
    function setBandBps(bytes32 currencyId, uint64 bandBps) external;

    /**
     * @notice Tune a currency's move budget within its compiled bounds.
     * @dev    Curator-only. Does not clear the spent move budget or refresh acceptance time.
     * @param  currencyId    Registered currency identifier.
     * @param  moveBudgetBps Maximum total absolute change per window, bps.
     */
    function setMoveBudgetBps(bytes32 currencyId, uint64 moveBudgetBps) external;

    /**
     * @notice Tune a currency's maximum observation age within its compiled bounds.
     * @dev    Curator-only. Does not clear the spent move budget or refresh acceptance time.
     * @param  currencyId Registered currency identifier.
     * @param  tauO       Maximum signed observation age, seconds.
     */
    function setTauO(bytes32 currencyId, uint64 tauO) external;

    /**
     * @notice Tune a currency's move window within its compiled bounds.
     * @dev    Curator-only. Does not clear the spent move budget or refresh acceptance time.
     * @param  currencyId Registered currency identifier.
     * @param  tauM       Length of future fixed windows, seconds.
     */
    function setTauM(bytes32 currencyId, uint64 tauM) external;

    /**
     * @notice Tune a currency's staleness bound within its compiled bounds.
     * @dev    Curator-only. Does not clear the spent move budget or refresh acceptance time.
     * @param  currencyId Registered currency identifier.
     * @param  tauStale   Maximum acceptance age before funding degrades, seconds.
     */
    function setTauStale(bytes32 currencyId, uint64 tauStale) external;

    /**
     * @notice Read a currency's full gate state: guard, anchor, clock, and move window.
     * @dev    The accepted rate may be stale; use isStale before trusting it for funding.
     * @param  currencyId Currency identifier.
     * @return state The stored state; all zero if the currency is not registered.
     */
    function currencyState(bytes32 currencyId) external view returns (DataTypes.OracleGateState memory state);

    /**
     * @notice The chain's OracleZk, deployed by this gate's constructor.
     * @return value The OracleZk address.
     */
    function zk() external view returns (address value);

    /**
     * @notice Whether a currency has a proof request bound, so proofs can move its rate.
     * @param  currencyId Currency identifier.
     * @return bound True once `bindProofRequest` has run for the currency.
     */
    function isBound(bytes32 currencyId) external view returns (bool bound);
}
