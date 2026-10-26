// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice `vifiUSDC`'s ABI and its whole event surface. AGENTS.md section 11 admits ONE
/// declaration site for every first-party event under `src/` -- `tooling/check_event_surface.py`
/// enforces it in pre-commit and both build gates -- and this file is `vifiUSDC`'s.
/// @dev Includes the vault-specific behavior of standard ERC-4626 functions. ERC-7540
/// request and operator documentation lives in interfaces/erc7540/IERC7540.sol.
/// @dev THE SHARE IS 18 dp AND THE ASSET IS 6 dp, everywhere below, with no exceptions. Canon's
/// maths is 18-dp WAD and USDC is 6-dp, so every quantity named `shares` is WAD and every one
/// named `assets` is USDC-6. `pE` is WAD USDC-per-share, which is why converting shares to assets
/// divides by `1e30` rather than `1e18`.
interface IVifiUSDC {
    /*························ ERC-4626 / ERC-7540 lifecycle ··························*/

    // `Deposit` and `Withdraw` are `IERC4626`'s, inherited through `ERC4626`; redeclaring them
    // would duplicate the signature. `RedeemRequest` is declared here: the async half of
    // ERC-7540 is ours, the synchronous half is inherited.

    /**
     * @notice A redemption request joined epoch `requestId`, escrowing `shares`.
     * @dev    The request stores a SHARE COUNT and never a price (Definition 12). `requestId` is
     *         the epoch index, so every request sharing it settles at one `pE` -- which is what
     *         makes the ERC-7540 fungibility rule for a shared nonzero id hold here.
     * @param  controller Who owns the resulting claim.
     * @param  owner      Whose shares were escrowed.
     * @param  requestId  The open epoch at the time of the request, never zero.
     * @param  sender     Who initiated, which is `owner` or an approved operator.
     * @param  shares     18-dp shares moved into escrow.
     */
    event RedeemRequest(
        address indexed controller, address indexed owner, uint256 indexed requestId, address sender, uint256 shares
    );

    /*································ the epoch machine ································*/

    /**
     * @notice Epoch `epoch` opened, fixing the window its requests fall into.
     * @dev    Emitted by the lazy roll, once per roll however long the vault sat idle. Cadence is
     *         FIXED -- every cutoff is the previous one plus a whole number of `epochLength`s -- so
     *         windows are contiguous and drift-free, and an idle stretch becomes one long window
     *         rather than a run of empty epochs.
     * @param  epoch        The newly opened epoch index.
     * @param  cutoffTime   When its request window closes.
     * @param  eligibleTime `cutoffTime + cooldown`; the earliest it may be fulfilled.
     */
    event EpochOpened(uint64 indexed epoch, uint64 cutoffTime, uint64 eligibleTime);

    /**
     * @notice Epoch `epoch` was priced: every escrowed share burned, and the obligation struck.
     * @dev    Written exactly once per epoch (INV7). `pE` is computed AFTER the epoch's own
     *         realization marks land core-side, so it is the corrected truth rather than a stale
     *         quote -- an AYC that realized below its mark reprices every holder, pending
     *         redeemers included, instead of dumping the gap on those who stayed.
     * @param  epoch      The epoch fulfilled.
     * @param  pE         WAD USDC-per-share settlement price, canon's `p_E = N(t_f)/s(t_f)`.
     * @param  shares     18-dp shares burned, canon's `R_E`.
     * @param  obligation USDC-6 NET payable after any exit fee, canon's `O_E`.
     */
    event EpochFulfilled(uint64 indexed epoch, uint256 pE, uint256 shares, uint256 obligation);

    /**
     * @notice `assets` more of epoch `epoch`'s obligation became claimable.
     * @dev    The delay rule's only event (Definition 12). A short epoch emits this repeatedly as
     *         the ladder assembles, and the price never moves between them: a liquidity failure
     *         changes WHEN holders are paid, never WHAT price they get.
     * @param  epoch  The epoch funded.
     * @param  assets USDC-6 committed by this call.
     * @param  paid   USDC-6 cumulatively committed, up to the epoch's obligation.
     */
    event EpochFunded(uint64 indexed epoch, uint256 assets, uint256 paid);

