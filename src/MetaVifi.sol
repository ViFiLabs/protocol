// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {IVifiGovernance} from "src/interfaces/IVifiGovernance.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {SqrtPriceMath} from "v4-core/src/libraries/SqrtPriceMath.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";
import {FT} from "src/tokens/FT.sol";
import {RT} from "src/tokens/RT.sol";
import {GenesisMath} from "src/math/GenesisMath.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {Errors} from "src/utils/Errors.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
import {IVifiUSDC} from "src/interfaces/IVifiUSDC.sol";
import {IRent, MAX_ALPHA_BPS} from "src/interfaces/core/IRent.sol";
import {IVARQ} from "src/interfaces/core/IVARQ.sol";
import {IOTCDesk} from "src/interfaces/core/IOTCDesk.sol";
import {ICircuitBreaker} from "src/interfaces/core/ICircuitBreaker.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {IRealizer} from "src/interfaces/core/IRealizer.sol";
import {AirlockLib} from "src/lib/AirlockLib.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {GuarantorLib} from "src/lib/GuarantorLib.sol";
import {MintLib} from "src/lib/MintLib.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {TerminationLib} from "src/lib/TerminationLib.sol";
import {ThetaClockLib} from "src/lib/ThetaClockLib.sol";
import {VARQLib} from "src/lib/VARQLib.sol";
import {AycLib} from "src/lib/AycLib.sol";
import {AYC_ROUNDING_UNIT} from "src/interfaces/IBaseAYCAdapter.sol";
import {IAYCRegistry, MIN_FREEZE_WINDOW} from "src/interfaces/core/IAYCRegistry.sol";
import {ICustodian} from "src/interfaces/core/ICustodian.sol";
import {IGuarantor} from "src/interfaces/core/IGuarantor.sol";
import {IDepth, DEPTH_NAV_CAP_BPS, DEPTH_EXIT_CAP_BPS, DEPTH_FEE_FLOOR_MULTIPLE} from "src/interfaces/core/IDepth.sol";
import {IAirlock} from "src/interfaces/core/IAirlock.sol";
import {IRegistry} from "src/interfaces/core/IRegistry.sol";
import {IAdmin} from "src/interfaces/core/IAdmin.sol";
import {IBindings} from "src/interfaces/core/IBindings.sol";
import {IThetaSync} from "src/interfaces/core/IThetaSync.sol";
import {IManagerFees} from "src/interfaces/core/IManagerFees.sol";
import {IDeprecated} from "src/interfaces/core/IDeprecated.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {WaterfallLib} from "src/lib/WaterfallLib.sol";

/// @notice The parts of an ssAMM hook the core calls. Declared inline rather than importing ssAMMHook,
/// which pulls in the whole v4 hook stack
/// @dev One hook serves one pool, bound once from its own beforeInitialize, so poolKey names that pool.
/// totalShares includes the hook's locked minimum-liquidity shares, which belong to no Guarantor
interface IssAMMHook {
    function poolKey() external view returns (PoolKey memory);
    function totalShares() external view returns (uint256);
    function bindCurrency(address core, bytes32 id) external;
    function settleRent(address holder) external returns (uint256 owed);
    function reserves() external view returns (uint256 r0, uint256 r1);
    function wadScales() external view returns (uint256 s0, uint256 s1);
    function amplification() external view returns (uint256);
}

// Converts USDC's 6 dp to the 18 dp of the token legs and every protocol quantity. File level so
// ViFiFactory reads the same number; NatSpec is not valid on a file-level variable.
uint256 constant USDC_TO_WAD = 1e12; // 6 dp -> 18 dp

// Dust tolerance on a currency's headroom, relative to its redemption-token supply: at or under it
// lambda reports no subsidy. It absorbs rounding only. File level so ViFiLens reads the same value.
uint256 constant EPSILON = 1e9; // 1e-9, WAD

// The buffer floor, 1% of vault NAV (navL() / 100): the slice of the float no deployment may take.
// File level so ViFiLens reports the floor from the same constant.
uint256 constant BUFFER_FLOOR_DIVISOR = 100;

// One raw USDC unit of valuation residue may be ignored at the vault's pricing and claim gates.
uint256 constant AYC_ROUNDING_DUST = AYC_ROUNDING_UNIT;

// Each currency's pulls in the raise round down twice, so a loss they cover can leave this many raw units per
// currency. The claim gates and the pending-loss record let this much through.
uint256 constant PULL_ROUNDINGS_PER_CURRENCY = 2;

