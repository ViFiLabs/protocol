// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice Interface for the vifiUSDC vault: synchronous ERC-4626 deposits, ERC-7540 redemptions settled in
/// epochs, and every event the vault emits
/// @dev Shares are 18 dp and assets are USDC 6 dp throughout; share prices are WAD USDC per share. The
/// ERC-7540 request and operator functions are declared in IERC7540
interface IVifiUSDC {
    /*························ ERC-4626 / ERC-7540 lifecycle ··························*/

    // Deposit and Withdraw come from IERC4626 through ERC4626, so they are not redeclared here.

    /// @notice Emitted when shares are escrowed into an epoch's redemption batch
    /// @dev The request records a share count, not a price; every request in one epoch settles at one price
    /// @param controller The account that owns the claim
    /// @param owner The account whose shares were escrowed
    /// @param requestId The epoch the request joined, never zero
    /// @param sender The caller: owner or an operator of owner
    /// @param shares The shares escrowed, 18 dp
    event RedeemRequest(
        address indexed controller, address indexed owner, uint256 indexed requestId, address sender, uint256 shares
    );

    /*································ the epoch machine ································*/

    /// @notice Emitted when a new epoch opens for redemption requests
    /// @dev Emitted once per roll. A stretch with no activity becomes one long window, not a run of empty epochs
    /// @param epoch The new epoch
    /// @param cutoffTime When its request window closes, in Unix seconds
    /// @param eligibleTime The earliest it can be fulfilled: cutoffTime plus the cooldown, in Unix seconds
    event EpochOpened(uint64 indexed epoch, uint64 cutoffTime, uint64 eligibleTime);

    /// @notice Emitted when an epoch is priced and its escrowed shares are burned
    /// @dev Emitted once per epoch. The price is struck after AYC yield is marked, so it includes it
    /// @param epoch The epoch
    /// @param pE The price before the exit fee, WAD USDC per share
    /// @param shares The shares burned, 18 dp
    /// @param obligation The USDC owed to the epoch's claimants after the exit fee, 6 dp
    event EpochFulfilled(uint64 indexed epoch, uint256 pE, uint256 shares, uint256 obligation);

    /// @notice Emitted when more of an epoch's obligation becomes claimable
    /// @dev Repeats while the epoch is short of cash. A shortfall delays payment; the price never changes
    /// @param epoch The epoch
    /// @param assets The USDC reserved by this call, 6 dp
    /// @param paid The USDC reserved for the epoch so far, 6 dp, at most its obligation
    event EpochFunded(uint64 indexed epoch, uint256 assets, uint256 paid);

    /*·································· configuration ··································*/

    /// @notice Emitted when the Curator changes the epoch timing
    /// @param cooldown Seconds from an epoch's cutoff to its earliest fulfilment
    /// @param epochLength Seconds between cutoffs
    event EpochTimingSet(uint64 cooldown, uint64 epochLength);

    /// @notice Emitted when the Owner changes the fees
    /// @param entryFeeBps The fee on deposits, bps
    /// @param exitFeeBps The fee on redemption proceeds, charged at fulfilment, bps; epochs already holding a
    /// request keep the rate they opened with
    /// @param mgmtFeeBps The yearly fee on NAV, bps
    /// @param perfFeeBps The fee on share-price gains above the high-water mark, bps
    event FeesSet(uint16 entryFeeBps, uint16 exitFeeBps, uint16 mgmtFeeBps, uint16 perfFeeBps);

    /*································· ERC-7540 operators ·······························*/

    /// @notice Emitted when controller grants or revokes operator's authority over its requests and claims
    /// @param controller The account granting
    /// @param operator The account granted
    /// @param approved Whether the operator may now act
    event OperatorSet(address indexed controller, address indexed operator, bool approved);

    /*································· the bespoke surface ·······························*/

    /// @notice Sets up the proxy: opens the first epoch and starts the fee clock
    /// @dev Runs once, inside the proxy's construction. The logic contract itself can never be initialized
    /// @param cooldown Seconds from an epoch's cutoff to its earliest fulfilment, within 1 to 30 days
    /// @param epochLength Seconds between cutoffs, within 1 to 30 days and at least cooldown
    function initialize(uint64 cooldown, uint64 epochLength) external;

    /// @notice Opens the next epoch if the open one's request window has closed
    /// @dev Permissionless; deposits, requests, fulfilment and timing changes call it first. Opens at most one
    /// epoch per call, at the next cutoff on a fixed grid, however long the vault sat idle. Reverts while the
    /// protocol is paused
    /// @return epoch The open epoch after the call
    function rollOpenEpoch() external returns (uint64 epoch);