    /*·································· configuration ··································*/

    /**
     * @notice The Curator retimed the epoch machine.
     * @dev    Both bounded to [1 day, 30 days], and ordered `cooldown <= epochLength` so one
     *         epoch's cooldown cannot spill into the next batch's assembly. The cooldown's
     *         structural floor -- the slowest admitted AYC's redemption latency -- is a Curator
     *         obligation this contract cannot check, since it cannot see the admitted set.
     * @param  cooldown    New `tau_cd`, in seconds.
     * @param  epochLength New batch cadence, in seconds.
     */
    event EpochTimingSet(uint64 cooldown, uint64 epochLength);

    /**
     * @notice The Owner changed a fee.
     * @dev    All four ship at zero and each is bounded by a compiled ceiling with deliberately
     *         NO compiled floor, so zero stays a legal setting forever. Canon forbids an
     *         exiter-specific HAIRCUT -- a price that differs for the person leaving -- not a
     *         disclosed, symmetric, capped fee, which Definition 14 provides for.
     * @param  entryFeeBps      On deposit, capped at 1%.
     * @param  exitFeeBps       On redemption proceeds at fulfilment, capped at 1%.
     * @param  mgmtFeeBps       Per year on NAV, capped at 2%.
     * @param  perfFeeBps       On gain above the high-water mark, capped at 20%.
     */
    event FeesSet(uint16 entryFeeBps, uint16 exitFeeBps, uint16 mgmtFeeBps, uint16 perfFeeBps);

    /*································· ERC-7540 operators ·······························*/

    /**
     * @notice `controller` set `operator`'s authority to act on its requests and claims.
     * @param  controller The account granting.
     * @param  operator   The account granted.
     * @param  approved   Whether the operator may now act.
     */
    event OperatorSet(address indexed controller, address indexed operator, bool approved);

    /*································· the bespoke surface ·······························*/

    /**
     * @notice Open the next epoch once its predecessor's window has closed, at the next cutoff on
     *         the fixed grid.
     * @dev    PERMISSIONLESS, IDEMPOTENT AND CONSTANT-COST (ruled 2026-10-06). Deposit, request,
     *         fulfilment, and timing changes call it first. However long the vault sat idle it
     *         writes one epoch, whose window spans the idle stretch, so no backlog can form. It can
     *         only move the cursor forward to where the clock already is, so a caller can choose
     *         the moment but never the outcome.
     * @return epoch The open epoch after the advance.
     */
    function rollOpenEpoch() external returns (uint64 epoch);

    /**
     * @notice Prices the settlement epoch, burns its whole escrowed batch, and commits whatever
     *         float is deliverable now.
     * @dev    Permissionless. The caller chooses when an eligible epoch is priced. Booked
     *         pool marks are live and user trades can change them. This is not a price quote.
     *         The core must report no unbooked custody loss before the price is fixed.
     *         Apply loss marks through the keeper first. Any unbooked venue gain is then booked
     *         through `VifiKeeper.markYield` before fees and the price, so the stayers do not keep
     *         the batch's share of it. A same-block pool trade does not delay fulfilment. A later
     *         loss delays claims without changing this price. Reverts when called from inside
     *         another `MetaVifi` door (a swap callback), whose mid-swap ledger the core refuses to
     *         report.
     */
    function fulfillEpoch() external;

    /**
     * @notice Commits more deliverable float to the settlement epoch, up to its obligation.
     * @dev    The delay rule's top-up (Definition 12). Callable repeatedly while the epoch is
     *         short, and a no-op once it is whole. It takes no amount: the amount is
     *         `min(deliverable float, obligation - paid)`, read rather than supplied, because a
     *         supplied amount would let a caller mark an epoch claimable against cash that is
     *         not there and turn `claimableRedeemRequest` into a promise the contract cannot
     *         keep.
     * @return assets USDC-6 committed by this call, zero when nothing was available.
     */
    function fund() external returns (uint256 assets);

