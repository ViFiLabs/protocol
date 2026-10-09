// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {IRent} from "src/interfaces/core/IRent.sol";
import {IVARQ} from "src/interfaces/core/IVARQ.sol";
import {IOTCDesk} from "src/interfaces/core/IOTCDesk.sol";
import {ICircuitBreaker} from "src/interfaces/core/ICircuitBreaker.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {IRealizer} from "src/interfaces/core/IRealizer.sol";

/// @notice Interface for the core, assembled from the slices in src/interfaces/core/
/// @dev Events not yet moved to a slice are still declared here
interface IMetaVifi is IRent, IVARQ, IOTCDesk, ICircuitBreaker, ITerminator, IRealizer {
    /**
     * @notice Records a venue's admission and fixed risk row.
     * @param  adapter The admitted synchronous USDC adapter.
     * @param  params  The principal cap [USDC 6d], gain ceiling [bps], fixed maximum price age
     *                 [seconds, 1 day..30 days], and freeze window [seconds, 0..pauseMax].
     */
    event AdapterListed(address indexed adapter, DataTypes.AdmissionParams params);

    /**
     * @notice Records the removal of a fully unwound venue from the registry.
     * @param  adapter The delisted adapter.
     */
    event AdapterDelisted(address indexed adapter);

    /**
     * @notice Records one step of a venue's exposure cap.
     * @param  adapter The listed adapter.
     * @param  newCap  The new principal cap [USDC 6d].
     */
    event AdapterCapStepped(address indexed adapter, uint256 newCap);

    /**
     * @notice Reports an unreadable or stale venue during marking, or an unreadable venue during funding.
     * @param  adapter The unreadable or stale venue.
     * @param  heldValue The unchanged recognition watermark used as fallback [USDC 6d].
     */
    event AdapterUnreadable(address indexed adapter, uint256 heldValue);

    /**
     * @notice Reports that a trusted venue's price is old.
     * @dev Emitted by every mark while `age` is at least 70% of `maxAge` and no greater than
     *      `maxAge`. Past `maxAge`, the venue is silent and `AdapterUnreadable` is emitted instead.
     * @param  adapter The trusted venue.
     * @param  age The price age in seconds.
     * @param  maxAge The venue's maximum trusted price age in seconds.
     */
    event AdapterPriceAging(address indexed adapter, uint256 age, uint256 maxAge);

    /**
     * @notice The Owner collected `amount` of the manager purse `T_U` (#239).
     * @dev    `friction` is what the AYC venue kept beyond the dollars it delivered, booked against
     *         the float `A_U` rather than the purse; 0 when idle USDC covered the payment.
     * @param  to       The recipient the Owner named, which need not be the caller (#239).
     * @param  amount   The dollars paid out of `T_U`, USDC 6 dp.
     * @param  friction The venue friction the float bore, USDC 6 dp.
     */
    event ManagerFeeCollected(address indexed to, uint256 amount, uint256 friction);

    /**
     * @notice Announces a sweep of `ccy`'s ssAMM: value in the pool that no live or pending share
     *         owns left it, the FT into the core's parked book and the rwaFiat to the Issuer (#81).
     * @dev    TWO SOURCES, ONE EVENT. Tokens and ERC-6909 claims sent straight to the hook sit above
     *         its reserve ledger and are swept whenever they exist. The reserves themselves are
     *         swept only once the locked `address(0)` row is their sole owner, after the last
     *         Guarantor has left, and that sweep also resets the row so the pool reopens empty.
     * @param  ccy          The currency whose ssAMM was swept.
     * @param  ftToZF       The FT credited to `Z_F`, WAD.
     * @param  fiatToIssuer The rwaFiat paid to the currency's Issuer, in the token's own decimals.
     */
    event ssAMMSwept(bytes32 indexed ccy, uint256 ftToZF, uint256 fiatToIssuer);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  Oracle (OracleGate, OracleZk)             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /**
     * @notice The gate admitted a currency at its governance genesis rate.
     * @param  currencyId  The VFE, as `keccak256(bytes(currencyName))`.
     * @param  genesisRate Fiat per USD, WAD. Not a proven print.
     */
    event OracleCurrencyRegistered(bytes32 indexed currencyId, uint256 genesisRate);

    /**
     * @notice The gate accepted a proven print as the currency's rate.
     * @param  currencyId  The VFE.
     * @param  rate        The accepted rate, fiat per USD, WAD.
     * @param  publishedAt The proof's signed observation time.
     * @param  windowTotal The move spent in the current window after this print, bps.
     */
    event PrintAccepted(bytes32 indexed currencyId, uint256 rate, uint64 publishedAt, uint256 windowTotal);

    /**
     * @notice The gate judged a proven print and kept the last accepted rate.
     * @param  currencyId  The VFE.
     * @param  reason      Which guard check refused it.
     * @param  offeredRate The refused print, fiat per USD, WAD; zero for NO_PRINT.
     */
    event PrintRejected(bytes32 indexed currencyId, DataTypes.RejectReason reason, uint256 offeredRate);

    /**
     * @notice The Curator set a currency's guard (also emitted at registration).
     * @param  currencyId    The VFE.
     * @param  bandBps       Maximum move of one print, bps.
     * @param  moveBudgetBps Maximum sum of moves per window, bps.
     * @param  tauO          Maximum print age, seconds.
     * @param  tauM          Move window length, seconds.
     * @param  tauStale      Acceptance age after which the rate is stale, seconds.
     */
    event GuardTuned(
        bytes32 indexed currencyId, uint256 bandBps, uint256 moveBudgetBps, uint256 tauO, uint256 tauM, uint256 tauStale
    );

    /**
     * @notice OracleZk stored a verified print; the gate judges it in the same call.
     * @param  currencyId  The VFE.
     * @param  rate        The proven rate, fiat per USD, WAD.
     * @param  publishedAt The proof's signed observation time.
     * @param  submitter   Whoever submitted the proof.
     */
    event RatePublished(bytes32 indexed currencyId, uint256 rate, uint64 publishedAt, address indexed submitter);

    /**
     * @notice The Curator bound or replaced a currency's proof request.
     * @param  currencyId       The VFE.
     * @param  verifier         The Reclaim verifier proofs must pass.
     * @param  trustedUrlPrefix The HTTPS prefix the request URL must start with.
     * @param  parametersHash   keccak256 of the one approved request JSON.
     */
    event ProofRequestBound(
        bytes32 indexed currencyId, address indexed verifier, string trustedUrlPrefix, bytes32 parametersHash
    );
}