    /// @notice Prices the settlement epoch, burns its escrowed shares and reserves what float it can toward
    /// the payout
    /// @dev Permissionless once the epoch is eligible. Marks AYC yield through VifiKeeper first, so the price
    /// includes it, and reverts as a whole if the gas left is below what every venue read of the mark can
    /// use. The price uses the circulating fiat's gross exit value, and the caller chooses the moment; it
    /// is fixed once struck, and a later shortfall only delays claims. Reverts while termination is pending,
    /// while paused, while a silent AYC
    /// venue is frozen, while a loss awaits marking, before the eligible time, if the epoch is already priced
    /// (use fund), or from inside another core call
    function fulfillEpoch() external;

    /// @notice Reserves more float toward the settlement epoch's obligation
    /// @dev Permissionless and repeatable; does nothing before the epoch is priced or once it is whole. Takes
    /// no amount: it reserves what the core can spare, up to what the epoch still owes, then books queued
    /// fees from what is left. Reverts while paused
    /// @return assets The USDC reserved by this call, 6 dp; zero when none was available
    function fund() external returns (uint256 assets);

    /// @notice Sets the cooldown and the epoch length
    /// @dev Curator only, under the Curator's execution delay. Applies from the next epoch to open; the open
    /// epoch keeps its deadlines. Each value must lie within 1 to 30 days, and the cooldown cannot exceed the
    /// epoch length. The Curator must also keep the cooldown longer than the slowest admitted AYC venue takes
    /// to pay out, which the vault cannot check. Reverts while the protocol is paused
    /// @param cooldown Seconds from an epoch's cutoff to its earliest fulfilment
    /// @param epochLength Seconds between cutoffs
    function setEpochTiming(uint64 cooldown, uint64 epochLength) external;

    /// @notice Sets the four vault fees
    /// @dev Owner only. With shares outstanding, marks venue yield before accruing fees at the old rates, and
    /// reverts as a whole if the gas left is below what every venue read of the mark can use.
    /// If a venue loss awaits marking, the Owner must have the keeper mark the loss first.
    /// Turning the performance fee on starts it from the higher of the high-water mark and the marked share
    /// price. The high-water mark never falls, and a first deposit into an empty vault at a higher price raises it.
    /// The entry fee and the exit fee must each be at least half of five times the depth NAV cap, 25 bps at the
    /// current cap. A lower entry fee reverts with Vault__EntryFeeBelowDepthFloor and a lower exit fee with
    /// Vault__ExitFeeBelowDepthFloor.
    /// A new exit fee reaches the open epoch only while it holds no request, and every epoch that opens after
    /// the call. An epoch that holds a request, and every epoch awaiting fulfilment, is charged the exit fee it
    /// opened with, whether the new rate is higher or lower. Reverts while the protocol is paused
    /// @param entryFeeBps The fee on deposits, at most 100 bps
    /// @param exitFeeBps The fee on redemption proceeds, at most 100 bps
    /// @param mgmtFeeBps The yearly fee on NAV, at most 200 bps; one accrual never charges more than the NAV
    /// @param perfFeeBps The fee on share-price gains, at most 2000 bps
    function setFees(uint16 entryFeeBps, uint16 exitFeeBps, uint16 mgmtFeeBps, uint16 perfFeeBps) external;

    /// @notice Returns the live share price
    /// @dev Not a redemption quote: a redemption is priced when its epoch is fulfilled. Nets unpaid obligations
    /// and pending fees, and reads circulating fiat at its gross exit value
    /// @return The price, WAD USDC per share
    function sharePrice() external view returns (uint256);

    /// @notice Returns the core's NAV less the unpaid redemption obligations and pending manager fees
    /// @dev Zero, not a revert, when those exceed the NAV. Reads circulating fiat at its gross exit value. Reverts from
    /// inside another core call
    /// @return The value, WAD
    function liveNav() external view returns (uint256);

    /// @notice Returns the fees charged but not yet booked to the manager
    /// @dev They are booked after the settlement epoch takes what float it can, as far as the rest covers, so
    /// fees rank behind redeemers and never block a fulfilment. liveNav nets them
    /// @return assets The amount, USDC 6 dp
    function pendingManagerFees() external view returns (uint256 assets);