    /**
     * @notice Curator: retime the epoch machine.
     * @dev    Takes effect on epochs opened from here on. An epoch already open keeps the
     *         `cutoffTime` and `eligibleTime` it was opened with, so retiming can never move a
     *         deadline a requester has already committed against.
     * @dev    Gated by `VifiGovernance` to `CURATOR_ROLE`, under the Curator's execution delay.
     * @param  cooldown    New `tau_cd` in seconds, within [1 day, 30 days].
     * @param  epochLength New cadence in seconds, within [1 day, 30 days] and at least `cooldown`.
     */
    function setEpochTiming(uint64 cooldown, uint64 epochLength) external;

    /**
     * @notice Owner: set the four fees, each within its compiled ceiling.
     * @dev    Zero is always legal -- there is no compiled floor, deliberately -- so this is also
     *         how a fee is switched back off.
     *         Performance fees start at the greater of the previous high-water mark and
     *         the current price. The mark never falls. A higher entry price after zero
     *         supply raises it, so new principal is not a performance gain.
     * @dev    Gated by `VifiGovernance` to `OWNER_ROLE`. Canon's Owner is a DAO timelock, so the
     *         delay is that contract's own. The entry and exit fees are what price a NAV bracket
     *         around a deposit or a fulfilment (docs#156).
     * @param  entryFeeBps New entry fee, at most 100 (1%).
     * @param  exitFeeBps  New exit fee, at most 100 (1%).
     * @param  mgmtFeeBps  New management fee per year, at most 200 (2%).
     * @param  perfFeeBps  New performance fee, at most 2000 (20%).
     */
    function setFees(uint16 entryFeeBps, uint16 exitFeeBps, uint16 mgmtFeeBps, uint16 perfFeeBps) external;

    /**
     * @notice The live share price `p = N_live / s`, WAD USDC-per-share.
     * @dev    NOT A REDEMPTION QUOTE, and integrators must not treat it as one. A redemption
     *         prices at the fulfilment-time `pE` of whatever epoch it lands in, which is
     *         unknowable now -- that unknowability is the anti-bank-run property, not a gap.
     *         `N_live` nets the unpaid queue, so this reports what a holder's share is worth
     *         rather than what the float would cover.
     */
    function sharePrice() external view returns (uint256);

    /**
     * @notice Canon's `N_live`: `MetaVifi`'s NAV less the senior claim of fulfilled-but-unpaid
     *         epochs, 18 dp WAD, saturating at zero.
     * @dev    It saturates rather than reverting because an obligation is struck once while
     *         `nav()` keeps moving, so `nav()` can fall below it with no write-down at all. An
     *         unclamped subtraction would take down every view that reads it -- `totalAssets`,
     *         both conversions, the deposit gate -- instead of reporting the state.
     */
    function liveNav() external view returns (uint256);

    /**
     * @notice Fees charged but not yet booked into `MetaVifi`'s manager purse.
     * @dev    Every fee (entry, exit, management, performance) queues here and books once the
     *         settlement epoch is funded, as much as the unreserved float covers. A fee therefore
     *         ranks behind the redeemers and never reverts a strike. `liveNav()` nets it.
     * @return assets USDC-6 owed to the manager and waiting for free float.
     */
    function pendingManagerFees() external view returns (uint256 assets);

    /**
     * @notice Deposit gross USDC and mint shares at live NAV, after the entry fee.
     * @dev    NAV includes live pool marks that user trades can change. Shares round down. The Deposit event records gross assets.
     *         Reverts while the core reports an unbooked custody loss; otherwise any unbooked
     *         venue gain is booked through `VifiKeeper.markYield` first, so the existing holders
     *         keep it. Opens a v4 lock for that mark, so it cannot run inside another lock.
     *         Reverts `PriceUndefined` at zero equity with live shares, and with no shares while
     *         the NAV is below the struck obligations and pending fees.
     * @param  assets Gross payment, in raw USDC units.
     * @param  receiver Account that receives 18-decimal shares.
     * @return shares Shares minted, with 18 decimals.
     */
    function deposit(uint256 assets, address receiver) external returns (uint256 shares);

