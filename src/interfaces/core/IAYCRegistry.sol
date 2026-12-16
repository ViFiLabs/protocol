// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

// The value of newCap in stepAdapterCap that leaves the exposure cap, and the ramp, untouched.
uint256 constant AYC_KEEP_EXPOSURE_CAP = type(uint256).max;
// The value of a gas cap in stepAdapterCap that leaves that gas cap as it is.
uint256 constant AYC_KEEP_GAS_CAP = 0;
// The longest execution delay a Curator grant may carry.
uint32 constant MAX_CURATOR_DELAY = 3 days;
// A write-down is admitted this long before a venue's freeze window ends, while the price doors stay shut until
// it ends. An operation scheduled to become valid when the write-down is admitted stays executable for the
// governance execution window. With the one-day window the deployment config sets, that is until the doors
// reopen; a shorter window ends before they do and a longer one after.
uint256 constant WRITE_DOWN_LEAD = 1 days;
// The shortest freeze window a listing admits, and the lowest pause ceiling the core deploys with. A write-down
// scheduled when the silence is stamped is valid when it is admitted, at any Curator delay the grant allows.
uint256 constant MIN_FREEZE_WINDOW = MAX_CURATOR_DELAY + WRITE_DOWN_LEAD;

/// @notice Interface for the core's registry of AYC venues
interface IAYCRegistry {
    /// @notice Emitted when a venue is listed
    /// @param adapter The venue's adapter
    /// @param params The venue's principal cap, in USDC 6 dp, gain ceiling and gain rate, in bps, maximum price
    /// age and freeze window, in seconds, and its read and withdrawal gas caps, in gas
    event AdapterListed(address indexed adapter, DataTypes.AdmissionParams params);

    /// @notice Emitted when a venue is delisted
    /// @param adapter The venue's adapter
    event AdapterDelisted(address indexed adapter);

    /// @notice Emitted when a delisted venue's remaining position is swept to the core
    /// @dev Follows AdapterDelisted in the same call. The amount is zero when the venue held nothing
    /// @param adapter The venue's adapter
    /// @param paid The USDC the core received, in USDC 6 dp
    event AdapterSwept(address indexed adapter, uint256 paid);

    /// @notice Emitted when the sweep of a delisted venue reverted and the delisting went through anyway
    /// @dev Follows AdapterDelisted in the same call, in place of AdapterSwept. What the adapter still holds stays
    /// in it, and nothing counts it. Monitors should read this event, since a failed sweep does not revert the delisting
    /// @param adapter The venue's adapter
    /// @param reason The first four bytes of the sweep's revert data, zero-padded when the data is shorter
    event AdapterSweepFailed(address indexed adapter, bytes4 reason);

    /// @notice Emitted when a venue is delisted and its adapter is retired with whatever it holds left in it
    /// @dev Follows AdapterDelisted in the same call, in place of AdapterSwept. The principal and the shares stay in
    /// the adapter, nothing counts them, and the adapter can never be listed again. The principal is zero when an empty
    /// venue whose valuation read failed was removed
    /// @param adapter The venue's adapter
    /// @param principal The adapter's principal left behind, in USDC 6 dp
    event AdapterRetired(address indexed adapter, uint256 principal);

    /// @notice Emitted when the Curator removes a silent venue that holds no watermark without calling it
    /// @dev Follows AdapterDelisted in the same call. Whatever the adapter holds stays in it, nothing counts it, and
    /// the adapter can never be listed again
    /// @param adapter The venue's adapter
    event AdapterForceDelisted(address indexed adapter);

    /// @notice Emitted when the Curator redeems what a retired venue's adapter still holds
    /// @dev The USDC is slack in the core, not a gain: nothing is booked
    /// @param adapter The venue's adapter
    /// @param redeemed The USDC the core received, in USDC 6 dp
    event AdapterRecovered(address indexed adapter, uint256 redeemed);

