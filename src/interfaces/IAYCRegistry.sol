// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

interface IAYCRegistry {
    /**
     * @notice Lists a synchronous USDC venue and fixes its admission row.
     * @dev    Curator-gated through governance, including its execution delay. A venue cannot
     *         be listed twice while it is listed. No assets move at listing. The cap may be at
     *         most the ramp's initial share of AUM; only the first listing in the core's life
     *         skips that bound. After listing, only the cap moves, through stepAdapterCap. A
     *         zero cap blocks deposits but does not remove the venue; use delistAdapter for that.
     *         A price older than maxAge makes the venue silent. A silent venue with a non-zero
     *         watermark closes the doors that strike a vault price: VifiUSDC.deposit, mint, and
     *         fulfillEpoch. The freeze lasts freezeWindow from the first mark that sees the
     *         silence; zero means no freeze.
     * @param  venue  The adapter bound to this core and its USDC token.
     * @param  params The principal cap [USDC 6d], gain ceiling [bps, 0..10,000], fixed maximum
     *                price age [seconds, 1 day..30 days], and freeze window [seconds, 0..pauseMax].
     */
    function listAdapter(address venue, DataTypes.AdmissionParams calldata params) external;

    /**
     * @notice Steps a listed venue's principal cap inside the exposure-cap ramp.
     * @dev    Curator-gated through governance, including its execution delay. A cut is always
     *         allowed and moves no ledger; a cap below the live position liquidates nothing. At
     *         zero the venue takes no deposit and books no gain, but still pays out and marks its
     *         losses. A raise waits the ramp window after the listing or the last raise, adds at
     *         most the step share of AUM, and reaches at most the ceiling share. A raise from zero
     *         needs a trusted read and first pays the venue's value above its watermark into idle
     *         USDC; a venue that cannot pay stays closed. AUM is idle USDC plus the priced AYC
     *         total when the step runs, so a donation lifts the bounds by their share of it.
     * @param  venue  The listed adapter.
     * @param  newCap The new principal cap [USDC 6d]. A value at 18 decimals exceeds the ceiling.
     */
    function stepAdapterCap(address venue, uint256 newCap) external;

    /**
     * @notice Removes a fully unwound venue from the registry.
     * @dev    Curator-gated through governance, including its execution delay. Reverts unless the
     *         venue has zero principal, zero recognition watermark (aycMarked), and a successful
     *         valuation read of zero. An unreadable venue cannot be delisted, because a failed
     *         read does not prove the venue is empty. Other venues keep their listing order, which
     *         is the payment order. The venue starts with no watermark if it is listed again.
     * @param  venue The listed adapter.
     */
    function delistAdapter(address venue) external;

    /**
     * @notice Deploys idle USDC into a listed venue within its principal cap.
     * @dev    Allocator-gated and paused by the global stop. Cap checks use remaining cost basis,
     *         never the donation-sensitive valuation. Assets back all buckets together, so the
     *         deposit is not bounded by allocatable float. Token transfer enforces idle custody.
     *         No bucket moves except actual deposit friction, which is charged to float. It
     *         reverts when the venue is silent (unreadable or older than maxAge), because it moves
     *         existing backing and adds none.
     * @param  venue  The listed adapter.
     * @param  amount The nominal deposit [USDC 6d].
     */
    function deployIdle(address venue, uint256 amount) external;

    /**
     * @notice Returns a venue's admission row, with its current cap.
     * @dev    An unlisted address returns zeros. Use enumeration to distinguish a zero-cap listing.
     * @param  venue  The adapter address.
     * @return params The principal cap [USDC 6d], gain ceiling [bps], fixed maximum price age
     *                [seconds, 1 day..30 days], and freeze window [seconds, 0..pauseMax].
     */
    function admissionParams(address venue) external view returns (DataTypes.AdmissionParams memory params);

    /**
     * @notice Returns the number of listed venues.
     * @return count The number of venues, including zero-cap and empty venues that are not delisted.
     */
    function adapterCount() external view returns (uint256 count);

    /**
     * @notice Returns a venue in listing order, which is also the payment order.
     * @param  index The zero-based listing index; an out-of-range index reverts.
     * @return venue The listed adapter.
     */
    function adapters(uint256 index) external view returns (address venue);

    /**
     * @notice Returns aggregate AYC value, the silent venues, and the held value that closes the
     *         vault's price doors.
     * @dev    Values depend on external vault previews and can change or be manipulated. A held
     *         watermark is stale, not a promise of cash. Never use `total` as a settlement price or
     *         an assertion of available liquidity. The immutable vault reverts deposit, mint, and
     *         fulfillEpoch while `frozenHeld` is non-zero.
     * @return total      The sum of admitted values or silent-venue watermarks [USDC 6d].
     * @return unreadable The unreadable or stale adapters, in listing order.
     * @return frozenHeld The watermarks of silent venues still inside their freezeWindow [USDC 6d].
     */
    function aycStatus() external view returns (uint256 total, address[] memory unreadable, uint256 frozenHeld);
}