    /**
     * @notice Mint exactly the requested shares.
     * @dev    Mark and accrue time fees first, as `deposit` does. The gross USDC cost includes the entry fee and rounds up in raw asset units. NAV includes live pool marks.
     * @param  shares Exact 18-decimal share count.
     * @param  receiver Account that receives the shares.
     * @return assets Gross raw USDC paid.
     */
    function mint(uint256 shares, address receiver) external returns (uint256 assets);

    /**
     * @notice Claim shares from the first payable request of the controller.
     * @dev    Uses the fixed net epoch rate, with assets rounded down. A shortfall in shared reservation backing suspends claims until cash restores it. Zero-payout requests do not block later requests. When the free float cannot absorb the venue's rounding, the receiver gets up to 10 raw units less than the returned `assets`. A claim that loses more reverts with `ClaimFrictionTooHigh`.
     * @param  shares 18-decimal shares to discharge.
     * @param  receiver USDC recipient.
     * @param  controller Claim owner; the caller must be this account or its approved operator.
     * @return assets Raw USDC owed at the fixed rate. The receiver can get up to 10 raw units less.
     */
    function redeem(uint256 shares, address receiver, address controller) external returns (uint256 assets);

    /**
     * @notice Claim an exact amount of USDC from the first payable request.
     * @dev    Shares round up at the fixed net epoch rate. A shortfall in shared reservation backing suspends claims. The receiver can get up to 10 raw units less than `assets`, and a claim that loses more reverts with `ClaimFrictionTooHigh`.
     * @param  assets Raw USDC to deliver.
     * @param  receiver USDC recipient.
     * @param  controller Claim owner or the account represented by its approved operator.
     * @return shares 18-decimal shares discharged.
     */
    function withdraw(uint256 assets, address receiver, address controller) external returns (uint256 shares);

    /**
     * @notice Read NAV net of outstanding redemption obligations, in raw USDC.
     * @dev    Uses booked ledgers and live pool marks. It is not a settlement quote. Conversion functions retain the unfloored WAD NAV.
     * @return assets Netted NAV, rounded down to raw USDC.
     */
    function totalAssets() external view returns (uint256 assets);

    /**
     * @notice Estimate deposit shares after the entry fee.
     * @dev    Live pool marks can change this estimate. It counts the venue's whole unmarked gain, an upper bound on what the deposit's mark books, so pending time fees and the mark can only make the actual mint larger. This is not a redemption quote.
     * @param  assets Gross raw USDC payment.
     * @return shares Estimated 18-decimal shares, rounded down.
     */
    function previewDeposit(uint256 assets) external view returns (uint256 shares);

    /**
     * @notice Estimate the gross USDC cost of an exact share mint.
     * @dev    Includes the entry fee and final upward rounding. It counts the venue's whole unmarked gain, so pending time fees and the mark can only lower the actual cost. Live pool marks can change the estimate.
     * @param  shares Exact 18-decimal shares.
     * @return assets Estimated gross raw USDC payment.
     */
    function previewMint(uint256 shares) external view returns (uint256 assets);

    /**
     * @notice Read the deposit limit.
     * @dev    Zero during a global pause, while a silent AYC venue is frozen (the `frozenHeld` return of `aycStatus` is non-zero), while the core reports an unbooked custody loss, at zero equity with live shares, or, with no shares, while the NAV is below the struck obligations and pending fees (a new deposit would pay that deficit).
     * @param  receiver Intended share recipient.
     * @return assets Raw USDC limit.
     */
    function maxDeposit(address receiver) external view returns (uint256 assets);

