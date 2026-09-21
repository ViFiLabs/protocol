// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice `vifiUSDC`'s ABI and its whole event surface. AGENTS.md section 11 admits ONE
/// declaration site for every first-party event under `src/` -- `tooling/check_event_surface.py`
/// enforces it in pre-commit and both build gates -- and this file is `vifiUSDC`'s.
/// @dev IT DECLARES THE BESPOKE SURFACE AND DELIBERATELY NOT THE STANDARD ONE. `deposit`,
/// `redeem`, `requestRedeem`, `setOperator` and the rest of the ERC-20 / ERC-4626 / ERC-7540
/// surface are the EIPs', and an integrator compiles against those rather than against a copy
/// here that has to be kept in step -- the same reason `IMetaVifi` declares no functions at all.
/// What has no upstream home is the epoch machine and its configuration, so that is what this
/// file carries alongside the events.
/// @dev THE SHARE IS 18 dp AND THE ASSET IS 6 dp, everywhere below, with no exceptions. Canon's
/// maths is 18-dp WAD and USDC is 6-dp, so every quantity named `shares` is WAD and every one
/// named `assets` is USDC-6. `pE` is WAD USDC-per-share, which is why converting shares to assets
/// divides by `1e30` rather than `1e18`.
interface IVifiUSDC {
    /*························ ERC-4626 / ERC-7540 lifecycle ··························*/

    // `Deposit` and `Withdraw` are NOT declared here. They are `IERC4626`'s, and `VifiUSDC`
    // inherits them by extending `ERC4626` -- redeclaring them would be a second definition of
    // the same signature, and the event-surface gate only governs FIRST-PARTY declarations under
    // `src/`, so inheriting them from a dependency is outside its remit by construction.
    //
    // `RedeemRequest` below IS declared here, and the asymmetry is the whole shape of this build:
    // ERC-7540 is ERC-4626 plus an async request layer, we have an audited 4626 base and no 7540
    // base, so the synchronous half is inherited and the asynchronous half is ours.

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

    /**
     * @notice ERC-7540's deposit request: `assets` of USDC taken now, shares minted at the next
     *         epoch's strike.
     * @dev    Declared here rather than inherited, for the same reason as `RedeemRequest`: there
     *         is no ERC-7540 base in the dependency tree to inherit it from. `assets` is the
     *         NET amount queued; the entry fee is booked to the manager at request time, so a
     *         requested deposit and a synchronous one pay the same fee.
     * @param  controller Who may claim the shares.
     * @param  owner      Whose USDC was taken.
     * @param  requestId  The open epoch at the time of the request, never zero.
     * @param  sender     Who initiated, which is `owner` or an approved operator.
     * @param  assets     6-dp USDC queued, net of the entry fee.
     */
    event DepositRequest(
        address indexed controller, address indexed owner, uint256 indexed requestId, address sender, uint256 assets
    );

    /**
     * @notice Epoch `epoch`'s deposit batch struck at the same `pE` as its redemption batch.
     * @param  epoch  The fulfilled epoch.
     * @param  assets 6-dp USDC the batch released from `pendingDepositAssets`.
     * @param  shares Shares minted into escrow for the batch, claimable by its controllers.
     */
    event DepositBatchFulfilled(uint64 indexed epoch, uint256 assets, uint256 shares);

    /*································ the epoch machine ································*/

    /**
     * @notice Epoch `epoch` opened, fixing the window its requests fall into.
     * @dev    Emitted by the lazy roll, so an idle protocol emits a run of these at the next
     *         touch rather than one per elapsed window in real time. Cadence is FIXED --
     *         `cutoffTime[E+1] = cutoffTime[E] + epochLength` -- so windows are contiguous and
     *         drift-free, and an idle stretch produces empty epochs that fulfil trivially.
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
     * @notice Advances the open-epoch cursor to whatever the clock says it should be, opening
     *         every window that has elapsed since the last touch.
     * @dev    PERMISSIONLESS AND IDEMPOTENT. Every mutating entry point calls it first, so it
     *         exists as an external only as a keeper poke: it lets an idle protocol's backlog of
     *         empty epochs be worked off in its own transaction rather than surprising the next
     *         depositor with the gas. It can only move the cursor forward to where the clock
     *         already is, so a caller can choose the moment but never the outcome.
     * @return epoch The open epoch after the advance.
     */
    function rollOpenEpoch() external returns (uint64 epoch);

    /**
     * @notice Prices the settlement epoch, burns its whole escrowed batch, and commits whatever
     *         float is deliverable now.
     * @dev    PERMISSIONLESS BY DESIGN, and safe to be: it can only enforce a transition the
     *         clock already permits, at a price it cannot influence, so the caller chooses the
     *         moment and never the outcome. Reverts before `eligibleTime`, and reverts on an
     *         epoch already fulfilled -- `pE` and the obligation are written exactly once (INV7).
     * @dev    THE KEEPER MUST LAND THE EPOCH'S REALIZATION MARKS CORE-SIDE FIRST. This reads
     *         already-booked values and fires no marks of its own, so calling it before the
     *         marks prices the batch on stale collateral. That ordering is canon's Definition 12
     *         and is a keeper obligation this contract cannot enforce.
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
     * @param  cooldown    New `tau_cd` in seconds, within [1 day, 30 days].
     * @param  epochLength New cadence in seconds, within [1 day, 30 days] and at least `cooldown`.
     */
    function setEpochTiming(uint64 cooldown, uint64 epochLength) external;

    /**
     * @notice Owner: set the four fees, each within its compiled ceiling.
     * @dev    Zero is always legal -- there is no compiled floor, deliberately -- so this is also
     *         how a fee is switched back off.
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
}