    /// @notice Emitted when the Curator writes a silent venue down
    /// @dev The venue's watermark is w from here on. lossBooked is the part of the fall that unrecognized gain
    /// did not absorb: it went to the Vault's claim, and what the claim could not take went to forced realization
    /// @param adapter The venue's adapter
    /// @param w The venue's new watermark, the Curator's estimate of its value, in USDC 6 dp
    /// @param lossBooked The fall booked as a loss, in USDC 6 dp
    /// @param evidence A hash of the off-chain basis for w
    event AdapterWrittenDown(address indexed adapter, uint256 w, uint256 lossBooked, bytes32 evidence);

    /// @notice Emitted when a venue's principal cap is stepped
    /// @param adapter The venue's adapter
    /// @param newCap The new principal cap, in USDC 6 dp
    event AdapterCapStepped(address indexed adapter, uint256 newCap);

    /// @notice Emitted when the Curator raises a venue's gas caps through stepAdapterCap
    /// @dev Emitted only when a gas cap moves. A call that moves the exposure cap emits AdapterCapStepped
    /// @param adapter The venue's adapter
    /// @param oldReadGas The read gas cap before the raise, in gas
    /// @param newReadGas The read gas cap after the raise, in gas
    /// @param oldWriteGas The withdrawal gas cap before the raise, in gas
    /// @param newWriteGas The withdrawal gas cap after the raise, in gas
    event AdapterGasCapsRaised(
        address indexed adapter, uint256 oldReadGas, uint256 newReadGas, uint256 oldWriteGas, uint256 newWriteGas
    );

    /// @notice Emitted when a venue's valuation cannot be read, or its price is older than its maximum
    /// age, while marking or paying out
    /// @dev The venue is valued at its last mark and skipped for withdrawals
    /// @param adapter The venue's adapter
    /// @param heldValue The value at the venue's last mark, in USDC 6 dp
    event AdapterUnreadable(address indexed adapter, uint256 heldValue);

    /// @notice Emitted by every mark while a trusted venue's price age is at least 70% of its maximum age
    /// @dev Past the maximum age the venue is silent and AdapterUnreadable is emitted instead
    /// @param adapter The venue's adapter
    /// @param age The price age, in seconds
    /// @param maxAge The venue's maximum trusted price age, in seconds
    event AdapterPriceAging(address indexed adapter, uint256 age, uint256 maxAge);

    /// @notice Emitted once for each venue a payout withdraws from to cover a shortfall of idle USDC
    /// @dev Emitted after the venue paid, in the order the venues pay. Not emitted for a venue that is skipped or
    /// whose withdrawal reverts. A venue that refuses a part and then pays its whole counted value emits once, for
    /// the whole. A venue that refused its first ask emits only if it pays when asked again after later venues paid
    /// @param adapter The venue's adapter
    /// @param paid The USDC the venue delivered to the core, in USDC 6 dp
    /// @param consumed The venue value the withdrawal used up, as the adapter reports it, in USDC 6 dp
    event AdapterWithdrawn(address indexed adapter, uint256 paid, uint256 consumed);

    /// @notice Lists a venue the core can deposit idle USDC into
    /// @dev Governance only, through the Curator. Moves no funds. The cap may be at most the ramp's
    /// initial share of AUM; only the first listing in the core's life skips that bound. AUM is idle USDC
    /// plus the priced AYC total when the call runs, so a donation lifts the bound by its share of it. After
    /// listing only the cap moves, through stepAdapterCap. The adapter must report at most one raw USDC
    /// unit of valuation rounding; the Curator verifies that bound against the venue implementation.
    /// The core forwards at most readGas to each read of the venue and writeGas to its exact withdrawal. A
    /// venue that needs more gas than its cap reads as silent or refuses; raising the cap is the remedy. The
    /// listing reverts when a cap is outside its compiled range, when four venues are already listed, or when
    /// the deepest path to a mark, with this venue in the set, could not run inside one transaction's gas with
    /// every venue spending its full caps. The mark, a termination and the raise's write-down read every venue
    /// and cannot skip one, and the vault reads every venue before and after its own mark. It also reverts unless
    /// that still holds with the caps of any one listed venue, this venue included, doubled, each at most to its
    /// compiled maximum, so every venue keeps room for a raise on its own. Raising two venues together is not
    /// guaranteed to fit. A venue with lower caps takes less of that room, so how many venues fit depends on their
    /// caps. A payout asks the venues one at a time and does not bound the listing: a venue that burns its gas costs the payout the gas it
    /// burns, and a payout the transaction cannot carry through the next venue reverts as a whole. An adapter
    /// that delistAdapter retired, with a basis left in it or because its valuation read failed, is never listed
    /// again.
    /// The gain rate is fixed at listing and bounds how fast the venue's gain books. A mark books at most the
    /// larger of the venue's watermark and its adapter's principal, times the rate, for the time since the
    /// venue's last mark, counted up to seven days, over a 365-day year. The rest of the gain stays unrecognized
    /// and books at later marks. A loss is never bounded and books at once. A venue that was written down and
    /// reads above its lowered watermark books the difference under the same bound. A deposit into a venue whose
    /// watermark is zero starts its clock, whether or not the venue holds a position, so the venue's first
    /// allowance counts from that deposit. Gain a payout carried out of a venue (pendingGain) is not bounded: it is
    /// USDC that arrived, not a valuation, so the next mark books it whole
    /// @param venue The venue's adapter
    /// @param params The principal cap, in USDC 6 dp, gain ceiling, in bps (at most 10,000), gain rate, in bps a
    /// year (1,000 to 5,000), maximum price age, in seconds (1 day to 30 days), freeze window, in seconds (4 days
    /// to the pause maximum), read gas cap (50,000 to 1,200,000 gas) and withdrawal gas cap (150,000 to 3,000,000
    /// gas)
    function listAdapter(address venue, DataTypes.AdmissionParams calldata params) external;