    /**
     * @notice Read the mint limit.
     * @dev    Zero during a global pause, while a silent AYC venue is frozen (the `frozenHeld` return of `aycStatus` is non-zero), while the core reports an unbooked custody loss, at zero equity with live shares, or, with no shares, while the NAV is below the struck obligations and pending fees (a new deposit would pay that deficit).
     * @param  receiver Intended share recipient.
     * @return shares 18-decimal share limit.
     */
    function maxMint(address receiver) external view returns (uint256 shares);

    /**
     * @notice Read the currently payable shares in the first payable request.
     * @dev    Zero during a global pause. A shortfall in shared reservation backing makes this limit zero until backing recovers.
     * @param  controller Claim owner.
     * @return shares Currently payable 18-decimal shares.
     */
    function maxRedeem(address controller) external view returns (uint256 shares);

    /**
     * @notice Read the current asset claim limit.
     * @dev    Zero during a global pause. Uses the fixed net epoch rate and current custody backing. The last claim can pay up to 10 raw units less than this.
     * @param  controller Claim owner.
     * @return assets Raw USDC payable now, rounded down.
     */
    function maxWithdraw(address controller) external view returns (uint256 assets);

    /**
     * @notice Revert because asynchronous redemption has no preview.
     * @dev    The request has no fixed price before fulfilment.
     * @param  shares Unused 18-decimal share input.
     * @return assets Never returned.
     */
    function previewRedeem(uint256 shares) external pure returns (uint256 assets);

    /**
     * @notice Revert because asynchronous withdrawal has no preview.
     * @param  assets Unused raw USDC input.
     * @return shares Never returned.
     */
    function previewWithdraw(uint256 assets) external pure returns (uint256 shares);

    /**
     * @notice Discharge up to 32 completed requests that cannot pay one raw USDC unit.
     * @dev    Permissionless. This does not skip a request that can become payable after more funding. Final rounding residue returns to protocol equity.
     * @param  controller Claim owner.
     */
    function clearDust(address controller) external;

    /**
     * @notice Read the share token address.
     * @return token This vault.
     */
    function share() external view returns (address token);

    /**
     * @notice Read the current request epoch.
     * @return epoch Open epoch index.
     */
    function openEpochIndex() external view returns (uint64 epoch);

    /**
     * @notice Read the first epoch not fully reserved or discharged.
     * @return epoch Settlement epoch index.
     */
    function settlementEpochIndex() external view returns (uint64 epoch);

    /**
     * @notice Read fixed obligations still owed to claimants.
     * @dev    Loss changes payment capacity, not this debt. Final unclaimable rounding residue is discharged.
     * @return assets Raw USDC owed.
     */
    function outstandingObligationTotal() external view returns (uint256 assets);

    /**
     * @notice Read the cooldown and epoch cadence, in seconds.
     * @return cooldown Delay after cutoff, in seconds.
     * @return epochLength Epoch cadence, in seconds.
     */
    function epochTiming() external view returns (uint64 cooldown, uint64 epochLength);

    /**
     * @notice Read the four fee rates, in basis points.
     * @return entry Entry fee in bps.
     * @return exit Exit fee in bps.
     * @return management Annual management fee in bps.
     * @return performance Performance fee on gains in bps.
     */
    function fees() external view returns (uint16 entry, uint16 exit, uint16 management, uint16 performance);

    /**
     * @notice Read an epoch record.
     * @dev    Paid is cumulative nominal funding. Claim views also apply live custody backing after losses; this record alone is not a payable quote.
     * @param  index Epoch index.
     * @return cutoffTime Request cutoff, in seconds.
     * @return eligibleTime Earliest fulfilment, in seconds.
     * @return sharesRequested 18-decimal requested shares.
     * @return pE Gross WAD USDC per share.
     * @return obligation Fixed net raw USDC obligation.
     * @return paid Cumulative raw USDC reservations.
     */
    function epochAt(uint64 index)
        external
        view
        returns (
            uint64 cutoffTime,
            uint64 eligibleTime,
            uint256 sharesRequested,
            uint256 pE,
            uint256 obligation,
            uint256 paid
        );
}
