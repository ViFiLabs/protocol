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
import {IRent} from "src/interfaces/core/IRent.sol";
import {IVARQ} from "src/interfaces/core/IVARQ.sol";
import {IOTCDesk} from "src/interfaces/core/IOTCDesk.sol";
import {ICircuitBreaker} from "src/interfaces/core/ICircuitBreaker.sol";
import {ITerminator} from "src/interfaces/core/ITerminator.sol";
import {IRealizer} from "src/interfaces/core/IRealizer.sol";
import {AirlockLib} from "src/lib/AirlockLib.sol";
import {CoreLib} from "src/lib/CoreLib.sol";
import {GuarantorLib} from "src/lib/GuarantorLib.sol";
import {OtcLib} from "src/lib/OtcLib.sol";
import {TerminationLib} from "src/lib/TerminationLib.sol";
import {ThetaClockLib} from "src/lib/ThetaClockLib.sol";
import {VARQLib} from "src/lib/VARQLib.sol";
import {AycLib} from "src/lib/AycLib.sol";
import {AYC_ROUNDING_UNIT} from "src/interfaces/IBaseAYCAdapter.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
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

/// @notice The ViFi core ledger: mints each currency's fiat and redemption tokens against an oracle rate,
/// holds the escrow that backs them and the vault's float, and custodies the core's pool positions
/// @dev Minting runs through expansion (_mint) and burning through contraction (CoreLib.burn)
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

    uint256 internal constant Q96 = 1 << 96;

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

    /// @notice The range each currency's own theta floor must sit inside, WAD
    /// @dev The floor itself is set per currency, because theta depends on a currency's scale
    uint256 internal immutable i_thetaMinFloor;
    uint256 internal immutable i_thetaMinCeiling;

    /// @notice How long a theta breach may stand before enforceTermination terminates, seconds, not counting
    /// paused time. One value for every currency
    uint256 internal immutable i_graceWindow;

    /// @notice The range the grace window must sit inside, seconds
    uint256 internal immutable i_graceWindowFloor;
    uint256 internal immutable i_graceWindowCeiling;

    /// @notice The compiled ceiling on the configured pause maximum
    /// @dev Compiled rather than configured: the Guardian acts with no delay, so this is what bounds how long
    /// a compromised Guardian can hold the protocol shut
    uint256 internal constant MAX_PAUSE_DURATION = 7 days;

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
    /// @dev Zero only for an unregistered id: registration refuses a floor outside its positive bounds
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
    /// and whenNotPaused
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
    /// @dev It gates external functions only. _mint, _mintLegs, _deployToHeadroom and CoreLib.burn carry no
    /// check, because termination calls them itself, so any new external caller of them must take this
    /// modifier. Without it, pushToHub would succeed and strand float in a closed currency's hub. An unknown id
    /// passes here and reverts UnknownCurrency in the body
    modifier notTerminated(bytes32 id) {
        _notTerminated(id);
        _;
    }

    /// @notice Admits only a terminated currency: its claims settle at the rate locked at termination
    /// @dev No pause gate: a pause stops the protocol's own movement of dollars, not a holder's settled claim.
    /// Resolves the entry first, so an unknown id reverts UnknownCurrency
    modifier whenTerminated(bytes32 id) {
        if (!_currency(id).terminated) revert NotTerminated(id);
        _;
    }

    /// @notice Refuses a function while the protocol or this currency is paused
    /// @dev Runs after notTerminated and before the caller gate. markYield, realizeForLoss, convertExcessHeadroom
    /// and declareTermination carry no pause gate, so a pause cannot stop a wind-down. Holders' token transfers
    /// are never paused
    modifier whenNotPaused(bytes32 id) {
        _whenNotPaused(id);
        _;
    }

    /// @notice Refuses a function while the whole protocol is paused, for functions that name no currency
    /// @dev A separate modifier rather than whenNotPaused(bytes32(0)), which would spend a cold read on an
    /// always-empty slot
    modifier whenNotPausedGlobally() {
        _whenNotPausedGlobally();
        _;
    }

    /// @dev Checks the protocol-wide pause first, then the currency's
    function _whenNotPaused(bytes32 id) internal view {
        _whenNotPausedGlobally();
        uint256 until = pausedUntilOf[id];
        if (block.timestamp < until) revert CurrencyPaused(id, until);
    }

    /// @dev Exclusive at the deadline: pausedUntil is the first live instant, so pause(..., 0) releases at once
    function _whenNotPausedGlobally() internal view {
        uint256 until = pausedUntil;
        if (block.timestamp < until) revert ProtocolPaused(until);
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
        rrMax = rrMax_;
        ayc.ramp = _ramp;
    }

    /// @dev Brings id's theta breach clock up to now. Called at the end of every write that can move theta
    function _syncTheta(bytes32 id) internal returns (DataTypes.ThetaOutcome) {
        return
            TerminationLib.syncTheta(
                currencies, thetaClockOf, thetaMinOf, pausedUntilOf, poolManager, id, i_graceWindow
            );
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
    function stepAdapterCap(address venue, uint256 newCap) external onlyGovernance {
        AycLib.stepAdapterCap(ayc, aycMarked, venue, newCap);
    }

    /// @inheritdoc IAYCRegistry
    function raiseAdapterGasCaps(address venue, uint256 readGas, uint256 writeGas) external onlyGovernance {
        AycLib.raiseAdapterGasCaps(ayc, venue, readGas, writeGas);
    }

    /// @inheritdoc IAYCRegistry
    function delistAdapter(address venue) external onlyGovernance {
        AycLib.delistAdapter(ayc, aycMarked, venue);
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
        if (amount == 0) revert ZeroAmount();
        DataTypes.Currency storage c = _currency(id);

        (uint256 filled, uint256 otcFt, uint256 rest) = _forward(id, amount);
        usdcIn = filled + rest;
        if (rest > 0) {
            (uint256 mintedF, uint256 mintedR,) = _mint(id, rest); // what OTC did not fill is minted
            uint256 swapF = VARQLib.swapRForF(poolManager, c, mintedR);
            c.zR -= mintedR; // the minted redemption tokens leave the parked book for the pool
            c.zF += swapF; // the fiat tokens the pool swapped back
            ftOut = mintedF + swapF;
            c.zF -= ftOut; // paid out below
        }
        ftOut += otcFt;
        if (amount > 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , the branch is positive, so the cast is exact
            uint256 want = uint256(amount);
            if (ftOut < want) revert VARQLib.ExactOutShortfall(ftOut, want);
            c.zF += ftOut - want; // the rounding surplus stays parked
            ftOut = want;
        }

        if (rest > 0) emit IVARQ.Expansion(id, recipient, rest, ftOut - otcFt);

        VARQLib.collect(usdc, id, usdcIn, data); // the caller pays the USDC in its callback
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
    function putFloat(uint256 amount) external nonReentrant onlyVault whenNotPausedGlobally {
        aU += amount;
        usdc.safeTransferFrom(msg.sender, address(this), amount);
    }

    /// @inheritdoc ICustodian
    function drawFloat(uint256 amount)
        external
        nonReentrant
        onlyVault
        whenNotPausedGlobally
        returns (uint256 delivered)
    {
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
    }

    /// @inheritdoc IManagerFees
    function collectManagerFee(address to, uint256 amount) external nonReentrant onlyGovernance whenNotPausedGlobally {
        if (to == address(0)) revert ZeroRecipient();
        if (amount > tU) revert FeeExceedsPurse(amount, tU);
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
    }

    /// @inheritdoc IAirlock
    function pushToHub(bytes32 id, uint256 amount) external notTerminated(id) whenNotPaused(id) onlyGovernance {
        aU = AirlockLib.pushToHub(_currency(id), aU, deployableFloat(), amount);
    }

    /// @inheritdoc IAirlock
    function pullFromHub(bytes32 id, uint256 amount) external notTerminated(id) whenNotPaused(id) onlyGovernance {
        aU = AirlockLib.pullFromHub(_currency(id), aU, amount);
    }

    /// @inheritdoc IDepth
    function addDepth(bytes32 id, uint256 usdcFromHub)
        external
        nonReentrant
        notTerminated(id)
        whenNotPaused(id)
        onlyKeeper
        returns (uint256 rPooled, uint256 fPooled)
    {
        DataTypes.Currency storage c = _currency(id);
        if (usdcFromHub > c.hU) revert PullExceedsHub(usdcFromHub, c.hU);
        _checkDepthWindow();
        uint256 navBeforeDepth = WaterfallLib.navWad(currencies, currencyIds, aU, poolManager, true);
        depthNextAt = block.timestamp + DEPTH_COOLDOWN;
        OtcLib.observe(poolManager, currencies, id); // the mint below can move the street price

        // === LEG 1: mint to the parked books. The hub pays; the escrow and both parked books grow.
        c.hU -= usdcFromHub;
        (uint256 mintedF, uint256 mintedR) = _mintLegs(c, id, usdcFromHub);

        // === LEG 2: the balanced push. It moves tokens the core already holds from the parked books
        // into the position at the pool's own price, so supply and the pool price do not change.
        (rPooled, fPooled) = AirlockLib.pushvpAMM(poolManager, c, mintedR, mintedF);
        c.zR -= rPooled;
        c.zF -= fPooled;

        // The push moved redemption tokens from the parked book into the pool, so recheck that every
        // one is accounted for, as expansion and contraction do.
        _assertLocations(c);
        _checkDepthNav(navBeforeDepth);
    }

    /// @inheritdoc IDepth
    function removeDepth(bytes32 id, uint256 rOut)
        external
        nonReentrant
        notTerminated(id)
        whenNotPaused(id)
        onlyKeeper
        returns (uint256 rExercised, uint256 usdcToHub)
    {
        _checkDepthWindow();
        uint256 navBeforeDepth = WaterfallLib.navWad(currencies, currencyIds, aU, poolManager, true);
        uint256 fullExitRBeforeDepth = CoreLib.fullExitR(currencies, poolManager, id);
        depthNextAt = block.timestamp + DEPTH_COOLDOWN;
        (rExercised, usdcToHub) = AirlockLib.removeDepth(currencies, poolManager, id, rOut);
        _checkDepthNav(navBeforeDepth);
        uint256 fullExitRAfterDepth = CoreLib.fullExitR(currencies, poolManager, id);
        uint256 minFullExitRAfterDepth =
            Math.mulDiv(fullExitRBeforeDepth, BPS - DEPTH_EXIT_CAP_BPS, BPS, Math.Rounding.Ceil);
        if (fullExitRAfterDepth < minFullExitRAfterDepth) {
            revert Errors.Core__ExitImpactTooHigh(fullExitRBeforeDepth, fullExitRAfterDepth);
        }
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
        whenNotPaused(id)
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
    function deployIdle(address venue, uint256 amount) external nonReentrant whenNotPausedGlobally onlyGovernance {
        // The free float bears deposit rounding and the first-use buffer for a new valuation source.
        _bookFriction(AycLib.deployIdle(ayc, aycMarked, usdc, venue, amount, floatBufferFloor()));
    }

    /// @inheritdoc IRegistry
    function registerCurrency(bytes32 id, DataTypes.Currency memory c, GenesisMath.Genesis memory g, uint256 thetaMin)
        external
        onlyFactory
        whenNotPausedGlobally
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
        // The tokens, the vpAMM key and its token order arrive separately and money moves against all
        // of them, so checkKeys checks them against each other. The ssAMM and VARQ hooks each bind
        // their own key, the vpAMM hook is the one the factory names, and the VARQ pool charges no fee.
        AirlockLib.checkKeys(id, c, address(usdc));
        // The pooled redemption tokens are WAD and the float is USDC 6 dp; the division rounds down
        // and the core keeps the remainder.
        uint256 draw = g.xR / USDC_TO_WAD;
        // The genesis buffer leg, booked to hU below.
        uint256 hub = g.cU / USDC_TO_WAD;
        // Checked as one claim on the float, not two: a genesis that could fund the mint but not
        // the buffer is refused outright rather than half-executed.
        {
            uint256 committed = draw + hub - GenesisMath.issuerUsdc(c.provision);
            // Bounded by custody (maxDraw(), which refuses while an unbooked loss stands) and by
            // cash reserved for fulfilled redemptions (deployableFloat()); the lower applies.
            // Open: whether to derive one ceiling from the other.
            uint256 custody = maxDraw();
            uint256 queued = deployableFloat();
            uint256 max = custody < queued ? custody : queued;
            if (committed > max) revert DrawExceedsMax(committed, max);

            aU -= committed;
        }

        c.ft.mint(address(this), g.f0);
        c.rt.mint(address(this), g.xR);
        (uint128 liq, uint256 paid0, uint256 paid1) =
            AirlockLib.mintvpAMM(poolManager, c.vpammKey, c.ftIsCurrency0, g.yF, g.xR);
        // Defense in depth: v4 already rejects a zero liquidity delta on a fresh pool, but a genesis
        // must never debit the float and deploy nothing.
        if (liq == 0) revert NoLiquidityMinted(id);

        // Published in one store, after the mint, so nothing reached during the mint sees a
        // half-built entry. The ledger fields are overwritten so they stay the core's to write;
        // zR and zF are minted less pooled, never a balance read. Open: a re-entrant
        // registerCurrency at the same id passes CurrencyExists; only the factory reaches it.
        (uint256 ftPooled, uint256 rtPooled) = c.ftIsCurrency0 ? (paid0, paid1) : (paid1, paid0);
        c.sU = draw;
        c.xR = rtPooled; // the redemption tokens the pool actually took
        c.zR = g.xR - rtPooled;
        c.zF = g.f0 - ftPooled - g.wF;
        c.hU = hub;
        // Genesis charges no fee, so both fee books start at zero. Zeroed rather than trusted: a
        // nonzero value would credit fee income nobody paid and count it into navL().
        c.qU = 0;
        c.bU = 0;
        // Likewise the termination fields, which only termination may write: an entry must not
        // arrive already closed or with a locked rate.
        c.terminated = false;
        c.lockedD = 0;
        currencies[id] = c;
        currencyIds.push(id);

        // Moves the genesis buffer from the hub into headroom, by the same path a live deploy takes.
        _deployToHeadroom(currencies[id], hub);

        // Genesis is the first writer of zR and zF, so the location checks hold from the first
        // state the currency publishes.
        _assertLocations(currencies[id]);
    }

    /// @inheritdoc IRealizer
    function realizeForLoss() external nonReentrant onlyKeeper returns (uint256 realized, uint256 unmet) {
        return _raise();
    }

    /// @dev Pulls depth from the live currencies to cover the loss past the vault's books, writes their hubs
    /// down by what it raised, and terminates currencies only when the loss passes their equity. Shared by
    /// realizeForLoss and the mark's escalation so the two cannot drift. It lives here rather than in
    /// WaterfallLib so the library reports a shortfall and never calls back into the core
    function _raise() internal returns (uint256 realized, uint256 unmet) {
        // Unlike _realizationNeed, zero liquid capacity does not revert here: the loss stays pending, or
        // the forced termination below closes a currency once the loss passes the equity.
        (uint256 residual, uint256 vaultClaim) = _impairmentResidual();
        if (residual <= vaultClaim) revert ForcedRealizationNotRequired(residual, vaultClaim);
        uint256 need = residual - vaultClaim;
        uint256 total = liquidCapacityTotal();
        // The close decision is taken before the pulls, which thin the pools and lower the exit value of the
        // circulating fiat: a currency closes only when the loss passes the unreserved float plus the live
        // currencies' exit-value equity. While the oracle rate equals the protocol rate, a VARQ trade moves that
        // sum by the fee it pays and nothing else; with the two apart, the first expansion moves it by more
        bool closeDue = residual > _freeFloat() + WaterfallLib.exitEquity(currencies, currencyIds, poolManager);

        uint256 n = currencyIds.length;
        uint256 remaining = need;
        // Pass 0 asks each currency for its pro-rata share, capped at its capacity; pass 1 sweeps
        // what the caps and floors left behind, in registration order. total == 0 skips both: there
        // is nothing to apportion, and pass 0 would divide by zero.
        for (uint256 pass = 0; pass < 2 && total != 0; pass++) {
            for (uint256 i = 0; i < n && remaining > 0; i++) {
                bytes32 id = currencyIds[i];
                uint256 capacity = liquidCapacity(id);
                // The same split realizationShare reports.
                uint256 want = pass == 0 ? Math.mulDiv(need, capacity, total) : remaining;
                if (want > capacity) want = capacity;
                if (want > remaining) want = remaining;
                if (want == 0) continue;

                // liquidCapacity is in USDC 6 dp at par, so scaling by USDC_TO_WAD gives redemption
                // tokens. A terminated currency has zero capacity, so it never gets here.
                (, uint256 raised) = AirlockLib.removeDepth(currencies, poolManager, id, want * USDC_TO_WAD);
                remaining -= raised;
            }
        }

        realized = need - remaining;
        // Write the hubs down by what was raised, spread over the live currencies in proportion to
        // their escrow. The pulls above only moved dollars into the hubs.
        WaterfallLib.absorbStage(currencies, currencyIds, realized, VaultStage.HubUsd);
        // Lower the marks of the venues still carrying losses.
        AycLib.lowerWatermarksForRaise(ayc, aycMarked, realized);
        // What the passes could not place, need - realized.
        unmet = remaining;

        emit IRealizer.Realized(residual, realized, unmet);

        // Close what the equity cannot cover; a loss it covers but the pool could not raise stays pending. After
        // the write-down, so the passes above are not disturbed
        if (closeDue) {
            for (uint256 i = 0; i < n; i++) {
                _forceTermination(currencyIds[i]);
            }
        }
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
        returns (uint256 usdcOut)
    {
        usdcOut = TerminationLib.claimFiat(currencies, id, fiatAmount);
        // The dollars may sit at the AYC venue, so top up from it as drawFloat does; the float bears
        // the friction.
        _bookFriction(_makeDeliverable(usdcOut));
        usdc.safeTransfer(msg.sender, usdcOut);
    }

    /// @inheritdoc IRent
    function claimRent(bytes32 id, address holder) external nonReentrant whenNotPaused(id) returns (uint256 usdcOut) {
        usdcOut = TerminationLib.claimRent(currencies, id, holder);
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

    /// @dev Terminates id while a loss past the vault's books is still open. _raise calls it for every currency,
    /// in registry order, only when the loss passed the equity
    /// @dev Skips rather than reverts, since one revert would unwind the raise for every currency. It reads
    /// _impairmentResidual, not _realizationNeed, whose reverts fire in exactly the states this runs in
    function _forceTermination(bytes32 id) internal {
        if (currencies[id].terminated) return;

        (uint256 residual, uint256 vaultClaim) = _impairmentResidual();
        if (residual <= vaultClaim) return;

        _runTermination(id);
    }

    /// @notice Terminates id: marks the ledger, locks the rate, unwinds the vpAMM position, exercises the parked
    /// books and splits the escrow. The escrow keeps what circulating fiat tokens are owed at the locked rate,
    /// the rent book stays, and the vault's share goes to the float
    /// @dev Every termination path runs through here so the float the library returns is written back in one
    /// place; a dropped write-back would strand the vault's whole take
    /// @param id The currency the calling path decided to close
    /// @return vaultTake The dollars the vault's share paid to the float, USDC 6 dp
    function _runTermination(bytes32 id) internal returns (uint256 vaultTake) {
        // Final mark before closing. The unabsorbed shortfall is dropped on purpose: escalating
        // here would re-enter the raise that may be closing this currency. It stays readable as
        // maxDraw() < aU.
        _markLedger();
        DataTypes.Currency storage c = _currency(id);
        (vaultTake, aU) = TerminationLib.terminate(poolManager, c, id, aU, CoreLib.pR(c) + CoreLib.rho(poolManager, c));
    }

    /// @dev The user-funded mint behind expansion: takes the fee off usdcIn, books the two fee shares, and mints
    /// the net into id's parked books through _mintLegs
    /// @dev The fee is charged here and not in _mintLegs, which addDepth shares and which charges none. It is on
    /// the gross input and rounds in the protocol's favour; the escrow and the two fee books sum to usdcIn
    /// exactly. It moves no USDC: expansion collects it afterwards through the caller's callback
    function _mint(bytes32 id, uint256 usdcIn)
        internal
        returns (uint256 ftOut, uint256 rtOut, DataTypes.Currency storage c)
    {
        c = _currency(id);
        uint256 fee = Math.mulDiv(usdcIn, c.gamma, 1e18, Math.Rounding.Ceil); // on the gross input, rounded up
        (uint256 alphaShare, uint256 betaShare, uint256 liveShares) = _splitFee(c, fee);

        c.qU += alphaShare; // the vault's share
        c.bU += betaShare; // the Guarantors' share
        _accrueRent(id, betaShare, liveShares); // the same dollars, per live Guarantor share

        (ftOut, rtOut) = _mintLegs(c, id, usdcIn - fee); // only the net input mints
    }

    /// @dev VARQLib.forward in a stack frame of its own: expansion runs out of stack without it in the
    /// unoptimized build forge coverage compiles
    function _forward(bytes32 id, int256 amountSpecified)
        private
        returns (uint256 filled, uint256 otcFt, uint256 rest)
    {
        return VARQLib.forward(otcOf, rentPerShare, currencies, poolManager, id, amountSpecified);
    }

    /// @dev Splits a fee, USDC 6 dp, between the vault's fee book and the Guarantors' rent book. The two shares
    /// sum to fee exactly. With no live Guarantor share the whole fee goes to the vault, so no rent accrues
    /// to nobody. The hook it reads is the one registration verified for this pool
    function _splitFee(DataTypes.Currency storage c, uint256 fee)
        internal
        view
        returns (uint256 alphaShare, uint256 betaShare, uint256 liveShares)
    {
        return CoreLib.splitFee(c, fee);
    }

    /// @dev Turns the Guarantors' share of a fee into rent per live share, in WAD dollars, so each Guarantor
    /// earns only for the time it held its shares. It must run on every fee: catching up at claim time would
    /// pay rent earned before a share change to the shares after it. liveShares is never zero here, because
    /// with no live share the whole fee goes to the vault
    function _accrueRent(bytes32 id, uint256 betaShare, uint256 liveShares) internal {
        CoreLib.accrueRent(rentPerShare, id, betaShare, liveShares);
    }

    /// @dev Mints a VARQ pair into id's parked books against usdcIn of new escrow, with no funding attached:
    /// expansion pays it from the caller and addDepth from the hub. The fiat leg is usdcIn at the oracle rate
    /// at every lambda. The redemption leg rounds down and resumes at par once the crossing or headroom
    /// limit binds. Headroom is derived from escrow and redemption supply, so it needs no separate credit
    /// @dev The budget is read before any effect, because the effects change what it reads. The two mints are
    /// the core's own tokens minted to itself, so they call out to nothing
    function _mintLegs(DataTypes.Currency storage c, bytes32 id, uint256 usdcIn)
        internal
        returns (uint256 ftOut, uint256 rtOut)
    {
        uint256 rate = c.rateSource.rate(id); // the oracle rate, from the currency's own source
        uint256 deltaU = usdcIn * USDC_TO_WAD;
        ftOut = Math.mulDiv(deltaU, rate, 1e18); // the fiat leg, at the oracle rate whatever lambda is
        rtOut = _fundedR(c, deltaU, _lambda(c, rate)); // the redemption leg, scaled by lambda and capped

        c.sU += usdcIn;
        c.zR += rtOut;
        c.zF += ftOut;

        c.ft.mint(address(this), ftOut);
        c.rt.mint(address(this), rtOut);
    }

    /// @dev Checks that every redemption token sits in the vpAMM position or the parked book, and that the core
    /// holds at least the parked fiat it books. Runs last in every operation that moves either
    function _assertLocations(DataTypes.Currency storage c) internal view {
        CoreLib.assertLocations(c);
    }

    /// @dev Moves d of the hub into the escrow, raising the headroom. The callers bound d
    function _deployToHeadroom(DataTypes.Currency storage c, uint256 d) internal {
        CoreLib.deployToHeadroom(c, d);
    }

    /// @dev Books a venue's rounding or its first-use buffer against the unreserved float. Reverts
    /// rather than reach past a reservation or a currency's escrow. drawFloat
    /// does not use it: it withholds the shortfall from its payout instead. A buffer charge leaves
    /// its raw USDC as unbooked backing
    function _bookFriction(uint256 friction) internal {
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

    /// @dev The ledger half of the mark, shared by markYield and termination's final mark. Only the unreserved
    /// float absorbs a loss; the reservation, owed to vifiUSDC shares already burned, is never written down
    /// here. A loss the ledgers cannot absorb comes back as shortfall
    function _markLedger() internal returns (uint256 y, uint256 shortfall) {
        uint256 reserved = aResU;
        uint256 lossAbsorbingFloat = aU - reserved;
        uint256 protectedClaims = tU + reserved;
        uint256 free;
        (y, free, shortfall) =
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
        (y, shortfall) = _markLedger();
        // A loss the ledgers could not absorb escalates into the raise in the same transaction. A
        // revert here would throw the absorption away and leave the loss unbooked.
        if (shortfall != 0) _raise();
    }

    /// @inheritdoc IRent
    function rentIndex(bytes32 id) external view returns (uint256) {
        return rentPerShare[id];
    }

    /// @inheritdoc ITerminator
    function theta(bytes32 id) public view returns (uint256) {
        return TerminationLib.theta(currencies, poolManager, id);
    }

    /// @inheritdoc ITerminator
    function thetaBreachedAtOf(bytes32 id) external view returns (uint256) {
        return thetaClockOf[id].breachedAt;
    }

    /// @inheritdoc ITerminator
    function terminationPending() external view returns (bool pending) {
        uint256 recordedBreachLimit = i_graceWindow / PENDING_GRACE_DIVISOR;
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            bytes32 id = currencyIds[i];
            if (currencies[id].terminated) continue;
            uint256 cosignedAt = cosignedAtOf[id];
            if (cosignedAt != 0 && block.timestamp - cosignedAt < COSIGN_LAPSE) return true;
            if (theta(id) < thetaMinOf[id]) return true;
            if (
                ThetaClockLib.breachTime(thetaClockOf[id], block.timestamp, pausedUntilOf[id], pausedUntil)
                    >= recordedBreachLimit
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
    function adapterCount() external view returns (uint256) {
        return ayc.venues.length;
    }

    /// @inheritdoc IAYCRegistry
    function adapters(uint256 index) external view returns (address) {
        return ayc.venues[index];
    }

    /// @inheritdoc IDepth
    function navLP(bytes32 id) external view returns (uint256) {
        return WaterfallLib.navLP(currencies, poolManager, id);
    }

    /// @dev The funding rate, WAD: the protocol rate over the last accepted reference rate, read as 1 when
    /// a rate above 1 has too little headroom to fund it. rate is passed in so a mint prices both
    /// legs off one oracle read. Reverts ReferenceRateZero on a zero rate. Body in CoreLib.lambda, shared
    /// with VARQLib
    /// @dev Deviates: the rate follows the standard rule, with no governed per-currency setting for its curve
    function _lambda(DataTypes.Currency storage c, uint256 rate) internal view returns (uint256) {
        return CoreLib.lambda(c, rate);
    }

    /// @dev The redemption tokens an issuance of deltaU mints, WAD. Reads pre-trade supply and headroom
    /// for the crossing and subsidy limits, so callers call it before their own effects
    function _fundedR(DataTypes.Currency storage c, uint256 deltaU, uint256 lam) internal view returns (uint256) {
        return CoreLib.fundedR(c, deltaU, lam);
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

    /// @inheritdoc IAirlock
    function defendCapBps() external view returns (uint256) {
        return i_defendCapBps;
    }

    /// @inheritdoc IAirlock
    function defendWindow() external view returns (uint256) {
        return i_defendWindow;
    }
}