    /// @notice Steps a listed venue's principal cap inside the exposure-cap ramp, and raises its gas caps
    /// @dev Governance only, through the Curator, under the Curator's execution delay and the Guardian's
    /// cancel. The exposure cap moves only when newCap is not AYC_KEEP_EXPOSURE_CAP. A cut always passes. A
    /// raise waits the ramp window after the listing or the last raise, adds at most the step share of AUM
    /// and reaches at most the ceiling share. AUM is idle USDC plus the priced AYC total when the step runs,
    /// so a donation before a scheduled step lifts the bounds by its share of it. A step to zero from a
    /// nonzero cap closes the venue for good: no later step raises its cap until it is emptied, delisted and
    /// listed again. The gas caps move only when readGas or writeGas is not AYC_KEEP_GAS_CAP. A gas cap never
    /// falls: a lower value reverts, and an equal value leaves that cap as it is. A gas raise does not touch
    /// the ramp, works on a closed or zero-cap venue, and leaves the exposure cap as it is. Use it when a venue
    /// has grown heavier and reads as silent or refuses. A gas cap reverts above its compiled maximum, or
    /// when the deepest path to a mark over the venue set with the new caps could not run inside one
    /// transaction's gas, checked when the call runs. A call that changes nothing reverts
    /// @param venue The venue's adapter
    /// @param newCap The new principal cap, in USDC 6 dp, or AYC_KEEP_EXPOSURE_CAP; a value scaled to 18
    /// decimals exceeds the ceiling
    /// @param readGas The new read gas cap, in gas, at most 1,200,000, or AYC_KEEP_GAS_CAP
    /// @param writeGas The new withdrawal gas cap, in gas, at most 3,000,000, or AYC_KEEP_GAS_CAP
    function stepAdapterCap(address venue, uint256 newCap, uint256 readGas, uint256 writeGas) external;

