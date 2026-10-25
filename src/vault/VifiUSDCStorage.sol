// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// The 6-dp USDC escrow domain against the 18-dp domain shares and the protocol quantities live in.
// Declared here rather than imported from `MetaVifi.sol`, which would drag the whole of `MetaVifi` and its
// v4 stack into a contract that deliberately depends on neither: `vifiUSDC` reaches `MetaVifi`
// through its narrow float interface, and that is the entire coupling.
uint256 constant USDC_TO_WAD = 1e12; // 6 dp -> 18 dp

// Shares are 18 dp and `pE` is a WAD USDC-per-share price, so converting shares to USDC-6 divides
// by `1e18 * 1e12`. It is spelled as its own constant because getting it wrong is a factor of a
// trillion and every claim in the contract divides by it.
uint256 constant SHARE_PRICE_TO_USDC = 1e30;

/// @notice The whole of `vifiUSDC`'s state, split out so the deployable reads as logic alone.
/// @dev DECLARATIONS ARE APPEND-ONLY. New variables go at the end; existing ones are never
/// reordered or removed.
/// @dev THERE IS NO USDC BALANCE, NO NAV, AND NO PER-VFE ANYTHING IN HERE, and the absence is the
/// design rather than an omission. `vifiUSDC` custodies nothing: deposits settle through `MetaVifi`
/// into `A_U` and claims draw back out of it, so the contract's USDC balance is zero outside a
/// transient settlement (INV3). NAV is read live from `MetaVifi` and never cached. The only prices
/// stored anywhere below are `pE` and the obligation struck from it, each written exactly once
/// per epoch, at fulfilment.
abstract contract VifiUSDCStorage {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Structs Definitions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice One redemption batch.
    /// @dev `pE` AND `obligation` ARE THE ONLY PRICES THIS CONTRACT EVER STORES, and each is
    /// written exactly once, at fulfilment (INV7). Everything before that point is a share count.
    struct Epoch {
        uint64 cutoffTime; // end of THIS epoch's request window
        uint64 eligibleTime; // cutoffTime + the cooldown in force when it opened
        bool fulfilled; // pE and obligation computed; the whole batch burned
        uint256 sharesRequested; // R_E, fixed at cutoff
        uint256 pE; // WAD USDC/share, p_E = N(t_f)/s(t_f)
        uint256 obligation; // USDC-6 NET payable, struck once
        uint256 paid; // USDC-6 cumulatively committed to this epoch
    }

    // Existing constructor error selectors.
    error ZeroMetaVifi();
    error ZeroAsset();
    error ZeroGovernance();
    error CooldownOutOfRange(uint64 cooldown);
    error EpochLengthOutOfRange(uint64 epochLength);
    error CooldownExceedsEpochLength(uint64 cooldown, uint64 epochLength);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Constant Variables                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Compiled fee ceilings, from the G-48 cap table. Each is a hard maximum and there is
    /// deliberately NO matching floor: zero must stay a legal setting forever, so that a fee can
    /// be switched off as easily as it was switched on.
    uint16 internal constant MAX_ENTRY_FEE_BPS = 100; // 1%
    uint16 internal constant MAX_EXIT_FEE_BPS = 100; // 1%
    uint16 internal constant MAX_MGMT_FEE_BPS = 200; // 2% per year
    uint16 internal constant MAX_PERF_FEE_BPS = 2_000; // 20%
    uint16 internal constant BPS = 10_000;

    /// @notice The epoch machine's compiled bounds, from the same cap table. `cooldown` also
    /// carries a structural floor canon states but this contract cannot check -- the slowest
    /// admitted AYC's redemption latency -- because it cannot see the admitted set. That one is a
    /// Curator obligation, and the cooldown exists to absorb exactly that latency.
    uint64 internal constant MIN_EPOCH_PARAM = 1 days;
    uint64 internal constant MAX_EPOCH_PARAM = 30 days;

    /// @notice Minimum first deposit, in raw USDC units.
    uint256 internal constant MIN_FIRST_DEPOSIT = 1e6; // 1 USDC

    /// @notice How many settled entries one `clearDust` call walks past, so the claim cursor's catch-up
    /// stays inside a block however many dust requests sit at a controller's head.
    uint256 internal constant MAX_DUST_CLEAR = 32;

    /// @notice The most venue rounding, in raw USDC units, that one claim may lose when the free float
    /// cannot absorb it. A venue that costs more is misreporting, and the claim reverts.
    uint256 internal constant MAX_CLAIM_FRICTION = 10;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Storage Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice `MetaVifi`. Every crossing goes through this address and no other.
    address internal immutable i_metaVifi;

    /// @notice The asset. 6 dp, and the only token this contract ever moves.
    address internal immutable i_usdc;

    /// @notice `VifiGovernance`, the `AccessManager` that answers who may call a gated function.
    /// @dev Canon splits the two parameter surfaces: the Owner (a DAO timelock) sets the fees and
    /// the Curator (a multisig) sets the epoch timing (architecture-map G-50 and D-I; #230).
    /// `VifiGovernance.bindVault` writes both rows, the same way `bindMetaVifi` writes the core's.
    /// The Guardian has no row here because the pause it operates is read from `MetaVifi`.
    address internal immutable i_governance;

    // `s`, the share supply, is the inherited ERC-20's `totalSupply()` and has no declaration of
    // its own here.

    /// @notice ERC-7540 operator approvals: `operators[controller][operator]`.
    mapping(address => mapping(address => bool)) internal operators;

    /// @notice The open epoch `E`, which requests join. Never zero, because zero is never a
    /// `requestId` under ERC-7540.
    uint64 internal epochIndex;

    /// @notice The earliest epoch not fully funded. Strict serialization: `E+1` neither funds nor
    /// prices until this one is whole (INV7).
    uint64 internal settlementEpoch;

    /// @notice Canon's `tau_cd`, seconds. What an epoch waits between its cutoff and its
    /// fulfilment, sized to absorb the slowest admitted AYC's redemption latency.
    uint64 internal cooldown;

    /// @notice The batch cadence, seconds.
    uint64 internal epochLength;

    /// @notice The senior claim on `A_U` from fulfilled-but-unpaid epochs, USDC-6: the sum over
    /// fulfilled epochs of `obligation - delivered`.
    /// @dev IT IS NETTED OUT OF NAV FOR EVERY SHARE-RATIO READ (INV15), and that is the whole
    /// reason it exists as a running total rather than being recomputed. Between an under-funded
    /// fulfilment and its final top-up, `MetaVifi`'s `nav()` still counts float that physically sits
    /// in `A_U` but is already owed to redeemers whose shares have burned. Publishing a price off
    /// the gross number would quote high by exactly the unpaid queue, in the window when the
    /// protocol is least able to honour it.
    uint256 internal outstandingObligation;

    mapping(uint64 => Epoch) internal epochs;

    /// @notice `(epoch, controller) => shares requested`. Repeat requests in one epoch aggregate
    /// here, which is what makes the shared `requestId` fungible in the ERC-7540 sense.
    mapping(uint64 => mapping(address => uint256)) internal requested;

    /// @notice `(epoch, controller) => shares already claimed`.
    mapping(uint64 => mapping(address => uint256)) internal claimed;

    /// @notice A controller's epochs holding a request, ascending.
    /// @dev THIS LIST EXISTS BECAUSE ERC-7540's CLAIM TAKES NO `requestId`. `redeem` and
    /// `withdraw` identify a controller and nothing else, so the contract has to find which
    /// epoch, and therefore which stored `pE`, a claim settles against -- without searching every
    /// epoch that ever existed.
    mapping(address => uint64[]) internal controllerEpochs;

    /// @notice Index into `controllerEpochs[controller]` of its earliest not-fully-claimed epoch.
    mapping(address => uint256) internal claimHead;

    /// @notice Stops one controller appearing twice in `controllerEpochs` for one epoch.
    mapping(uint64 => mapping(address => bool)) internal epochQueued;

    /// @notice The four G-50 fee rows, in basis points. All ship at zero.
    uint16 internal entryFeeBps;
    uint16 internal exitFeeBps;
    uint16 internal mgmtFeeBps;
    uint16 internal perfFeeBps;

    /// @notice The highest share price a performance fee has already been charged against, WAD.
    /// Never lowered across drawdowns, fee changes, or zero supply. A higher entry price
    /// after zero supply raises the baseline so it cannot be billed as a gain.
    uint256 internal highWaterMark;

    /// @notice When the time-based fees were last accrued. Only read while `mgmtFeeBps` is
    /// nonzero, but written whenever either time-based fee is, so switching one on cannot bill
    /// for the dormant stretch behind it.
    uint64 internal lastFeeAccrual;

    // Appended claim counters. Values use 18-decimal shares and raw USDC assets.
    mapping(uint64 epoch => uint256 shares) internal epochClaimedShares;
    mapping(uint64 epoch => uint256 assets) internal epochDelivered;

    /// @notice Fees charged but not yet booked into `MetaVifi`'s purse, USDC-6 (#231 review).
    /// @dev Every fee queues here and books once the settlement epoch is funded, as much as the
    /// unreserved float covers, so a fee ranks behind the redeemers and never reverts a strike.
    /// `liveNav()` nets it, so the share price never counts a fee owed but not yet booked.
    uint256 internal pendingFees;

    /// @notice The sub-unit residue of the time fees, WAD, below one raw USDC unit.
    /// @dev Carried into the next accrual rather than floored away, so a vault touched every few
    /// seconds still pays its management fee (2026-10-08 audit lead).
    uint256 internal feeDustWad;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Constructor                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The constructor lives here because this is where the immutables are declared, and
    /// Solidity only lets the declaring contract assign them. The input validation comes with it:
    /// a `require` left in the derived constructor would run AFTER these were already written.
    /// @param _metaVifi    `MetaVifi`. Every crossing goes through it.
    /// @param _usdc        The 6-dp asset.
    /// @param _governance  `VifiGovernance`, which gates `setFees` and `setEpochTiming`.
    /// @param _cooldown    Canon's `tau_cd`, seconds, within [1 day, 30 days].
    /// @param _epochLength The batch cadence, seconds, within the same bounds and at least
    ///                     `_cooldown`.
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

        // Genesis. The first epoch opens now and closes one cadence out; `settlementEpoch` starts
        // level with it, so the machine is already serialized before anything can request.
        epochIndex = 1;
        settlementEpoch = 1;
        epochs[1].cutoffTime = uint64(block.timestamp) + _epochLength;
        epochs[1].eligibleTime = epochs[1].cutoffTime + _cooldown;

        // Started here rather than on the first touch, so the accrual clock can never be read as
        // zero and bill the whole span since the epoch for a fee that was dormant through it.
        lastFeeAccrual = uint64(block.timestamp);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Internal helpers                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Shared by the constructor and the Curator setter so the bounds are stated once. The
    /// ordering condition is the one that is easy to miss: without `cooldown <= epochLength` an
    /// epoch's cooldown spills past the next cutoff, and two batches contend for one assembly.
    function _checkEpochTiming(uint64 _cooldown, uint64 _epochLength) internal pure {
        if (_cooldown < MIN_EPOCH_PARAM || _cooldown > MAX_EPOCH_PARAM) revert CooldownOutOfRange(_cooldown);
        if (_epochLength < MIN_EPOCH_PARAM || _epochLength > MAX_EPOCH_PARAM) {
            revert EpochLengthOutOfRange(_epochLength);
        }
        if (_cooldown > _epochLength) revert CooldownExceedsEpochLength(_cooldown, _epochLength);
    }
}
