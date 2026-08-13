// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {Dollars, Fiat} from "src/utils/Money.sol";

/// @notice Canonical read lens over ViFiCore (spec 3.8.1, the StateView
/// pattern): unprivileged, replaceable, holding no state but the core
/// address. Decodes the published ERC-7201 namespace, the sequential v4
/// balance tables, and the computed transient delta slots into named getters.
/// @dev Every value is a LIVE read of booked ledger state. Reads move with
/// swaps and marks inside a block and MUST NOT be treated as settlement
/// prices or hard floors by integrators. A redeploy supersedes the lens
/// without any core change; consumers pin by address.
interface IViFiLens {
    /**
     * @notice The core this lens decodes.
     * @return core_ The immutable ViFiCore binding.
     */
    function core() external view returns (IViFiCore core_);

    /**
     * @notice Lens suite version, recorded per deployment (see #63 posture).
     * @return version_ Semver string, e.g. "1.0.0".
     */
    function version() external pure returns (string memory version_);

    /**
     * @notice A_U, the singleton allocatable USDC float.
     * @dev Live booked value in 18d WAD; excludes AYC positions and every
     *      VFE bucket. Not a custody read: donations do not move it.
     * @return aU The float. // 18d
     */
    function float() external view returns (Dollars aU);

    /**
     * @notice W_F, a currency's true circulating vFiat (the aggregate over
     *         the modality leaves, I9).
     * @dev The off-chain-reader guard (overview spec 5): the ERC20 proxy's
     *      totalSupply() reports ONLY the tokenized leaf W_tkn_F. Consumers
     *      needing circulating supply MUST read this, never the token.
     * @param ccy The versioned currency id.
     * @return wF Circulating vFiat. // 18d
     */
    function circulatingSupply(bytes32 ccy) external view returns (Fiat wF);

    /**
     * @notice The S_F location tree's leaves for one currency.
     * @dev Live booked values; components of I9 (wF == wTknF + xSynF) and
     *      the S_F conservation row. Order fixed by overview spec 5.
     * @param ccy The versioned currency id.
     * @return wTknF Tokenized leaf (ERC-6909 table total). // 18d
     * @return xSynF Book-entry leaf (sum of wrapper books' synthetic legs). // 18d
     * @return yF vpAMM fiat reserve. // 18d
     * @return zF Parked fiat book. // 18d
     */
    function supplyBreakdown(bytes32 ccy) external view returns (Fiat wTknF, Fiat xSynF, Fiat yF, Fiat zF);

    /**
     * @notice An owner's in-core vFiat balance (the ERC-6909 tokenized leaf),
     *         decoded from the sequential v4 base slots.
     * @dev Equals the core's public `balanceOf(owner, uint256(ccy))`; hosted
     *      here so both storage regimes decode through one read surface.
     * @param owner The balance holder.
     * @param ccy The versioned currency id (the 6909 id is uint256(ccy)).
     * @return balance The holder's tokenized vFiat. // 18d
     */
    function vFiatBalanceOf(address owner, bytes32 ccy) external view returns (uint256 balance);

    /**
     * @notice A target's live delta in an asset during an open lock.
     * @dev Transient state (EIP-1153) via exttload of the shared
     *      CurrencyDelta slot; zero outside a lock. Sign convention:
     *      positive = the core owes the target; negative = the target owes
     *      the core. Meaningful only to same-transaction readers (routers,
     *      integrations composing plans); indexers reading between
     *      transactions always observe zero.
     * @param target The delta holder (a locker or settlement counterparty).
     * @param key The asset key (external token address widened, or vFiat id).
     * @return delta The live signed delta.
     */
    function currencyDelta(address target, bytes32 key) external view returns (int256 delta);
}
