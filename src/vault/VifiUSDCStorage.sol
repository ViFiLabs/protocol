// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// Scales USDC's 6 dp to the 18 dp that shares and NAV use. Declared here so the vault does not import
// MetaVifi and its v4 stack; it reaches the core only through the core's interfaces.
uint256 constant USDC_TO_WAD = 1e12; // 6 dp -> 18 dp

// Shares are 18 dp and pE is WAD USDC per share, so shares times pE divide by 1e30 to give USDC 6 dp.
uint256 constant SHARE_PRICE_TO_USDC = 1e30;

/// @notice vifiUSDC's state
/// @dev Declarations are append-only: new variables go at the end, and existing ones are never reordered or
/// removed. The vault holds no USDC outside a single deposit or claim, and never caches NAV: the core holds
/// the float and reports NAV live. The only prices stored are each epoch's pE and obligation, written once
/// at fulfilment
abstract contract VifiUSDCStorage {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Structs Definitions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice One redemption batch
    /// @dev pE and obligation are written once, at fulfilment; until then the epoch holds only share counts.
    /// exitFeeBps shares the first slot with the cutoff, so recording it at opening costs no extra write
    struct Epoch {
        uint64 cutoffTime; // when this epoch's request window closes
        uint64 eligibleTime; // cutoffTime plus the cooldown in force when it opened
        bool fulfilled; // priced, and the whole batch burned
        uint16 exitFeeBps; // the exit fee this batch is charged at fulfilment, fixed once a request joins
        uint256 sharesRequested; // shares escrowed into the batch, fixed at cutoff, 18 dp
        uint256 pE; // the price before the exit fee, WAD USDC per share
        uint256 obligation; // USDC owed after the exit fee, 6 dp, set once
        uint256 paid; // USDC reserved for this epoch so far, 6 dp
    }

    // Constructor errors.
    error ZeroMetaVifi();
    error ZeroAsset();
    error ZeroGovernance();
    error CooldownOutOfRange(uint64 cooldown);
    error EpochLengthOutOfRange(uint64 epochLength);
    error CooldownExceedsEpochLength(uint64 cooldown, uint64 epochLength);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Constant Variables                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The fee ceilings. Entry and exit must each cover half of five times the core's
    /// depth NAV cap, rounded up, whenever the Owner changes fees
    uint16 internal constant MAX_ENTRY_FEE_BPS = 100; // 1%
    uint16 internal constant MAX_EXIT_FEE_BPS = 100; // 1%
    uint16 internal constant MAX_MGMT_FEE_BPS = 200; // 2% per year
    uint16 internal constant MAX_PERF_FEE_BPS = 2_000; // 20%
    uint16 internal constant BPS = 10_000;

    /// @notice The bounds on the cooldown and the epoch length. The Curator must also keep the cooldown longer
    /// than the slowest admitted AYC venue takes to pay out, which this contract cannot check
    uint64 internal constant MIN_EPOCH_PARAM = 1 days;
    uint64 internal constant MAX_EPOCH_PARAM = 30 days;

    /// @notice The minimum first deposit, USDC 6 dp
    uint256 internal constant MIN_FIRST_DEPOSIT = 1e6; // 1 USDC

    /// @notice The most requests one clearDust call discharges, so a call always fits in a block
    uint256 internal constant MAX_DUST_CLEAR = 32;

    /// @notice The most venue rounding, in raw USDC units, that one claim may lose when the free float
    /// cannot absorb it. A venue that costs more is misreporting, and the claim reverts.
    uint256 internal constant MAX_CLAIM_FRICTION = 10;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Storage Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The core, which holds the vault's float
    address internal immutable i_metaVifi;

    /// @notice The asset, USDC 6 dp, and the only token this contract moves
    address internal immutable i_usdc;

    /// @notice VifiGovernance, the AccessManager that gates setFees to the Owner and setEpochTiming to the
    /// Curator
    /// @dev The vault has no Guardian gate of its own: it reads the pause from the core
    address internal immutable i_governance;

    // The share supply is the inherited ERC-20 totalSupply().

    /// @notice ERC-7540 operator approvals, by controller then operator
    mapping(address => mapping(address => bool)) internal operators;

    /// @notice The open epoch, which requests join. Never zero, since ERC-7540 reserves request id zero
    uint64 internal epochIndex;

    /// @notice The earliest epoch not fully funded or closed. The next epoch is neither priced nor funded
    /// until this one is whole
    uint64 internal settlementEpoch;

    /// @notice Seconds from an epoch's cutoff to its earliest fulfilment, long enough for the AYC venues to
    /// pay out
    uint64 internal cooldown;

    /// @notice Seconds between cutoffs
    uint64 internal epochLength;

    /// @notice What priced epochs still owe their claimants, USDC 6 dp
    /// @dev Netted out of NAV for every share price: the core's NAV still counts float already owed to
    /// redeemers whose shares have burned, and a price off the gross NAV would be too high
    uint256 internal outstandingObligation;

    mapping(uint64 => Epoch) internal epochs;

    /// @notice Shares requested, by epoch then controller. Repeat requests in one epoch add up here, so
    /// requests sharing an id are fungible as ERC-7540 requires
    mapping(uint64 => mapping(address => uint256)) internal requested;

    /// @notice Shares claimed or discharged, by epoch then controller
    mapping(uint64 => mapping(address => uint256)) internal claimed;

    /// @notice A controller's epochs holding a request, ascending
    /// @dev ERC-7540 claims name no request id, so a claim finds its epoch through this list
    mapping(address => uint64[]) internal controllerEpochs;

    /// @notice The index in a controller's epoch list of its earliest epoch not fully claimed
    mapping(address => uint256) internal claimHead;

    /// @notice Whether an epoch is already in a controller's list, so it is listed once
    mapping(uint64 => mapping(address => bool)) internal epochQueued;

    /// @notice The four fees, in bps. All start at zero
    uint16 internal entryFeeBps;
    uint16 internal exitFeeBps;
    uint16 internal mgmtFeeBps;
    uint16 internal perfFeeBps;

    /// @notice The highest share price a performance fee has been charged against, WAD USDC per share.
    /// Never lowered. A first deposit into an empty vault at a higher price raises it, so new money is not
    /// billed as a gain
    uint256 internal highWaterMark;

    /// @notice When the time fees were last accrued. Updated on every accrual, even with both fees at zero,
    /// so switching a fee on never bills the time it was off
    uint64 internal lastFeeAccrual;

    // Per-epoch totals: shares claimed or discharged (18 dp) and USDC paid out (6 dp).
    mapping(uint64 epoch => uint256 shares) internal epochClaimedShares;
    mapping(uint64 epoch => uint256 assets) internal epochDelivered;

    /// @notice Fees charged but not yet booked to the manager, USDC 6 dp
    /// @dev Booked after the settlement epoch takes what float it can, so fees rank behind redeemers.
    /// liveNav nets them
    uint256 internal pendingFees;

    /// @notice The part of the time fees below one USDC unit, WAD
    /// @dev Carried into the next accrual rather than dropped, so frequent accruals do not round the fee away
    uint256 internal feeDustWad;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Constructor                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Lives here because only the declaring contract may assign its immutables; the input checks come
    /// with it so they run before anything is written
    /// @param _metaVifi The core
    /// @param _usdc The asset, USDC 6 dp
    /// @param _governance VifiGovernance, which gates setFees and setEpochTiming
    /// @param _cooldown Seconds from an epoch's cutoff to its earliest fulfilment, within 1 to 30 days
    /// @param _epochLength Seconds between cutoffs, within 1 to 30 days and at least _cooldown
    constructor(address _metaVifi, address _usdc, address _governance, uint64 _cooldown, uint64 _epochLength) {
        if (_metaVifi == address(0)) revert ZeroMetaVifi();
        if (_usdc == address(0)) revert ZeroAsset();
        if (_governance == address(0)) revert ZeroGovernance();
        _checkEpochTiming(_cooldown, _epochLength);

        i_metaVifi = _metaVifi;
        i_usdc = _usdc;
        i_governance = _governance;
        cooldown = _cooldown;
        epochLength = _epochLength;

        // The first epoch opens now and closes one epoch length out. settlementEpoch starts level with it,
        // so epochs are settled in order from the first request.
        epochIndex = 1;
        settlementEpoch = 1;
        // forge-lint: disable-next-line(unsafe-typecast) , block.timestamp is far below 2**64
        epochs[1].cutoffTime = uint64(block.timestamp) + _epochLength;
        epochs[1].eligibleTime = epochs[1].cutoffTime + _cooldown;

        // Started now, so the first accrual never reads a zero timestamp and bills for all time before it.
        // forge-lint: disable-next-line(unsafe-typecast) , block.timestamp is far below 2**64
        lastFeeAccrual = uint64(block.timestamp);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Internal helpers                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The timing bounds, shared by the constructor and setEpochTiming. The cooldown must not exceed the
    /// epoch length, or one epoch's cooldown runs past the next cutoff
    function _checkEpochTiming(uint64 _cooldown, uint64 _epochLength) internal pure {
        if (_cooldown < MIN_EPOCH_PARAM || _cooldown > MAX_EPOCH_PARAM) revert CooldownOutOfRange(_cooldown);
        if (_epochLength < MIN_EPOCH_PARAM || _epochLength > MAX_EPOCH_PARAM) {
            revert EpochLengthOutOfRange(_epochLength);
        }
        if (_cooldown > _epochLength) revert CooldownExceedsEpochLength(_cooldown, _epochLength);
    }
}