    /// @notice Delists an empty venue and sweeps what it still holds to the core
    /// @dev Governance only, through the Curator. Reverts unless the venue's principal and watermark are
    /// zero and its valuation reads zero. The first exception is a closed venue that answers with a valuation of
    /// zero while its principal is still nonzero, and whose watermark is at most the core's rounding reserve: it
    /// is retired. A retired venue leaves the registry with its principal, its watermark cleared and nothing
    /// swept, AdapterRetired is emitted after AdapterDelisted, and its shares and principal stay in the adapter,
    /// where nothing counts them until recoverRetiredVenue redeems them to the core as slack. The adapter can never
    /// be listed again. The second exception is a venue whose valuation read fails: it is removed and retired the
    /// same way, with nothing swept, when its principal reads zero and its watermark is zero, so a venue that holds
    /// only gifted shares cannot hold its slot. For such a venue the call reverts when its principal read fails or
    /// is not zero, when its watermark is not zero, and with AYC__GasBelowFloor when the gas left cannot cover
    /// another read of the venue.
    /// Value left above the gain ceiling by a full pull, or sent to the
    /// adapter since, is redeemed to the core as idle USDC, with no basis and no watermark, so it renews no
    /// gain allowance. A venue that cannot redeem it, and reverts with data, does not stop the delisting: the venue
    /// is delisted, AdapterSweepFailed is emitted and the value stays in the adapter, where nothing counts it.
    /// Listing the adapter again and delisting it once the venue pays recovers the value. The relisting keeps a
    /// zero cap and takes no deposit, since a deposit gives the adapter a basis and the value then reads as venue
    /// gain. Reverts, with the venue still listed, when the gas left before the sweep is below the venue's
    /// withdrawal gas cap plus the 1/64 a call keeps back, or when the sweep fails with no revert data, as an
    /// out-of-gas call does. A starved sweep can still read as a refusal if the venue's full sweep needs more
    /// than the cap, so the cap must cover it
    /// @param venue The venue's adapter
    function delistAdapter(address venue) external;

    /// @notice Writes a silent venue down to the Curator's estimate of its value and books the fall as a loss
    /// @dev Keeper only: the Curator calls VifiKeeper.writeDown, which runs it in a fresh lock, so it waits the
    /// Curator delay and the Guardian can cancel it. Reverts unless the venue is listed, w is below its
    /// watermark, a mark has seen it silent and one day or less of its freeze window is left, and its read is not
    /// trusted when the call runs. The price doors stay shut until the window ends, so a call scheduled to become
    /// valid when it is admitted lands before they reopen. The fall goes against unrecognized gain first, which books nothing, then against the
    /// Vault's claim in the order a mark's loss takes it. A loss past the Vault's claim escalates into forced
    /// realization in the same call. The watermark becomes w, even when unrecognized gain covered the whole fall.
    /// The loss is final: nothing keeps it outstanding. While the venue stays listed, a later read above the
    /// lowered watermark books as an ordinary gain at a mark; only a retired venue's recovery lands as slack. The
    /// venue stays listed and open and its silence stays stamped. No token moves: whatever the venue holds stays
    /// in it
    /// @dev w is a judgment the core cannot check. A value too high keeps value that may not exist in the NAV, and
    /// nothing on chain corrects it. A value too low comes back as a gain at a later mark. When the venue's
    /// watermark sits above its last trusted read, write it down to at most that read, or a later loss on another
    /// venue can be netted against value that is gone. When unsure, choose the lower value
    /// @param venue The venue's adapter
    /// @param w The venue's value, in USDC 6 dp, from zero to its watermark
    /// @param evidence A hash of the off-chain basis for w, emitted and not checked
    function writeDown(address venue, uint256 w, bytes32 evidence) external;

    /// @notice Removes a silent venue whose watermark is zero, with no call to the venue
    /// @dev Governance only, through the Curator. Reads the core's own storage and nothing else, so a venue that
    /// reverts, burns its gas or has no code cannot block its removal. Reverts unless the venue is listed, a mark
    /// has seen it silent, its freeze window has ended since, and its watermark is zero. A venue is written down
    /// to zero first. The watermark is zero, so no value the core still counts is left behind.
    /// The venue's row and its silence stamp are cleared. The adapter can never be listed again, so a replacement
    /// venue comes in as a new adapter address. Whatever the adapter holds stays in it, and recoverRetiredVenue
    /// is the only way to redeem it
    /// @param venue The venue's adapter
    function forceDelistAdapter(address venue) external;

    /// @notice Redeems what a retired or force-delisted venue's adapter still holds
    /// @dev Governance only, through the Curator, so it waits the Curator delay and the Guardian can cancel it. This
    /// is the only way back for a retired venue, and it never goes through listAdapter. It reads the adapter's
    /// value, redeems it to the core, and then sweeps what is left once the adapter's principal is zero. A loss the
    /// books have taken, through slack, the Vault's claim or a raise, is final, and nothing keeps it outstanding.
    /// So the USDC the core receives is idle slack, backing outside the NAV: it absorbs later losses and lets
    /// later venue gains book. This call credits nothing and adds nothing to the pending gain, and a second call,
    /// or value sent to the adapter since, lands the same way. Reverts for an address that is not retired. Reverts
    /// when the adapter refuses the redemption, so it can be tried again later. A venue whose value reads zero
    /// while it keeps a principal pays nothing
    /// @param venue The retired venue's adapter
    /// @return redeemed The USDC the core received, in USDC 6 dp
    function recoverRetiredVenue(address venue) external returns (uint256 redeemed);