    /// @notice Deposits assets USDC and mints shares at the live NAV, after the entry fee
    /// @dev Marks AYC yield through VifiKeeper and accrues time fees first, so existing holders keep the gain the
    /// mark books. A venue's gain books no faster than its rate bound. A gain above that bound is not in the
    /// price, and a depositor shares in it when it books. This is accepted, and it arises only for a gain larger
    /// than a bound allows. The mark opens a v4 lock, so this cannot run inside another. The call reverts as a
    /// whole if the gas left is below what every venue read of the mark can use. NAV uses circulating fiat's gross
    /// exit value. The Deposit event records the gross assets. Reverts while termination is pending, while
    /// paused, while a silent AYC venue
    /// is frozen, while a loss awaits marking, when the price is undefined (see maxDeposit), on a first deposit
    /// below 1 USDC, or when no shares would be minted. The vault itself is refused as receiver
    /// @param assets The gross payment, USDC 6 dp
    /// @param receiver The account that receives the shares
    /// @return shares The shares minted, 18 dp, rounded down
    function deposit(uint256 assets, address receiver) external returns (uint256 shares);

    /// @notice Mints exactly shares and charges their gross USDC cost
    /// @dev Marks and accrues first, with the same reverts as deposit, including the gas rule of the mark and the
    /// gain above a venue's rate bound that stays out of the price. The cost includes the entry fee and
    /// rounds up. NAV uses circulating fiat's gross exit value; termination pending also blocks mint. The vault
    /// itself is refused as receiver
    /// @param shares The shares to mint, 18 dp
    /// @param receiver The account that receives the shares
    /// @return assets The gross USDC paid, 6 dp
    function mint(uint256 shares, address receiver) external returns (uint256 assets);

    /// @notice Claims shares from the controller's earliest payable request and pays the USDC to receiver
    /// @dev Caller must be the controller or its operator. Pays at the epoch's fixed rate after the exit fee,
    /// rounded down. Requests too small to pay one USDC unit are skipped. Claims are suspended while the float
    /// cannot cover the vault's reservations. Reverts while paused, when nothing is claimable, above the
    /// claimable amount, or when a claim above one raw USDC unit would pay zero. A one-unit claim can
    /// close with no USDC paid when its entire value is lost to tolerated residue or venue rounding.
    /// When the free float cannot absorb the venue's rounding, the receiver gets up to 10 raw units less
    /// than assets, and a claim that loses more reverts with Vault__ClaimFrictionTooHigh. When idle USDC does not
    /// cover the payment, the AYC venues pay the rest, and before each venue it asks the call reverts as a
    /// whole if the gas left is below what that venue's capped calls can use. The vault itself is refused as
    /// receiver
    /// @param shares The shares to claim, 18 dp
    /// @param receiver The USDC recipient
    /// @param controller The claim owner
    /// @return assets The USDC owed at the fixed rate, 6 dp; the receiver can get up to 10 raw units less
    function redeem(uint256 shares, address receiver, address controller) external returns (uint256 assets);

    /// @notice Claims exactly assets USDC from the controller's earliest payable request
    /// @dev As redeem, except the shares discharged are rounded up at the epoch's fixed rate. The same 10 raw
    /// unit friction bound, Vault__ClaimFrictionTooHigh revert, gas rule and refusal of the vault as receiver apply
    /// @param assets The USDC to pay, 6 dp
    /// @param receiver The USDC recipient
    /// @param controller The claim owner
    /// @return shares The shares discharged, 18 dp
    function withdraw(uint256 assets, address receiver, address controller) external returns (uint256 shares);

    /// @notice Returns liveNav in USDC
    /// @dev Reads circulating fiat at its gross exit value; not a settlement price. Share conversions use the
    /// unrounded WAD value
    /// @return assets The value, USDC 6 dp, rounded down
    function totalAssets() external view returns (uint256 assets);

    /// @notice Returns the shares a deposit of assets would mint now, after the entry fee
    /// @dev Never more than deposit mints: it counts all AYC yield not yet marked and leaves out pending time
    /// fees. Reads circulating fiat at its gross exit value; not a redemption quote
    /// @param assets The gross payment, USDC 6 dp
    /// @return shares The shares, 18 dp, rounded down
    function previewDeposit(uint256 assets) external view returns (uint256 shares);

    /// @notice Returns the gross USDC a mint of shares would cost now, entry fee included
    /// @dev Never less than mint charges, for the same reason as previewDeposit. Reads circulating fiat at its
    /// gross exit value
    /// @param shares The shares, 18 dp
    /// @return assets The cost, USDC 6 dp, rounded up
    function previewMint(uint256 shares) external view returns (uint256 assets);

    /// @notice Returns the most a deposit can take now: unlimited while deposits are open, otherwise zero
    /// @dev Zero while paused, while a termination is pending (terminationPending), while a silent AYC venue
    /// is frozen (aycStatus reports a nonzero frozenHeld), while a loss awaits marking, at zero holder equity with shares live, or, with no shares, while the NAV
    /// is below the unpaid obligations and pending fees, which a new deposit would otherwise pay
    /// @param receiver Unused
    /// @return assets The limit, USDC 6 dp
    function maxDeposit(address receiver) external view returns (uint256 assets);

