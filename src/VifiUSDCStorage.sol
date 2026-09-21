// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

// The 6-dp USDC escrow domain against the 18-dp domain shares and every canon quantity live in.
// Declared here rather than imported from `MetaVifi.sol`, which would drag the whole of `MetaVifi` and its
// v4 stack into a contract that deliberately depends on neither: `vifiUSDC` reaches `MetaVifi`
// through an address and five function selectors, and that is the entire coupling.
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
    /// @notice Compiled fee ceilings, from the G-48 cap table. Each is a hard maximum and there is
    /// deliberately NO matching floor: zero must stay a legal setting forever, so that a fee can
    /// be switched off as easily as it was switched on.
    uint16 internal constant MAX_ENTRY_FEE_BPS = 100; // 1%
    uint16 internal constant MAX_EXIT_FEE_BPS = 100; // 1%
    uint16 internal constant MAX_MGMT_FEE_BPS = 200; // 2% per year
    uint16 internal constant MAX_PERF_FEE_BPS = 2000; // 20%
    uint16 internal constant BPS = 10_000;

    /// @notice The epoch machine's compiled bounds, from the same cap table. `cooldown` also
    /// carries a structural floor canon states but this contract cannot check -- the slowest
    /// admitted AYC's redemption latency -- because it cannot see the admitted set. That one is a
    /// Curator obligation, and the cooldown exists to absorb exactly that latency.
    uint64 internal constant MIN_EPOCH_PARAM = 1 days;
    uint64 internal constant MAX_EPOCH_PARAM = 30 days;

    /// @notice The virtual share/asset pair of the OZ inflation mitigation, and the floor on the
    /// first deposit.
    /// @dev THEY ARE EQUAL, AND THAT IS WHAT KEEPS THE FIRST DEPOSIT 1:1. The pair's RATIO is the
    /// price the vault opens at, and canon's Definition 11 fixes that at one share per dollar.
    /// Both sides of every conversion here are already in the 18-dp domain -- assets are widened
    /// by `USDC_TO_WAD` before dividing -- so an offset applied to the share side alone would not
    /// be absorbed by a decimal gap the way OZ's is over a 6-dp asset; it would simply open at
    /// `VIRTUAL_SHARES` shares per dollar. Their MAGNITUDE is what damps the tiny-supply rounding.
    /// @dev THE DONATION HALF OF THE ATTACK IS ALREADY DEAD, independently of these. NAV is read
    /// off `MetaVifi`'s booked ledgers rather than a token balance, so sending USDC to either
    /// address moves nothing (INV9). What is left is share-side rounding against a dust supply,
    /// which the pair damps and `MIN_FIRST_DEPOSIT` -- a full dollar, twelve orders above the
    /// virtual pair -- makes unreachable in practice.
    uint256 internal constant VIRTUAL_SHARES = 1e6;
    uint256 internal constant VIRTUAL_ASSETS = 1e6;
    uint256 internal constant MIN_FIRST_DEPOSIT = 1e6; // 1 USDC

    /// @notice `MetaVifi`. Every crossing goes through this address and no other.
    address internal immutable metaVifi;

    /// @notice The asset. 6 dp, and the only token this contract ever moves.
    address internal immutable usdc;

    /// @notice The address holding the Owner and Curator gates.
    /// @dev IT IS ONE ADDRESS STANDING IN FOR TWO ROLES, and that is the POC's RBAC gap rather
    /// than a decision about who should hold what. Canon separates them -- the Owner is a DAO
    /// timelock over the fees, the Curator a multisig over the epoch timing -- and the split
    /// lands with the governance layer. `MetaVifi` made the same call for the same reason and
    /// parks its gates on `deployer`; this mirrors it so both contracts have one story, and the
    /// Guardian is absent entirely because the pause it operates is read from `MetaVifi`.
    address internal immutable deployer;

    // Canon's `s` -- the share supply -- is the inherited ERC-20's `totalSupply()` and has no
    // declaration of its own here. Noted because the layout below reads against Definition 11's
    // symbols, and `s` is the one that is missing from it.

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

    /// @notice One redemption batch.
    /// @dev `pE` AND `obligation` ARE THE ONLY PRICES THIS CONTRACT EVER STORES, and each is
    /// written exactly once, at fulfilment (INV7). Everything before that point is a share count.
    struct Epoch {
        uint64 cutoffTime; // end of THIS epoch's request window
        uint64 eligibleTime; // cutoffTime + the cooldown in force when it opened
        bool fulfilled; // pE and obligation computed; the whole batch burned
        uint256 sharesRequested; // canon's R_E, fixed at cutoff
        uint256 pE; // WAD USDC/share, canon's p_E = N(t_f)/s(t_f)
        uint256 obligation; // USDC-6 NET payable, struck once
        uint256 paid; // USDC-6 cumulatively committed to this epoch
        // The deposit batch. Appended, not interleaved: the redemption fields above keep their
        // positions, and a fresh deployment is the only one this layout has ever had.
        uint256 assetsRequested; // USDC-6 NET of entry fee, requested in this epoch's window
        uint256 depositShares; // shares minted for the whole deposit batch, struck once
    }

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
    /// Never reset (canon's Remark 9), so a recovery from a drawdown is not charged twice.
    uint256 internal highWaterMark;

    /// @notice When the time-based fees were last accrued. Only read while `mgmtFeeBps` is
    /// nonzero, but written whenever either time-based fee is, so switching one on cannot bill
    /// for the dormant stretch behind it.
    uint64 internal lastFeeAccrual;

    /// @notice USDC-6 already in `A_U` for deposit requests whose shares do not exist yet.
    /// @dev THE MIRROR OF `outstandingObligation`, AND NETTED OUT OF `N_live` FOR THE SAME
    /// REASON. A requested deposit's dollars reach the float at request time -- stakes fund
    /// unstakes, and this contract holds no USDC outside a settlement (INV3) -- but its shares
    /// are minted only at the next epoch's strike. Between the two, `nav()` counts dollars no
    /// share is backed by; pricing off the gross number would hand them to the existing holders.
    /// Netting them out is what makes the strike's mint leave `p` unchanged:
    /// `(N_live + D)/(s + D/p) = p`.
    uint256 internal pendingDepositAssets;

    /// @notice `(epoch, controller) => net USDC-6 requested`.
    mapping(uint64 => mapping(address => uint256)) internal depositRequested;

    /// @notice `(epoch, controller) => shares already claimed out of that batch`.
    mapping(uint64 => mapping(address => uint256)) internal depositClaimed;

    /// @notice Per controller, the epochs it has deposit requests in, oldest first.
    /// @dev The deposit side's own copy of the redeem side's `controllerEpochs`/`claimHead`
    /// pair, so a claim never loops over controllers and never re-scans a settled epoch.
    mapping(address => uint64[]) internal depositEpochs;
    mapping(address => uint256) internal depositClaimHead;
    mapping(uint64 => mapping(address => bool)) internal depositQueued;

    /// @dev The constructor lives here because this is where the immutables are declared, and
    /// Solidity only lets the declaring contract assign them. The input validation comes with it:
    /// a `require` left in the derived constructor would run AFTER these were already written.
    /// @param _metaVifi    `MetaVifi`. Every crossing goes through it.
    /// @param _usdc        The 6-dp asset.
    /// @param _cooldown    Canon's `tau_cd`, seconds, within [1 day, 30 days].
    /// @param _epochLength The batch cadence, seconds, within the same bounds and at least
    ///                     `_cooldown`.
    constructor(address _metaVifi, address _usdc, uint64 _cooldown, uint64 _epochLength) {
        if (_metaVifi == address(0)) revert ZeroMetaVifi();
        if (_usdc == address(0)) revert ZeroAsset();
        _checkEpochTiming(_cooldown, _epochLength);

        metaVifi = _metaVifi;
        usdc = _usdc;
        deployer = msg.sender;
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

    error ZeroMetaVifi();
    error ZeroAsset();
    error CooldownOutOfRange(uint64 cooldown);
    error EpochLengthOutOfRange(uint64 epochLength);
    error CooldownExceedsEpochLength(uint64 cooldown, uint64 epochLength);
}