    /// @notice Deposits idle USDC into a listed venue
    /// @dev Governance only, through the Allocator. Reverts past the venue's principal cap or while the
    /// venue is silent. The Guardian pause does not stop it. The cap is checked against the principal deposited,
    /// never the venue's valuation, so a donation to the venue cannot loosen it. The first deposit into
    /// each additional rounding venue carves one raw USDC unit from the unreserved float as a buffer.
    /// Reverts when the deposit would leave idle USDC below floatBufferFloor. That floor binds idle USDC,
    /// which includes the dollars reserved for redeemers and each currency's escrow.
    /// Reverts when the venue credits more than two raw units less than amount, so the float never pays
    /// a larger shortfall; the Allocator deploys into another venue instead
    /// @param venue The venue's adapter
    /// @param amount The USDC to deposit, in USDC 6 dp
    function deployIdle(address venue, uint256 amount) external;

    /// @notice Returns a venue's admission row, with its current cap
    /// @param venue The venue's adapter
    /// @return params The admission row; zero if not listed
    function admissionParams(address venue) external view returns (DataTypes.AdmissionParams memory params);

    /// @notice Returns a venue's gain ceiling, the one field of its admission row that its valuation needs
    /// @dev A narrow read, so a venue's valuation does not load the whole row. Zero if not listed
    /// @param venue The venue's adapter
    /// @return bps The most the venue may show over its principal, in bps
    function gainCeilingBps(address venue) external view returns (uint256 bps);

    /// @notice Returns when a venue's current silence was first found, which starts its freeze window
    /// @dev A mark that finds the venue unreadable or stale sets it, and later marks that find the venue still
    /// silent keep it. A mark or a deployIdle that reads the venue trusted clears it, and so does the venue
    /// leaving the registry. The freeze window ends at this time plus the venue's freeze window, and a
    /// write-down is admitted one day before that. A venue that goes silent a second time while a stale stamp
    /// is still set gets no new freeze window, so a stamp older than the venue's freeze window on an
    /// unreadable venue is a signal to act on
    /// @param venue The venue's adapter
    /// @return since The time of the stamp, in unix seconds; zero if no silence is stamped
    function silentSince(address venue) external view returns (uint256 since);

    /// @notice Returns the number of listed venues
    /// @return count The number of venues
    function adapterCount() external view returns (uint256 count);

    /// @notice Returns the venue at index, in payment order
    /// @param index The venue's position in the list
    /// @return venue The venue's adapter
    function adapters(uint256 index) external view returns (address venue);

    /// @notice Returns what the core's AYC venues are worth, which venues cannot be read, and the value
    /// held in silent venues still inside their freeze window
    /// @dev Reads each venue's own valuation, which can be manipulated; never use it as a settlement
    /// price. A silent venue with principal counts at its last mark; an empty venue counts at zero.
    /// A venue that needs more gas than its read cap is silent, so the call finishes with the caller's own
    /// gas. The vault takes no deposits while frozenHeld is nonzero
    /// @return total The value, in USDC 6 dp
    /// @return unreadable The unreadable or stale venues, in payment order
    /// @return frozenHeld The last marks of silent venues still inside their freeze window, in USDC 6 dp
    function aycStatus() external view returns (uint256 total, address[] memory unreadable, uint256 frozenHeld);

    /// @notice Returns the venue gain already paid out as USDC that no mark has booked
    /// @dev The next mark books at most this amount, and credits it only to live currencies. It is USDC that
    /// arrived, not a valuation, so the venue's gain rate does not bound it. A retired venue's recovery adds
    /// nothing to it
    /// @return gain The paid-out gain waiting for the next mark, in USDC 6 dp
    function pendingGain() external view returns (uint256 gain);
}