/// @notice The ViFi core ledger: mints each currency's fiat and redemption tokens against an oracle rate,
/// holds the escrow that backs them and the vault's float, and custodies the core's pool positions
/// @dev Minting runs through expansion and addDepth (MintLib) and burning through contraction (CoreLib.burn)
contract MetaVifi is IMetaVifi, ReentrancyGuardTransient {
    using SafeERC20 for IERC20;
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    error DrawExceedsMax(uint256 requested, uint256 max);
    /// @notice Governance does not admit the caller at selector now, or the caller is not the currency's ssAMM hook
    /// @dev A role with an execution delay gets this error too: it must schedule the call through VifiGovernance
    error NotAuthorized(address caller, bytes4 selector);
    /// @notice The Guardian has paused the whole protocol until the given time
    error ProtocolPaused(uint256 until);

    /// @notice The Guardian has paused this currency until the given time
    error CurrencyPaused(bytes32 id, uint256 until);

    /// @notice pause was asked for longer than the configured maximum; it refuses rather than clamping
    error PauseDurationExceedsMax(uint256 duration, uint256 max);

    /// @notice pause was called with isGlobal true and a currency named
    error PauseScopeMismatch(bytes32 id);

    /// @notice The pauseMax_ constructor argument is zero or above the compiled ceiling
    error PauseMaxOutOfRange(uint256 pauseMax);

    /// @notice The Allocator's defend spend would pass its cap for the current window
    error DefendCapExceeded(uint256 requested, uint256 spent, uint256 cap);

    /// @notice The defendCapBps_ constructor argument is zero or above the compiled ceiling
    error DefendCapBpsOutOfRange(uint256 defendCapBps);

    /// @notice The defendWindow_ constructor argument is below the compiled floor
    error DefendWindowTooShort(uint256 defendWindow);

    /// @notice The governance_ constructor argument has no code
    error GovernanceHasNoCode(address governance);
    error FeeExceedsPurse(uint256 requested, uint256 purse);
    error ZeroRecipient();
    error VaultAlreadySet();
    error ZeroVault();
    error NotVault();
    error NotFactory();
    error FactoryAlreadySet();
    error ZeroFactory();
    /// @notice The caller's varqCallback paid the core less of token than the swap owed
    error UnderPaid(address token, uint256 received, uint256 owed);
    /// @notice A USDC payout needed the AYC venue to cover what idle USDC could not, and the venue did not pay
    error VenueCannotPay(uint256 idle, uint256 owed, bytes reason);
    /// @notice A swap was asked for a zero amount
    error ZeroAmount();
    /// @notice expansion or contraction was called outside a v4 lock; both run only inside the caller's lock
    error NotInLock();
    error NotKeeper();
    error KeeperAlreadySet();
    error ZeroKeeper();
    error FrictionExceedsFloat(uint256 friction, uint256 float);
    error UnknownCurrency(bytes32 id);
    error CurrencyExists(bytes32 id);
    error KeyMismatch(bytes32 id);
    error NoLiquidityMinted(bytes32 id);
    error RLocationInvariantViolated(uint256 supply, uint256 located);
    /// @notice The core holds fewer fiat tokens than its parked books record
    error FLocationInvariantViolated(uint256 held, uint256 parked);
    error ExerciseShortfall(uint256 available, uint256 required);
    error PullExceedsHub(uint256 requested, uint256 available);
    error RemovalExceedsResidual(uint256 requested, uint256 residual);
    error ParkedFiatShortfall(uint256 required, uint256 available);
    error RrMaxBelowPar(uint256 rrMax);
    error HeadroomWithinCap(uint256 rr, uint256 rrMax);
    error HeadroomNegative(uint256 sU, uint256 sR);
    error ReferenceRateZero();
    /// @notice The unbooked loss is within what the vault's books can absorb, so no depth may be realized
    error ForcedRealizationNotRequired(uint256 residual, uint256 vaultClaim);
    /// @notice The loss passes what the vault's books can absorb, and no live currency has depth left to realize
    error NoLiquidCapacity(uint256 unmet);
    /// @notice A holder's claim would be paid ahead of a loss that is past the rent and not written off yet; the
    /// raise has to close the live currencies and write it off first
    error ForcedRealizationRequired(uint256 pastVaultClaim, uint256 rent);
    /// @notice declareTermination was called on a currency the Guardian has not co-signed
    error NotCosigned(bytes32 id);
    /// @notice A claim was made on a currency that is not terminated; a live currency exits through contraction
    error NotTerminated(bytes32 id);
    /// @notice A claim asks for more dollars than are left in the currency's escrow
    error ClaimExceedsEscrow(uint256 requested, uint256 available);
    /// @notice A currency's theta floor is outside the configured bounds
    error ThetaMinOutOfRange(uint256 thetaMin, uint256 floor, uint256 ceiling);
    /// @notice The configured theta bounds are not a range: the floor is zero or the ceiling is below it
    error ThetaMinBoundsOutOfRange(uint256 floor, uint256 ceiling);
    /// @notice The configured grace window is outside its configured bounds
    error GraceWindowOutOfRange(uint256 graceWindow);
    /// @notice The configured grace-window bounds are not a range: the floor is zero or the ceiling is below it
    error GraceWindowBoundsOutOfRange(uint256 floor, uint256 ceiling);
    /// @notice The currency is terminated and no longer takes this call
    error CurrencyTerminated(bytes32 id);
    /// @notice DEPRECATED: setOtcPremiumLimit is closed - see setOtcPrices
    error OtcPremiumNotPositive();
    /// @notice DEPRECATED: setOtcPremiumLimit is closed - see setOtcPrices
    error OtcPremiumTooLarge(uint256 premiumLimit);
    /// @notice setOtcFloors was passed a retention share above the compiled ceiling
    error OtcFloorTooHigh(uint256 floor, uint256 max);
    /// @notice An OTC fill changed the fiat token's supply; a fill only moves books, so the supply must not change
    error OtcFiatLocationInvariantViolated(bytes32 ccy);

    /// @inheritdoc IBindings
    IERC20 public immutable usdc;

    /// @notice The basis-point denominator: 10_000 bps is 100%
    uint256 internal constant BPS = 10_000;

    /// @inheritdoc IBindings
    IPoolManager public immutable poolManager;

    /// @notice VifiGovernance, which answers every role-gated call on this contract
    /// @dev Immutable and with no setter: role holders rotate inside VifiGovernance, never this pointer
    address internal immutable i_governance;

    /// @notice The longest single pause, seconds, at most MAX_PAUSE_DURATION
    uint256 internal immutable i_pauseMax;

    /// @notice The window the Allocator's defend cap is measured over, seconds, at least MIN_DEFEND_WINDOW
    uint256 internal immutable i_defendWindow;

    /// @notice The Allocator's defend cap per window, as a share of the currency's escrow, bps, at most
    /// ALLOCATOR_DEFEND_CAP_BPS
    uint256 internal immutable i_defendCapBps;

    /// @notice The range each currency's own theta floor must sit inside, WAD, as a fraction of its genesis D
    /// @dev The floor is per currency: the Issuer signs its first value, and the Curator moves it inside this
    /// range
    uint256 internal immutable i_thetaMinFloor;
    uint256 internal immutable i_thetaMinCeiling;

    /// @notice How long a theta breach may stand before enforceTermination terminates, seconds, not counting
    /// paused time. One value for every currency
    uint256 internal immutable i_graceWindow;

    /// @notice The range the grace window must sit inside, seconds
    uint256 internal immutable i_graceWindowFloor;
    uint256 internal immutable i_graceWindowCeiling;

    /// @notice How long a loss above the rounding allowance may stay unbooked before the raise closes currencies to
    /// book it, seconds. One value for every currency, fixed at deployment
    uint256 internal immutable i_pendingLossWindow;

    /// @notice The compiled ceiling on the configured pause maximum
    /// @dev Compiled rather than configured: the Guardian acts with no delay, so this is what bounds how long
    /// a compromised Guardian can hold the protocol shut
    uint256 internal constant MAX_PAUSE_DURATION = 7 days;

    /// @notice The compiled range of the configured pending-loss window, which config may only tighten
    /// @dev Both ends bind. The floor is one day: a shorter window would close a currency over a loss that the
    /// next mark or a venue recovery was about to place. The ceiling is thirty days, the longest the vault's share
    /// doors may stay refused behind a pending loss before a currency closes; a longer window would let a mistyped
    /// config value leave them refused for months
    uint256 internal constant MIN_PENDING_LOSS_WINDOW = 1 days;
    uint256 internal constant MAX_PENDING_LOSS_WINDOW = 30 days;

    /// @notice The compiled ceiling on the Allocator's defend cap, bps; config may only set it lower
    /// @dev Compiled so a mistyped config value cannot widen the Allocator's power. The Curator is not capped.
    /// Open: whether this cap should bind every governance defend or only the Allocator's
    uint256 internal constant ALLOCATOR_DEFEND_CAP_BPS = 2_500;

    /// @notice The compiled floor under the configured defend window
    /// @dev A floor rather than a ceiling: a shorter window resets the cap more often and so admits more spend
    uint256 internal constant MIN_DEFEND_WINDOW = 1 days;

    /// @notice The validity window for a Guardian termination co-sign
    uint256 internal constant COSIGN_LAPSE = 7 days;

    /// @notice The wait after a depth call before either direction can run again, on any currency
    uint256 internal constant DEPTH_COOLDOWN = 7 days;

    /// @notice A recorded theta breach holds the vault's share doors shut once it reaches this share of the
    /// grace window, expressed as the divisor of the window
    uint256 internal constant PENDING_GRACE_DIVISOR = 2;

    /// @notice The compiled bounds on the AYC exposure ramp, which config may only tighten: shares of AUM in
    /// bps, and the shortest window between two raises
    uint256 internal constant RAMP_INITIAL_MAX_BPS = 500;
    uint256 internal constant RAMP_STEP_MAX_BPS = 500;
    uint256 internal constant RAMP_CEILING_MAX_BPS = 4_000;
    uint256 internal constant RAMP_WINDOW_MIN = 1 days;

    /// @inheritdoc IAirlock
    uint256 public immutable rrMax;

    /// @inheritdoc ICustodian
    uint256 public aU; // the float, USDC 6 dp

    /// @inheritdoc ICustodian
    uint256 public tU;

    /// @inheritdoc ICustodian
    uint256 public aResU;

    /// @notice vifiUSDC, the only address that may call the float functions. Zero until setVault binds it
    /// @dev Write-once: the float custodies real USDC, so nothing may re-point it once bound
    address internal vault;

    /// @notice The registry of currencies, keyed by id. ViFiFactory.registerCurrency writes each entry
    mapping(bytes32 => DataTypes.Currency) internal currencies;

    /// @inheritdoc IRegistry
    bytes32[] public currencyIds;

    /// @inheritdoc IBindings
    address public factory;

    /// @inheritdoc IBindings
    BaseAYCAdapter public adapter;

    /// @inheritdoc IRealizer
    /// @dev Deposits, withdrawals and write-downs move it too, so a mark never books principal as gain
    mapping(address => uint256) public aycMarked;

    /// @inheritdoc ICircuitBreaker
    /// @dev Kept here rather than in VifiGovernance: every swap reads it, and it expires without a keeper call
    uint256 public pausedUntil;

    /// @inheritdoc ICircuitBreaker
    /// @dev A mapping rather than a Currency field: currency(id) copies the whole struct, so new per-currency
    /// state goes in a mapping
    /// @dev Key zero holds a copy of the global deadline, which the theta clock reads; pause writes both
    mapping(bytes32 => uint256) public pausedUntilOf;

    /// @inheritdoc ITerminator
    mapping(bytes32 => uint256) public cosignedAtOf;

    /// @inheritdoc IAirlock
    mapping(bytes32 => uint256) public defendSpentOf;

    /// @notice When id's current defend window opened; the spend count resets on the first spend after it ends
    mapping(bytes32 => uint256) internal defendWindowStartOf;

    /// @notice One currency's OTC routing state: the Allocator's two door prices and the Curator's two
    /// parked-book floors
    mapping(bytes32 => DataTypes.OtcState) internal otcOf;

    /// @notice One currency's rent accumulator: the Guarantors' fee share per live Guarantor share, scaled by
    /// 1e18. Live shares exclude the hook's locked minimum-liquidity shares
    /// @dev Each Guarantor's debt against it lives in ssAMMHook, where share balances change
    mapping(bytes32 => uint256) internal rentPerShare;

    /// @inheritdoc ITerminator
    /// @dev Zero only for an unregistered id: registration and setThetaMin refuse a floor outside the positive
    /// bounds
    mapping(bytes32 => uint256) public thetaMinOf;

    /// @dev Retired, replaced by thetaClockOf. The slots stay so the slots after them keep their positions
    mapping(bytes32 => uint256) internal retiredThetaBreachedAtOf;
    mapping(bytes32 => uint256) internal pausedForOf;
    mapping(bytes32 => uint256) internal pauseStartedAtOf;

    /// @inheritdoc IBindings
    address public keeper;

    /// @notice The AYC venue registry: listed adapters, their admission parameters and the exposure ramp
    /// @dev Deploying dollars to a venue moves no ledger: aU and each currency's sU stay as they are, and only
    /// where the assets backing them sit changes
    DataTypes.AycRegistry internal ayc;

    /// @notice Each currency's theta breach clock, moved by TerminationLib.syncTheta at every write that can
    /// move theta
    mapping(bytes32 => DataTypes.ThetaClock) internal thetaClockOf;

    /// @inheritdoc IDepth
    uint256 public depthNextAt;

    /// @inheritdoc ITerminator
    /// @dev Appended after every earlier slot: the layout is append-only. Written once, from the Issuer's seed
    /// deposit in addLiquidity, and never again; zero until then
    mapping(bytes32 => uint256) public genesisDOf;

    /// @inheritdoc IRealizer
    /// @dev Appended after every earlier slot: the layout is append-only. Written only where the books are read: a
    /// raise that leaves a remainder sets it, and a raise or a mark that finds none clears it
    uint256 public pendingLossSince;

    modifier onlyVault() {
        _onlyVault();
        _;
    }

    /// @dev Out of line so the check is emitted once rather than at each float function
    function _onlyVault() internal view {
        if (msg.sender != vault) revert NotVault();
    }

    /// @notice Gates registerCurrency to the bound ViFiFactory
    modifier onlyFactory() {
        if (msg.sender != factory) revert NotFactory();
        _;
    }

    /// @notice Gates the keeper functions to the bound VifiKeeper, which calls them inside its own v4 lock
    /// @dev It asks VifiGovernance nothing, so no governance action can block or open these functions
    modifier onlyKeeper() {
        _onlyKeeper();
        _;
    }

    /// @notice Gates a function to the callers VifiGovernance admits at its selector right now
    /// @dev Requires immediate admission: a role with a delay passes only while VifiGovernance executes its
    /// scheduled call. Where a function also takes notTerminated or whenNotPaused, those run first, so a
    /// terminated or paused currency reports its state before the caller's role
    modifier onlyGovernance() {
        _onlyGovernance();
        _;
    }

    /// @dev The gate's body, out of line so it is emitted once rather than at every gated function
    function _onlyGovernance() internal view {
        (bool immediate,) = IAccessManager(i_governance).canCall(msg.sender, address(this), msg.sig);
        if (!immediate) revert NotAuthorized(msg.sender, msg.sig);
    }

    /// @dev onlyKeeper's body, out of line for the same reason
    function _onlyKeeper() internal view {
        if (msg.sender != keeper) revert NotKeeper();
    }

    /// @notice Gates deployHubToHeadroom: a Curator passes uncapped; anyone else must hold the Allocator role
    /// and is charged against the defend cap
    /// @dev A Curator's spend never counts against the cap. A scheduled call arrives from VifiGovernance, which
    /// is not a Curator, so it is capped and charged like a direct Allocator call. Runs after notTerminated
    modifier onlyAllocatorWithinCapOrCurator(bytes32 id, uint256 amount) {
        _onlyAllocatorWithinCapOrCurator(id, amount);
        _;
    }

    /// @dev Not view: the Allocator branch charges the cap before the function's own effects. It resolves the
    /// entry with _currency first, so an unknown id reverts UnknownCurrency rather than DefendCapExceeded
    function _onlyAllocatorWithinCapOrCurator(bytes32 id, uint256 amount) internal {
        if (IVifiGovernance(i_governance).isCurator(msg.sender)) return;
        _onlyGovernance();
        _chargeAllocatorDefendBudget(id, _currency(id), amount);
    }

    /// @notice Refuses every operating function on a terminated currency
    /// @dev It gates external functions only. MintLib.mint, MintLib.mintLegs, CoreLib.deployToHeadroom and
    /// CoreLib.burn carry no check, because termination calls them itself, so any new external caller of them
    /// must take this modifier. Without it, pushToHub would succeed and strand float in a closed currency's hub. An unknown id
    /// passes here and reverts UnknownCurrency in the body
    modifier notTerminated(bytes32 id) {
        _notTerminated(id);
        _;
    }

    /// @notice Admits only a terminated currency: its claims settle at the rate locked at termination
    /// @dev Resolves the entry first, so an unknown id reverts UnknownCurrency
    modifier whenTerminated(bytes32 id) {
        if (!_currency(id).terminated) revert NotTerminated(id);
        _;
    }

    /// @notice Refuses a user door while the protocol or this currency is paused
    /// @dev Runs after the door's termination check where it has one (notTerminated, or whenTerminated on
    /// claimFiat; claimRent has none). A door only a role or a core contract can call carries no pause gate, and
    /// neither do markYield, realizeForLoss, convertExcessHeadroom and declareTermination, so a pause cannot stop
    /// a wind-down. Holders' token transfers are never paused
    modifier whenNotPaused(bytes32 id) {
        _whenNotPaused(id);
        _;
    }

    /// @dev Checks the protocol-wide pause first, then the currency's. Exclusive at the deadline: pausedUntil is
    /// the first live instant, so pause(..., 0) releases at once
    function _whenNotPaused(bytes32 id) internal view {
        uint256 until = pausedUntil;
        if (block.timestamp < until) revert ProtocolPaused(until);
        until = pausedUntilOf[id];
        if (block.timestamp < until) revert CurrencyPaused(id, until);
    }

    /// @notice Refuses expansion and contraction unless the caller already holds a v4 lock
    /// @dev A swap checks its own balance around varqCallback, so nothing that can raise that balance may run
    /// inside the callback. VifiKeeper's functions run only inside a lock VifiKeeper opens, and
    /// PoolManager.unlock reverts while this one is open, so the callback cannot reach them. Every keeper
    /// function that moves a token also carries nonReentrant. Any open lock passes, so a router can compose
    modifier inLock() {
        _inLock();
        _;
    }

    /// @dev Reads the PoolManager's lock slot with one exttload
    function _inLock() internal view {
        if (!TransientStateLibrary.isUnlocked(poolManager)) revert NotInLock();
    }

    /// @dev The gate's body, out of line so it is emitted once rather than at every gated function
    function _notTerminated(bytes32 id) internal view {
        if (currencies[id].terminated) revert CurrencyTerminated(id);
    }

    /// @dev A single memory pointer keeps the constructor decoder within the legacy stack limit
    struct TerminationParams {
        uint256 thetaMinFloor;
        uint256 thetaMinCeiling;
        uint256 graceWindow;
        uint256 graceWindowFloor;
        uint256 graceWindowCeiling;
        uint256 pendingLossWindow;
    }

    constructor(
        address usdc_,
        address poolManager_,
        uint256 rrMax_,
        address governance_,
        uint256 pauseMax_,
        uint256 defendWindow_,
        uint256 defendCapBps_,
        TerminationParams memory _termination,
        DataTypes.RampParams memory _ramp
    ) {
        if (rrMax_ < 1e18) revert RrMaxBelowPar(rrMax_);
        if (governance_.code.length == 0) revert GovernanceHasNoCode(governance_);
        if (pauseMax_ == 0 || pauseMax_ > MAX_PAUSE_DURATION) revert PauseMaxOutOfRange(pauseMax_);
        // A venue's freeze window is at most the pause ceiling and at least MIN_FREEZE_WINDOW, so a lower
        // ceiling would refuse every listing.
        if (pauseMax_ < MIN_FREEZE_WINDOW) revert Errors.AYC__PauseMaxBelowFreezeFloor(pauseMax_, MIN_FREEZE_WINDOW);
        if (defendWindow_ < MIN_DEFEND_WINDOW) revert DefendWindowTooShort(defendWindow_);
        if (defendCapBps_ == 0 || defendCapBps_ > ALLOCATOR_DEFEND_CAP_BPS) {
            revert DefendCapBpsOutOfRange(defendCapBps_);
        }
        // Each pair of bounds must be a range: ordered, with a positive floor. A zero floor is what a
        // missing config key parses to, and it would admit a theta floor no currency can ever breach.
        if (_termination.thetaMinFloor == 0 || _termination.thetaMinCeiling < _termination.thetaMinFloor) {
            revert ThetaMinBoundsOutOfRange(_termination.thetaMinFloor, _termination.thetaMinCeiling);
        }
        if (_termination.graceWindowFloor == 0 || _termination.graceWindowCeiling < _termination.graceWindowFloor) {
            revert GraceWindowBoundsOutOfRange(_termination.graceWindowFloor, _termination.graceWindowCeiling);
        }
        if (
            _termination.graceWindow < _termination.graceWindowFloor
                || _termination.graceWindow > _termination.graceWindowCeiling
        ) {
            revert GraceWindowOutOfRange(_termination.graceWindow);
        }
        // A zero window would close a currency at the first raise that leaves a remainder.
        if (
            _termination.pendingLossWindow < MIN_PENDING_LOSS_WINDOW
                || _termination.pendingLossWindow > MAX_PENDING_LOSS_WINDOW
        ) {
            revert Errors.Core__PendingLossWindowOutOfRange(
                _termination.pendingLossWindow, MIN_PENDING_LOSS_WINDOW, MAX_PENDING_LOSS_WINDOW
            );
        }
        // Config may only tighten the compiled ramp. Zero is what a missing key parses to: a zero
        // window would let every step raise again at once, and a zero bps value freezes the ramp.
        if (
            _ramp.initialBps == 0 || _ramp.initialBps > RAMP_INITIAL_MAX_BPS || _ramp.stepBps == 0
                || _ramp.stepBps > RAMP_STEP_MAX_BPS || _ramp.ceilingBps < _ramp.initialBps
                || _ramp.ceilingBps > RAMP_CEILING_MAX_BPS || _ramp.window < RAMP_WINDOW_MIN
        ) {
            revert Errors.AYC__RampOutOfRange(_ramp.initialBps, _ramp.stepBps, _ramp.ceilingBps, _ramp.window);
        }
        usdc = IERC20(usdc_);
        poolManager = IPoolManager(poolManager_);
        i_governance = governance_;
        i_pauseMax = pauseMax_;
        i_defendWindow = defendWindow_;
        i_defendCapBps = defendCapBps_;
        i_thetaMinFloor = _termination.thetaMinFloor;
        i_thetaMinCeiling = _termination.thetaMinCeiling;
        i_graceWindow = _termination.graceWindow;
        i_graceWindowFloor = _termination.graceWindowFloor;
        i_graceWindowCeiling = _termination.graceWindowCeiling;
        i_pendingLossWindow = _termination.pendingLossWindow;
        rrMax = rrMax_;
        ayc.ramp = _ramp;
    }

    /// @dev Brings id's theta breach clock up to now. Called at the end of every write that can move theta
    function _syncTheta(bytes32 id) internal returns (DataTypes.ThetaOutcome) {
        return
            TerminationLib.syncTheta(currencies, thetaClockOf, thetaMinOf, genesisDOf, pausedUntilOf, id, i_graceWindow);
    }

    /// @inheritdoc ICircuitBreaker
    function pause(bool isGlobal, bytes32 ccy, uint256 duration) external onlyGovernance {
        if (duration > i_pauseMax) revert PauseDurationExceedsMax(duration, i_pauseMax);

        uint256 until = block.timestamp + duration;
        if (isGlobal) {
            if (ccy != bytes32(0)) revert PauseScopeMismatch(ccy);
        } else {
            _currency(ccy); // existence check only; the pause lives in pausedUntilOf
        }
        // The previous window is settled before this one replaces it, so a Guardian that
        // re-pauses, extends or releases early tolls exactly the time it actually stopped. The
        // new window then starts here. An early release (`duration == 0`) starts nothing,
        // because `until` is now and there is no time left in it to toll. A global window settles
        // every clock, and the clock counts time that both scopes cover once.
        TerminationLib.repause(thetaClockOf, currencyIds, pausedUntilOf, ccy, until);
        if (isGlobal) pausedUntil = until;

        emit ICircuitBreaker.PauseSet(isGlobal, ccy, until);
    }

    /// @inheritdoc ITerminator
    function cosignTermination(bytes32 id) external onlyGovernance {
        _currency(id); // existence check only; the co-sign is not a registry field
        cosignedAtOf[id] = block.timestamp;
        emit ITerminator.TerminationCosigned(id, block.timestamp);
    }

    /// @inheritdoc IBindings
    function governance() external view returns (address) {
        return i_governance;
    }

    /// @inheritdoc IAdmin
    function setVault(address vault_) external onlyGovernance {
        if (vault != address(0)) revert VaultAlreadySet();
        if (vault_ == address(0)) revert ZeroVault();
        vault = vault_;
    }

    /// @inheritdoc IAdmin
    function setFactory(address factory_) external onlyGovernance {
        if (factory != address(0)) revert FactoryAlreadySet();
        if (factory_ == address(0)) revert ZeroFactory();
        factory = factory_;
    }

    /// @inheritdoc IAdmin
    function setKeeper(address keeper_) external onlyGovernance {
        if (keeper != address(0)) revert KeeperAlreadySet();
        if (keeper_ == address(0)) revert ZeroKeeper();
        keeper = keeper_;
    }

    /// @inheritdoc IDeprecated
    function setAdapter(address) external pure {
        revert Errors.AYC__DeprecatedSelector();
    }

    /// @inheritdoc IAYCRegistry
    function listAdapter(address venue, DataTypes.AdmissionParams calldata params) external onlyGovernance {
        AycLib.listAdapter(ayc, aycMarked, venue, params, i_pauseMax);
    }

    /// @inheritdoc IAYCRegistry
    function stepAdapterCap(address venue, uint256 newCap, uint256 readGas, uint256 writeGas) external onlyGovernance {
        AycLib.stepAdapterCap(ayc, aycMarked, venue, newCap, readGas, writeGas);
    }

    /// @inheritdoc IAYCRegistry
    /// @dev Keeper only, as markYield: a loss past the vault's claim escalates into the raise, which unwinds depth
    /// and so needs the keeper's lock. The float moves as in _markLedger
    function writeDown(address venue, uint256 w, bytes32 evidence) external nonReentrant onlyKeeper {
        uint256 reserved = aResU;
        (uint256 free, uint256 shortfall) = WaterfallLib.writeDown(
            currencies, currencyIds, aycMarked, aU - reserved, tU + reserved, usdc, ayc, venue, w, evidence
        );
        aU = free + reserved;
        // A write-down moves one venue's watermark, so the books may still hold another venue's unmarked loss: only
        // the raise follows, and a mark books the rest
        if (shortfall != 0) _raise();
    }

    /// @inheritdoc IAYCRegistry
    function delistAdapter(address venue) external onlyGovernance {
        AycLib.delistAdapter(ayc, aycMarked, venue);
    }

    /// @inheritdoc IAYCRegistry
    function forceDelistAdapter(address venue) external onlyGovernance {
        AycLib.forceDelistAdapter(ayc, aycMarked, venue);
    }

    /// @inheritdoc IAYCRegistry
    /// @dev Books nothing: the USDC stays idle, outside the NAV, and joins neither the float nor the pending gain
    function recoverRetiredVenue(address venue) external onlyGovernance nonReentrant returns (uint256 redeemed) {
        redeemed = AycLib.redeemRetired(venue);
    }

    /// @inheritdoc IVARQ
    function expansion(bytes32 id, int256 amount, address recipient, bytes calldata data)
        external
        inLock
        nonReentrant
        notTerminated(id)
        whenNotPaused(id)
        returns (uint256 usdcIn, uint256 ftOut)
    {
        // The OTC leg, the mint, the swap and the books; the Expansion event is the last thing it does.
        (usdcIn, ftOut) = MintLib.expansion(otcOf, rentPerShare, currencies, poolManager, id, amount, recipient);

        VARQLib.collect(usdc, id, usdcIn, data); // the caller pays the USDC in its callback
        DataTypes.Currency storage c = currencies[id];
        IERC20(address(c.ft)).safeTransfer(recipient, ftOut);

        _syncTheta(id);
        _assertLocations(c);
    }

    /// @inheritdoc IVARQ
    function contraction(bytes32 id, int256 amount, address recipient, bytes calldata data)
        external
        inLock
        nonReentrant
        notTerminated(id)
        whenNotPaused(id)
        returns (uint256 ftIn, uint256 usdcOut)
    {
        (ftIn, usdcOut) = VARQLib.contraction(otcOf, rentPerShare, currencies, poolManager, id, amount, data);

        _bookFriction(_makeDeliverable(usdcOut)); // idle first, the venue for the shortfall
        usdc.safeTransfer(recipient, usdcOut);

        _syncTheta(id);

        // The buy-back and the exercise moved redemption tokens between the pool and the parked book.
        _assertLocations(currencies[id]);
    }

    /// @inheritdoc ICustodian
    function putFloat(uint256 amount) external nonReentrant onlyVault {
        aU += amount;
        usdc.safeTransferFrom(msg.sender, address(this), amount);
    }

    /// @inheritdoc ICustodian
    function drawFloat(uint256 amount) external nonReentrant onlyVault returns (uint256 delivered) {
        uint256 max = maxDraw();
        (uint256 residual,) = _impairmentResidual();
        uint256 tolerated = amount > max && residual <= AYC_ROUNDING_DUST && amount <= aU ? amount - max : 0;
        if (amount > max && tolerated == 0) revert DrawExceedsMax(amount, max);

        aU -= amount;
        // The vault can draw its reservation, including one unit of tolerated residue. A draw
        // can exceed the reservation, so release only what that reservation holds.
        uint256 release = amount < aResU ? amount : aResU;
        if (release != 0) aResU -= release;
        uint256 friction = _makeDeliverable(amount - tolerated);
        uint256 free = _freeFloat();
        uint256 absorbed = friction < free ? friction : free;
        aU -= absorbed;

        delivered = amount - tolerated - (friction - absorbed);
        emit ICustodian.FloatDrawn(amount, absorbed, delivered, release);
        usdc.safeTransfer(msg.sender, delivered);
    }

    /// @inheritdoc ICustodian
    function accrueManagerFee(uint256 amount) external nonReentrant onlyVault returns (uint256 booked) {
        // Bounded by the unreserved float: a manager fee must not take dollars already reserved for
        // redeemers whose shares have burned.
        uint256 free = unreservedFloat();
        booked = amount < free ? amount : free;
        aU -= booked;
        tU += booked;
        emit ICustodian.ManagerFeeAccrued(booked);
    }

    /// @inheritdoc IManagerFees
    function collectManagerFee(address to, uint256 amount) external nonReentrant onlyGovernance {
        if (to == address(0)) revert ZeroRecipient();
        if (amount > tU) revert FeeExceedsPurse(amount, tU);
        // The purse ranks behind the reservation: it waits while the float cannot cover it. An unreadable venue
        // reads at its mark, so the gas floor holds before the read that decides.
        uint256 reserved = aResU;
        if (reserved != 0) {
            AycLib.requireResidualGas(ayc);
            uint256 drawable = maxDraw();
            if (drawable < reserved) revert Errors.Core__ManagerFeeWaitsForReservation(drawable, reserved);
        }
        tU -= amount;
        uint256 friction = _makeDeliverable(amount);
        _bookFriction(friction);
        usdc.safeTransfer(to, amount);
        emit IManagerFees.ManagerFeeCollected(to, amount, friction);
    }

    /// @inheritdoc ICustodian
    function reserveFloat(uint256 ceiling) external nonReentrant onlyVault returns (uint256 reserved) {
        uint256 free = unreservedFloat();
        reserved = ceiling < free ? ceiling : free;
        if (reserved != 0) aResU += reserved;
    }

    /// @inheritdoc ICustodian
    function releaseFloat(uint256 amount) external nonReentrant onlyVault {
        if (amount > aResU) revert Errors.Vault__ReleaseExceedsReserve(amount, aResU);
        aResU -= amount;
        emit ICustodian.FloatReleased(amount);
    }

    /// @inheritdoc IAirlock
    function pushToHub(bytes32 id, uint256 amount) external notTerminated(id) onlyGovernance {
        aU = AirlockLib.pushToHub(_currency(id), aU, deployableFloat(), amount);
        _checkDesk(id, type(uint256).max, amount);
    }

    /// @inheritdoc IAirlock
    function pullFromHub(bytes32 id, uint256 amount) external notTerminated(id) onlyGovernance {
        aU = AirlockLib.pullFromHub(_currency(id), aU, amount);
    }

    /// @inheritdoc IDepth
    function addDepth(bytes32 id, uint256 usdcFromHub)
        external
        nonReentrant
        notTerminated(id)
        onlyKeeper
        returns (uint256 rPooled, uint256 fPooled)
    {
        DataTypes.Currency storage c = _currency(id);
        if (usdcFromHub > c.hU) revert PullExceedsHub(usdcFromHub, c.hU);
        uint256 parkedFBeforeDepth = c.zF;
        _checkDepthWindow();
        uint256 navBeforeDepth = WaterfallLib.navWad(currencies, currencyIds, aU, poolManager, true);
        depthNextAt = block.timestamp + DEPTH_COOLDOWN;
        // The street-price observe, the mint from the hub and the balanced push into the position.
        (rPooled, fPooled) = MintLib.addDepth(currencies, poolManager, id, usdcFromHub);

        // The push moved redemption tokens from the parked book into the pool, so recheck that every
        // one is accounted for, as expansion and contraction do.
        _assertLocations(c);
        _checkDepthNav(navBeforeDepth);
        _checkDesk(id, parkedFBeforeDepth, 0);
    }

    /// @inheritdoc IDepth
    function removeDepth(bytes32 id, uint256 rOut)
        external
        nonReentrant
        notTerminated(id)
        onlyKeeper
        returns (uint256 rExercised, uint256 usdcToHub)
    {
        _checkDepthWindow();
        uint256 navBeforeDepth = WaterfallLib.navWad(currencies, currencyIds, aU, poolManager, true);
        uint256 fullExitRBeforeDepth = AirlockLib.fullExitR(currencies, poolManager, id);
        depthNextAt = block.timestamp + DEPTH_COOLDOWN;
        (rExercised, usdcToHub) = AirlockLib.removeDepth(currencies, poolManager, id, rOut);
        _checkDepthNav(navBeforeDepth);
        _checkDesk(id, type(uint256).max, usdcToHub);
        uint256 fullExitRAfterDepth = AirlockLib.fullExitR(currencies, poolManager, id);
        uint256 minFullExitRAfterDepth =
            Math.mulDiv(fullExitRBeforeDepth, BPS - DEPTH_EXIT_CAP_BPS, BPS, Math.Rounding.Ceil);
        if (fullExitRAfterDepth < minFullExitRAfterDepth) {
            revert Errors.Core__ExitImpactTooHigh(fullExitRBeforeDepth, fullExitRAfterDepth);
        }
    }

    /// @dev The OTC capacity check after a call that may have moved the desk: parked fiat above zFBefore, or hubAdded
    /// dollars into the hub. One call site, so the three callers share the library call
    function _checkDesk(bytes32 id, uint256 zFBefore, uint256 hubAdded) internal view {
        OtcLib.checkMove(otcOf, currencies, id, zFBefore, hubAdded);
    }

    function _checkDepthWindow() internal view {
        if (block.timestamp < depthNextAt) revert Errors.Core__DepthCooldown(depthNextAt);
        if (vault.code.length != 0) {
            (uint16 entry, uint16 exit,,) = IVifiUSDC(vault).fees();
            uint256 total = uint256(entry) + exit;
            uint256 minimum = DEPTH_NAV_CAP_BPS * DEPTH_FEE_FLOOR_MULTIPLE;
            if (total < minimum) revert Errors.Core__DepthFeeFloor(total, minimum);
            if (IVifiUSDC(vault).eligibleUnstruckEpoch()) revert Errors.Core__DepthDuringEligibleEpoch();
        }
    }

    function _checkDepthNav(uint256 navBeforeDepth) internal view {
        uint256 navAfter = WaterfallLib.navWad(currencies, currencyIds, aU, poolManager, true);
        uint256 movement = navAfter > navBeforeDepth ? navAfter - navBeforeDepth : navBeforeDepth - navAfter;
        // The entry plus exit fee floor is larger than the most one depth call can move NAV,
        // so trading around a depth call loses money.
        uint256 cap = Math.mulDiv(navBeforeDepth, DEPTH_NAV_CAP_BPS, BPS);
        if (movement > cap) revert Errors.Core__DepthNavExceeded(movement, cap);
    }

    /// @inheritdoc IAirlock
    function deployHubToHeadroom(bytes32 id, uint256 d)
        external
        notTerminated(id)
        onlyAllocatorWithinCapOrCurator(id, d)
    {
        AirlockLib.deployHubToHeadroom(_currency(id), d);
    }

    /// @dev Charges d against the Allocator's rolling defend budget for id, and reverts past the cap. Only
    /// onlyAllocatorWithinCapOrCurator calls it, after a Curator has already returned, so a Curator's spend is
    /// never counted. The cap is read at spend time from the currency's escrow, fee books and hub, so it
    /// shrinks as they do
    function _chargeAllocatorDefendBudget(bytes32 id, DataTypes.Currency storage c, uint256 d) internal {
        uint256 spent = defendSpentOf[id];
        if (block.timestamp >= defendWindowStartOf[id] + i_defendWindow) {
            defendWindowStartOf[id] = block.timestamp;
            spent = 0;
        }

        uint256 cap = ((c.sU + c.qU + c.bU + c.hU) * i_defendCapBps) / BPS;
        if (spent + d > cap) revert DefendCapExceeded(d, spent, cap);
        defendSpentOf[id] = spent + d;
    }

    /// @inheritdoc IAirlock
    function convertExcessHeadroom(bytes32 id) external nonReentrant notTerminated(id) returns (uint256 e) {
        return AirlockLib.convertExcessHeadroom(_currency(id), rrMax);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        OTC routing                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IOTCDesk
    function setOtcPrices(bytes32 ccy, uint256 pFwd, uint256 pRev) external notTerminated(ccy) onlyGovernance {
        OtcLib.setPrices(otcOf, currencies, poolManager, ccy, pFwd, pRev);
    }

    /// @inheritdoc IDeprecated
    function setOtcPremiumLimit(bytes32, uint256) external pure {
        revert Errors.Core__DeprecatedSelector();
    }

    /// @inheritdoc IOTCDesk
    function setOtcFloors(bytes32 ccy, uint256 floorZF, uint256 floorZR) external notTerminated(ccy) onlyGovernance {
        OtcLib.setFloors(otcOf, currencies, ccy, floorZF, floorZR);
    }

    /// @inheritdoc IOTCDesk
    function otc(bytes32 ccy) public view returns (DataTypes.OtcState memory) {
        return otcOf[ccy];
    }

    /// @inheritdoc IOTCDesk
    function otcSnapshot(bytes32 ccy) external view returns (DataTypes.OtcSnapshot memory) {
        return OtcLib.snapshotOf(ccy);
    }

    /// @inheritdoc IDeprecated
    function deployIdle(uint256) external pure {
        revert Errors.AYC__DeprecatedSelector();
    }

    /// @inheritdoc IAYCRegistry
    function deployIdle(address venue, uint256 amount) external nonReentrant onlyGovernance {
        // The free float bears deposit rounding and the first-use buffer for a new valuation source.
        _bookDeployFriction(AycLib.deployIdle(ayc, aycMarked, usdc, venue, amount, floatBufferFloor()));
    }

    /// @inheritdoc IRegistry
    /// @dev The genesis itself runs in AirlockLib.registerCurrency, which returns the new float
    function registerCurrency(bytes32 id, DataTypes.Currency memory c, GenesisMath.Genesis memory g, uint256 thetaMin)
        external
        onlyFactory
    {
        // The inverse of _currency(id): re-registering would orphan the first entry's pools and list
        // id twice in currencyIds, which navL() would then double-count.
        if (address(currencies[id].ft) != address(0)) revert CurrencyExists(id);
        // The theta floor is kept outside the Currency struct, which every swap copies and none needs
        // it for. It must sit inside the configured bounds.
        if (thetaMin < i_thetaMinFloor || thetaMin > i_thetaMinCeiling) {
            revert ThetaMinOutOfRange(thetaMin, i_thetaMinFloor, i_thetaMinCeiling);
        }
        thetaMinOf[id] = thetaMin;
        // The genesis draw is bounded by custody (maxDraw(), which refuses while an unbooked loss
        // stands) and by cash reserved for fulfilled redemptions (deployableFloat()); the lower
        // applies. Open: whether to derive one ceiling from the other.
        uint256 custody = maxDraw();
        uint256 queued = deployableFloat();
        uint256 floatBefore = aU;
        aU = AirlockLib.registerCurrency(
            currencies, currencyIds, poolManager, id, c, g, address(usdc), aU, custody < queued ? custody : queued
        );
        emit IRegistry.CurrencyRegistered(id, address(c.ft), address(c.rt), thetaMin, floatBefore - aU);
    }

    /// @inheritdoc IRealizer
    function realizeForLoss() external nonReentrant onlyKeeper returns (uint256 realized, uint256 unmet) {
        return _raise();
    }

    /// @dev Pulls depth from the live currencies to cover the loss past the vault's books, writes their hubs
    /// down by what it raised, and terminates currencies when the loss passes their equity or has stood pending
    /// past the window. Shared by realizeForLoss and the mark's escalation so the two cannot drift. Body in
    /// TerminationLib.raise, which returns the float for this function to write back. What the raise left unplaced
    /// opens, keeps or ends the pending-loss record
    function _raise() internal returns (uint256 realized, uint256 unmet) {
        uint256 since = pendingLossSince;
        (realized, unmet, aU) = TerminationLib.raise(
            currencies, currencyIds, ayc, aycMarked, _coreContext(), since == 0 ? 0 : since + i_pendingLossWindow
        );
        // What the raise left unplaced opens the record, keeps it, or ends it. The claim gates' rounding allowance is
        // the dust that no mark places.
        if (unmet > PULL_ROUNDINGS_PER_CURRENCY * currencyIds.length) {
            if (since == 0) pendingLossSince = block.timestamp;
        } else if (since != 0) {
            pendingLossSince = 0;
        }
    }

    /// @dev What a mark or a write-down does with a loss the ledgers could not absorb: it escalates into the raise
    /// in the same transaction (a revert here would throw the absorption away and leave the loss unbooked). The
    /// mark books a loss only on a venue below its watermark, and a write-down sets the watermark, so a mark with no
    /// shortfall can leave a loss unbooked. Such a mark reads the books: no more than the
    /// allowance unplaced ends an open record, a loss past the vault claim goes to the raise so that the window can lapse
    /// from a mark, and a loss inside the claim is booked against the claim as the mark would have booked it.
    /// residual and vaultClaim are the books against the backing the mark itself read, so that this pass reads no
    /// venue
    function _escalate(uint256 shortfall, uint256 residual, uint256 vaultClaim) internal {
        if (shortfall != 0) {
            _raise();
            return;
        }
        if (residual > PULL_ROUNDINGS_PER_CURRENCY * currencyIds.length) {
            if (residual > vaultClaim) {
                _raise();
                return;
            }
            _bookFriction(residual);
        }
        if (pendingLossSince != 0) pendingLossSince = 0;
    }

    /// @inheritdoc ITerminator
    function declareTermination(bytes32 id)
        external
        nonReentrant
        notTerminated(id)
        onlyKeeper
        returns (uint256 vaultTake)
    {
        uint256 cosignedAt = cosignedAtOf[id];
        if (cosignedAt == 0) revert NotCosigned(id);
        if (block.timestamp - cosignedAt >= COSIGN_LAPSE) revert Errors.Core__CosignExpired(id);
        return _runTermination(id);
    }

    /// @inheritdoc ITerminator
    function claimFiat(bytes32 id, uint256 fiatAmount)
        external
        nonReentrant
        whenTerminated(id)
        whenNotPaused(id)
        returns (uint256 usdcOut)
    {
        usdcOut = TerminationLib.claimFiat(currencies, currencyIds, ayc, aycMarked, _coreContext(), id, fiatAmount);
        // The dollars may sit at the AYC venue, so top up from it as drawFloat does; the Vault bears
        // the friction.
        _bookFriction(_makeDeliverable(usdcOut));
        usdc.safeTransfer(msg.sender, usdcOut);
    }

    /// @inheritdoc IRent
    function claimRent(bytes32 id, address holder) external nonReentrant whenNotPaused(id) returns (uint256 usdcOut) {
        usdcOut = TerminationLib.claimRent(currencies, currencyIds, ayc, aycMarked, _coreContext(), id, holder);
        _bookFriction(_makeDeliverable(usdcOut));
        usdc.safeTransfer(holder, usdcOut);
    }

    /// @inheritdoc IGuarantor
    function addLiquidity(bytes32 id, address owner, uint256 ftAmount, uint256 fiatAmount, uint256 minShares)
        external
        nonReentrant
        onlyKeeper
        returns (uint256 shares)
    {
        shares = GuarantorLib.addLiquidity(currencies, id, owner, ftAmount, fiatAmount, minShares);
        // The first deposit a pool takes is the Issuer's seed; it fixes the genesis D the theta reads against.
        if (genesisDOf[id] == 0) TerminationLib.recordGenesisD(currencies, genesisDOf, id);
        _syncTheta(id);
    }

    /// @inheritdoc IGuarantor
    function requestRemoveLiquidity(bytes32 id, address owner, uint256 shares)
        external
        onlyKeeper
        returns (uint256 unlockAt)
    {
        return GuarantorLib.requestRemoveLiquidity(currencies, id, owner, shares);
    }

    /// @inheritdoc IGuarantor
    function removeLiquidity(bytes32 id, address owner, uint256 minFt, uint256 minFiat)
        external
        nonReentrant
        onlyKeeper
        returns (uint256 ftOut, uint256 fiatOut)
    {
        (ftOut, fiatOut) = GuarantorLib.removeLiquidity(currencies, id, owner, minFt, minFiat);
        _syncTheta(id);
    }

    /// @inheritdoc IGuarantor
    function claimBook(bytes32 id, address owner)
        external
        nonReentrant
        onlyKeeper
        returns (uint256 ftOut, uint256 fiatOut)
    {
        return GuarantorLib.claimBook(currencies, id, owner);
    }

    /// @inheritdoc IGuarantor
    function sweepssAMM(bytes32 id) external nonReentrant onlyKeeper returns (uint256 ftToZF, uint256 fiatToIssuer) {
        (ftToZF, fiatToIssuer) = GuarantorLib.sweep(currencies, id);
        _syncTheta(id);
        _assertLocations(currencies[id]);
    }

    /// @inheritdoc ITerminator
    function enforceTermination(bytes32 id)
        external
        nonReentrant
        notTerminated(id)
        whenNotPaused(id)
        onlyKeeper
        returns (DataTypes.ThetaOutcome outcome, uint256 vaultTake)
    {
        outcome = _syncTheta(id);
        if (outcome == DataTypes.ThetaOutcome.Closed) vaultTake = _runTermination(id);
    }

    /// @inheritdoc IThetaSync
    function syncTheta(bytes32 id) external {
        if (msg.sender != address(_currency(id).ssammKey.hooks)) revert NotAuthorized(msg.sender, msg.sig);
        _syncTheta(id);
    }

    /// @inheritdoc ITerminator
    /// @dev The breach clock is measured at the old floor before the write and at the new floor after it. The
    /// first measure changes nothing in any reachable state, since every write that moves the pool already syncs
    /// the clock; it is kept so the old floor is always read before it is replaced. A raise over a record that is
    /// still running down resumes the time saved on it, less the recovery already earned
    function setThetaMin(bytes32 id, uint256 thetaMin) external onlyGovernance notTerminated(id) {
        _currency(id); // existence check only; the floor lives in thetaMinOf
        if (thetaMin < i_thetaMinFloor || thetaMin > i_thetaMinCeiling) {
            revert ThetaMinOutOfRange(thetaMin, i_thetaMinFloor, i_thetaMinCeiling);
        }
        _syncTheta(id);
        uint256 oldFloor = thetaMinOf[id];
        thetaMinOf[id] = thetaMin;
        _syncTheta(id);
        emit ITerminator.ThetaMinSet(id, oldFloor, thetaMin);
    }

    /// @inheritdoc IRent
    /// @dev Writes the entry's alphaBps only. splitFee reads it at each fee, and no stored bucket is derived
    /// from it, so the fees booked before the call keep the split they were booked at
    function setAlphaBps(bytes32 ccy, uint256 alphaBps) external notTerminated(ccy) onlyGovernance {
        DataTypes.Currency storage c = _currency(ccy);
        if (alphaBps > MAX_ALPHA_BPS) revert Errors.Core__AlphaBpsAboveMax(alphaBps, MAX_ALPHA_BPS);
        uint256 oldAlphaBps = c.alphaBps;
        c.alphaBps = alphaBps;
        emit IRent.AlphaBpsSet(ccy, oldAlphaBps, alphaBps);
    }

    /// @notice Terminates id: marks the ledger, locks the rate, unwinds the vpAMM position, exercises the parked
    /// books and splits the escrow. The escrow keeps what circulating fiat tokens are owed at the locked rate,
    /// the rent book stays, and the vault's share goes to the float
    /// @dev declareTermination and enforceTermination run through here so the float the library returns is
    /// written back in one place; a dropped write-back would strand the vault's whole take. The loss the final mark
    /// leaves past the vault's claim is reported here once and left unbooked. The forced terminations inside _raise reach
    /// TerminationLib.runTermination directly, come back with _raise's float and report nothing of their own
    /// @param id The currency the calling path decided to close
    /// @return vaultTake The dollars the vault's share paid to the float, USDC 6 dp
    function _runTermination(bytes32 id) internal returns (uint256 vaultTake) {
        uint256 pastClaim;
        (vaultTake, aU, pastClaim) =
            TerminationLib.runTermination(currencies, currencyIds, ayc, aycMarked, _coreContext(), id);
        // One report for the door's mark, whatever the number of venues or currencies.
        if (pastClaim != 0) emit IRealizer.ShortfallUnbooked(pastClaim);
    }

    /// @dev Checks that every redemption token sits in the vpAMM position or the parked book, and that the core
    /// holds at least the parked fiat it books. Runs last in every operation that moves either
    function _assertLocations(DataTypes.Currency storage c) internal view {
        CoreLib.assertLocations(c);
    }

    /// @dev Books a payout's venue rounding against the Vault: the unreserved float first, then each live
    /// currency's hub, vault fee book and headroom in the mark's stage order. Reverts when those cannot cover it,
    /// since the reservation, the rent, the holders' claims and the purse never pay. drawFloat does not use it:
    /// it withholds the shortfall from its payout instead
    function _bookFriction(uint256 friction) internal {
        if (friction == 0) return;
        uint256 free = _freeFloat();
        uint256 fromFloat = friction < free ? friction : free;
        aU -= fromFloat;
        uint256 rest = friction - fromFloat;
        if (rest != 0 && WaterfallLib.absorbFriction(currencies, currencyIds, rest) != 0) {
            revert FrictionExceedsFloat(friction, free);
        }
    }

    /// @dev Books a deposit's venue rounding or its first-use buffer against the unreserved float alone. A
    /// deployment is optional, so it refuses rather than spend a currency's books. A buffer charge leaves its raw
    /// USDC as unbooked backing
    function _bookDeployFriction(uint256 friction) internal {
        if (friction == 0) return;
        uint256 free = _freeFloat();
        if (friction > free) revert FrictionExceedsFloat(friction, free);
        aU -= friction;
    }

    /// @dev The float that no reservation holds.
    function _freeFloat() internal view returns (uint256) {
        return aU > aResU ? aU - aResU : 0;
    }

    /// @dev Tops idle USDC up to amount from the listed AYC venues, pulling only the shortfall; a no-op when idle
    /// already covers it. Every USDC payer goes through it. A venue whose read or withdrawal fails is skipped,
    /// and if no venue can cover the payment it reverts VenueCannotPay
    /// @dev It reads the core's own USDC balance to route a payment, never to mark one: a donation only means
    /// less is pulled, and moves no ledger. Returns the venues' rounding, which the caller books as friction
    /// @dev The adapter must preserve its unmarked gain across a withdrawal: a collapsed gain ceiling would
    /// report the hidden yield as consumption and charge it as friction here
    function _makeDeliverable(uint256 amount) internal returns (uint256 friction) {
        if (usdc.balanceOf(address(this)) >= amount) return 0;
        return AycLib.fund(ayc, aycMarked, usdc, amount);
    }

    /// @inheritdoc ICustodian
    function maxDraw() public view returns (uint256) {
        uint256 float = aU;
        (uint256 residual,) = _impairmentResidual();
        return residual >= float ? 0 : float - residual;
    }

    /// @inheritdoc ICustodian
    function vaultLiquidity()
        external
        view
        nonReentrantView
        returns (uint256 reserved, uint256 backing, bool lossMarked)
    {
        reserved = aResU;
        (uint256 residual,) = _impairmentResidual();
        uint256 pricedResidual = residual > AYC_ROUNDING_DUST ? residual : 0;
        uint256 payableFloat = pricedResidual >= aU ? 0 : aU - pricedResidual;
        backing = payableFloat < reserved ? payableFloat : reserved;
        lossMarked = residual <= AYC_ROUNDING_DUST;
    }

    /// @notice The float a consumer other than the vault may take: maxDraw() less the reservation, floored at
    /// zero, USDC 6 dp
    /// @dev maxDraw() is vifiUSDC's own ceiling and includes the reservation, which exists for it. Manager fees,
    /// new reservations and deployableFloat are bounded here instead. A venue deposit is bounded by the idle
    /// USDC floor, not by this. ViFiLens.unreservedFloat is the public read
    function unreservedFloat() internal view returns (uint256) {
        uint256 payableFloat = maxDraw();
        return payableFloat > aResU ? payableFloat - aResU : 0;
    }

    /// @notice The buffer floor, USDC 6 dp, 1% of navL(). A venue deposit must leave at least this much idle
    /// USDC, and a push to a hub must leave at least this much unreserved float
    /// @dev Reads navL(), which marks every vpAMM at its live price, so a swap moves this floor.
    /// ViFiLens.floatBufferFloor is the public read
    function floatBufferFloor() internal view returns (uint256) {
        return navL() / BUFFER_FLOOR_DIVISOR;
    }

    /// @inheritdoc ICustodian
    function deployableFloat() public view returns (uint256) {
        uint256 free = unreservedFloat();
        uint256 floor_ = floatBufferFloor();
        return free > floor_ ? free - floor_ : 0;
    }

    /// @dev Returns the unbooked loss and the vault claim that stands in front of it, USDC 6 dp. residual is how
    /// far the float, the manager fees and every currency's escrow, terminated ones included, exceed idle USDC
    /// plus the AYC position's realizable value, floored at zero. vaultClaim is what the vault's own books
    /// absorb first: the unreserved float and each live currency's hub, fee book and headroom
    function _impairmentResidual() internal view returns (uint256 residual, uint256 vaultClaim) {
        uint256 reserved = aResU;
        uint256 lossAbsorbingFloat = aU - reserved;
        uint256 protectedClaims = tU + reserved;
        return WaterfallLib.impairmentResidual(
            currencies, currencyIds, lossAbsorbingFloat, protectedClaims, usdc, ayc, aycMarked
        );
    }

    /// @dev The immutables and float books TerminationLib reads, by value: a delegatecalled library cannot read
    /// the core's immutables, and the float is not a storage pointer
    function _coreContext() internal view returns (DataTypes.CoreContext memory) {
        return DataTypes.CoreContext({poolManager: poolManager, usdc: usdc, aU: aU, aResU: aResU, tU: tU});
    }

    /// @dev The ledger half of the mark, shared by markYield and termination's final mark. Only the unreserved
    /// float absorbs a loss; the reservation, owed to vifiUSDC shares already burned, is never written down
    /// here. A loss the ledgers cannot absorb comes back as shortfall
    function _markLedger() internal returns (uint256 y, uint256 shortfall, uint256 backing) {
        uint256 reserved = aResU;
        uint256 lossAbsorbingFloat = aU - reserved;
        uint256 protectedClaims = tU + reserved;
        uint256 free;
        (y, free, shortfall, backing) =
            WaterfallLib.markYield(currencies, currencyIds, aycMarked, lossAbsorbingFloat, protectedClaims, usdc, ayc);
        aU = free + reserved;
    }

    /// @dev The pro-rata share of the loss past the vault claim asked of a currency with the given liquid
    /// capacity, USDC 6 dp. realizeForLoss computes the same split inline, so it sweeps the registry once
    /// rather than once per currency
    function _realizationShare(uint256 capacity) internal view returns (uint256) {
        (uint256 need, uint256 total,) = _realizationNeed();
        return Math.mulDiv(need, capacity, total);
    }

    /// @dev Returns the loss past the vault claim (need), the live currencies' total liquid capacity it is split
    /// by (total), and the gross residual, USDC 6 dp. Reverts ForcedRealizationNotRequired while the vault
    /// claim still covers the loss, and NoLiquidCapacity when no live currency has depth left
    /// @dev need is not capped at total, so when the registry cannot cover the loss every share reads above its
    /// capacity; realizeForLoss stops at the loss through its own per-currency cap
    function _realizationNeed() internal view returns (uint256 need, uint256 total, uint256 residual) {
        uint256 vaultClaim;
        (residual, vaultClaim) = _impairmentResidual();
        if (residual <= vaultClaim) revert ForcedRealizationNotRequired(residual, vaultClaim);

        need = residual - vaultClaim;
        total = liquidCapacityTotal();
        if (total == 0) revert NoLiquidCapacity(need);
    }

    /// @dev The per-currency stages of the vault claim, in the order they absorb a loss. The Guarantors' rent book
    /// is not one of them, since the Guarantors stand behind the vault. One enum, so the split in proportion to
    /// escrow is written once for all three
    enum VaultStage {
        HubUsd, // the hub, hU
        AlphaFees, // the vault's fee book, qU
        Purse // the headroom, taken from sU since headroom is derived
    }

    /// @inheritdoc IRealizer
    function markYield() external nonReentrant onlyKeeper returns (uint256 y) {
        uint256 shortfall;
        uint256 backing;
        (y, shortfall, backing) = _markLedger();
        uint256 reserved = aResU;
        (uint256 residual, uint256 vaultClaim) =
            WaterfallLib.residualAgainst(currencies, currencyIds, aU - reserved, tU + reserved, backing);
        // The loss standing past the claim after the mark, whatever its source, so every raise that follows is
        // reported first. The per-venue shortfall is not summed into it: each venue's loss is capped by the whole gap
        // between books and backing, so a sum counts what an earlier venue left unplaced again.
        if (residual > vaultClaim) emit IRealizer.ShortfallUnbooked(residual - vaultClaim);
        _escalate(shortfall, residual, vaultClaim);
    }

    /// @inheritdoc IRent
    function rentIndex(bytes32 id) external view returns (uint256) {
        return rentPerShare[id];
    }

    /// @inheritdoc ITerminator
    function theta(bytes32 id) public view returns (uint256) {
        return TerminationLib.theta(currencies, genesisDOf, id);
    }

    /// @inheritdoc ITerminator
    function thetaBreachedAtOf(bytes32 id) external view returns (uint256) {
        return thetaClockOf[id].breachedAt;
    }

    /// @inheritdoc ITerminator
    function terminationPending() external view returns (bool pending) {
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            bytes32 id = currencyIds[i];
            if (currencies[id].terminated) continue;
            uint256 cosignedAt = cosignedAtOf[id];
            if (cosignedAt != 0 && block.timestamp - cosignedAt < COSIGN_LAPSE) return true;
            if (theta(id) < thetaMinOf[id]) return true;
            if (
                ThetaClockLib.breachTime(thetaClockOf[id], block.timestamp, pausedUntilOf[id], pausedUntil)
                        * PENDING_GRACE_DIVISOR >= i_graceWindow
            ) return true;
        }
    }

    /// @inheritdoc IAYCRegistry
    /// @dev One view returns all three values to save core bytecode
    function aycStatus() external view returns (uint256 total, address[] memory unreadable, uint256 frozenHeld) {
        return AycLib.status(ayc, aycMarked);
    }

    /// @inheritdoc IAYCRegistry
    function admissionParams(address venue) external view returns (DataTypes.AdmissionParams memory) {
        return ayc.params[venue];
    }

    /// @inheritdoc IAYCRegistry
    function gainCeilingBps(address venue) external view returns (uint256) {
        return ayc.params[venue].maxGainBps;
    }

    /// @inheritdoc IAYCRegistry
    function silentSince(address venue) external view returns (uint256) {
        return ayc.silentSince[venue];
    }

    /// @inheritdoc IAYCRegistry
    function adapterCount() external view returns (uint256) {
        return ayc.venues.length;
    }

    /// @inheritdoc IAYCRegistry
    function adapters(uint256 index) external view returns (address) {
        return ayc.venues[index];
    }

    /// @inheritdoc IAYCRegistry
    function pendingGain() external view returns (uint256) {
        return ayc.pendingGain;
    }

    /// @inheritdoc IDepth
    function navLP(bytes32 id) external view returns (uint256) {
        return WaterfallLib.navLP(currencies, poolManager, id);
    }

    /// @dev The spot NAV in WAD: the float, plus each live currency's vpAMM position, both parked books, hub,
    /// vault fee book and headroom. A terminated currency adds nothing, since its value went to the float at
    /// termination. The Guarantors' rent book, circulating fiat and the ssAMM book are not the vault's and stay
    /// out. Loops over the whole registry, which has no cap
    function _navWad() internal view returns (uint256) {
        return WaterfallLib.navWad(currencies, currencyIds, aU, poolManager, false);
    }

    /// @inheritdoc ICustodian
    function navL() public view returns (uint256) {
        return _navWad() / USDC_TO_WAD;
    }

    /// @inheritdoc IDepth
    function depthNavCapBps() external pure returns (uint256 cap) {
        return DEPTH_NAV_CAP_BPS;
    }

    /// @inheritdoc ICustodian
    function nav() external view nonReentrantView returns (uint256) {
        return WaterfallLib.navWad(currencies, currencyIds, aU, poolManager, true);
    }

    /// @inheritdoc IDepth
    function residualDepth(bytes32 id) external view returns (uint256) {
        return AirlockLib.residualDepth(currencies, poolManager, id);
    }

    /// @inheritdoc IDepth
    function liquidCapacity(bytes32 id) public view returns (uint256) {
        return AirlockLib.liquidCapacity(currencies, poolManager, id);
    }

    /// @inheritdoc IDepth
    function liquidCapacityTotal() public view returns (uint256 total) {
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            total += liquidCapacity(currencyIds[i]);
        }
    }

    /// @inheritdoc IRealizer
    function realizationShare(bytes32 id) public view returns (uint256) {
        return _realizationShare(liquidCapacity(id));
    }

    /// @dev Returns id's registry entry, and reverts UnknownCurrency for an id never registered. Body in
    /// CoreLib.currency, shared with the libraries
    function _currency(bytes32 id) internal view returns (DataTypes.Currency storage c) {
        return CoreLib.currency(currencies, id);
    }

    /// @inheritdoc IRegistry
    function currency(bytes32 id) external view returns (DataTypes.Currency memory) {
        return _currency(id);
    }

    /// @inheritdoc ICircuitBreaker
    function pauseMax() external view returns (uint256) {
        return i_pauseMax;
    }

    /// @inheritdoc IRealizer
    function pendingLossWindow() external view returns (uint256) {
        return i_pendingLossWindow;
    }

    /// @inheritdoc IAirlock
    function defendCapBps() external view returns (uint256) {
        return i_defendCapBps;
    }

    /// @inheritdoc IAirlock
    function defendWindow() external view returns (uint256) {
        return i_defendWindow;
    }
}