    /// @notice Returns the most a mint can create now: unlimited while deposits are open, otherwise zero
    /// @dev Zero under the same conditions as maxDeposit
    /// @param receiver Unused
    /// @return shares The limit, 18 dp
    function maxMint(address receiver) external view returns (uint256 shares);

    /// @notice Returns the shares the controller can claim now from its earliest payable request
    /// @dev Zero while paused or while claims are suspended
    /// @param controller The claim owner
    /// @return shares The shares, 18 dp
    function maxRedeem(address controller) external view returns (uint256 shares);

    /// @notice Returns the USDC the controller can claim now from its earliest payable request
    /// @dev Zero while paused or while claims are suspended. The last claim can pay up to 10 raw units less
    /// than this
    /// @param controller The claim owner
    /// @return assets The USDC, 6 dp, rounded down
    function maxWithdraw(address controller) external view returns (uint256 assets);

    /// @notice Always reverts: an asynchronous redemption has no preview
    /// @dev Its price is set only when its epoch is fulfilled
    /// @param shares Unused
    /// @return assets Never returned
    function previewRedeem(uint256 shares) external pure returns (uint256 assets);

    /// @notice Always reverts: an asynchronous withdrawal has no preview
    /// @param assets Unused
    /// @return shares Never returned
    function previewWithdraw(uint256 assets) external pure returns (uint256 shares);

    /// @notice Discharges up to 32 of the controller's earliest requests that can no longer pay one USDC unit
    /// @dev Permissionless. Stops at the first request that can still pay, priced or not. Once every request
    /// in an epoch is settled, what was reserved for it and never paid returns to the float. Reverts while the
    /// protocol is paused
    /// @param controller The claim owner
    function clearDust(address controller) external;

    /// @notice Returns the share token
    /// @return token This vault
    function share() external view returns (address token);

    /// @notice Returns the epoch new requests join
    /// @dev The stored index; if its window has closed, the next request opens a new epoch first
    /// @return epoch The open epoch
    function openEpochIndex() external view returns (uint64 epoch);

    /// @notice Returns the earliest epoch not yet fully funded or closed
    /// @dev Only this epoch can be priced or funded
    /// @return epoch The settlement epoch
    function settlementEpochIndex() external view returns (uint64 epoch);

    /// @notice Whether any epoch has requests, is eligible, and has not been priced
    /// @dev Includes an eligible epoch queued behind one that is priced but still waiting for funds
    /// @return pending Whether depth operations must wait for the epoch strike
    function eligibleUnstruckEpoch() external view returns (bool pending);

    /// @notice Returns what priced epochs still owe their claimants
    /// @dev A loss can delay payment but never lowers this amount
    /// @return assets The amount, USDC 6 dp
    function outstandingObligationTotal() external view returns (uint256 assets);

    /// @notice Returns what the settlement epoch has been priced for and not yet funded
    /// @dev A monitoring read, not a payout promise: it says how much float the struck epoch still waits for, not
    /// when or whether it arrives. Claimants take only what has been funded. Zero while the settlement epoch is
    /// unpriced, fully funded or closed
    /// @return assets The unfunded amount, USDC 6 dp
    function fundingShortfall() external view returns (uint256 assets);

    /// @notice Returns the cooldown and the epoch length
    /// @return cooldown Seconds from an epoch's cutoff to its earliest fulfilment
    /// @return epochLength Seconds between cutoffs
    function epochTiming() external view returns (uint64 cooldown, uint64 epochLength);

    /// @notice Returns the four fee rates
    /// @return entry The entry fee, bps
    /// @return exit The exit fee in force now, bps; an epoch holding a request keeps the rate it opened with
    /// @return management The yearly management fee, bps
    /// @return performance The performance fee, bps
    function fees() external view returns (uint16 entry, uint16 exit, uint16 management, uint16 performance);

    /// @notice Returns an epoch's record
    /// @dev Not a claim quote: what a claimant can take now also depends on whether the float covers the
    /// vault's reservations
    /// @param index The epoch
    /// @return cutoffTime When its request window closes, in Unix seconds
    /// @return eligibleTime The earliest it can be fulfilled, in Unix seconds
    /// @return sharesRequested The shares escrowed into it, 18 dp
    /// @return pE Its price before the exit fee, WAD USDC per share; zero until fulfilled
    /// @return obligation The USDC owed after the exit fee, 6 dp; zero until fulfilled
    /// @return paid The USDC reserved for it so far, 6 dp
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
