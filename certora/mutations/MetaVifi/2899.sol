/* ── MUTATION MetaVifi #2899 ──────────────────────────────
 * @desc:   a write-down no longer refuses a venue whose own read is trusted now. The prover's example starts where the code cannot be; the break is shown on exact integers from a real start by two independent calculations.
 * @rules:  rvMvAWriteDownRefusesAVenueWhoseReadIsTrusted
 * @conf:   certora/confs/MetaVifi/MetaVifi_venues/venues_write_down_trusted_read_raise_stand_in.conf
 * @target: src/lib/AycLib.sol
 * Was:     (writeDownTotal, :796) require(!trusted, Errors.AYC__VenueNotSilent(venue));
 * Now:     // MUTATION: the check that the venue's own read is not trusted dropped
 * ────────────────────────────────────────────────────────────────────*/
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {
    AYC_READ_GAS_MAX,
    AYC_READ_GAS_MIN,
    AYC_ROUNDING_UNIT,
    AYC_WITHDRAW_FRICTION_MAX,
    AYC_WRITE_GAS_MAX,
    AYC_WRITE_GAS_MIN
} from "src/interfaces/IBaseAYCAdapter.sol";
import {
    AYC_KEEP_EXPOSURE_CAP,
    AYC_KEEP_GAS_CAP,
    IAYCRegistry,
    MIN_FREEZE_WINDOW,
    WRITE_DOWN_LEAD
} from "src/interfaces/core/IAYCRegistry.sol";
import {AYC_ROUNDING_DUST, MetaVifi} from "src/MetaVifi.sol";

uint256 constant AYC_MAX_AGE_MIN = 1 days;
uint256 constant AYC_MAX_AGE_MAX = 30 days;
uint256 constant AYC_AGE_WARN_BPS = 7_000;
// The range a venue's gain rate may be listed in, bps of its base a year.
uint256 constant AYC_GAIN_RATE_MIN_BPS = 1_000;
uint256 constant AYC_GAIN_RATE_MAX_BPS = 5_000;
// The longest time since a venue's last mark that one mark counts toward its gain allowance.
uint256 constant AYC_GAIN_ELAPSED_CAP = 7 days;
// The scale of the gain rate: bps over a 365-day year.
uint256 constant AYC_GAIN_BPS = 10_000;
uint256 constant AYC_GAIN_YEAR = 365 days;
// A venue that refused its pull in fund is asked again at most this many times, and only for the
// first refusal. One retry bounds the extra calls a payout can make to one venue's reads and one pull.
uint256 constant AYC_FUND_RETRIES = 1;
// A call forwards at most 63/64 of the gas left, so a path must hold 64/63 of its capped calls' sum to give
// each call its whole cap.
uint256 constant AYC_GAS_FORWARD_NUM = 63;
uint256 constant AYC_GAS_FORWARD_DEN = 64;
// The most gas one transaction can use.
uint256 constant AYC_TX_GAS_CAP = 1 << 24;
// The most venues the registry holds, sized with the live currency limit so that one forced close of every live
// currency fits one transaction with honest venues at the launch caps. The mark, a termination and the raise's
// write-down read every venue and cannot skip one, and the vault reads every venue around its own mark, so the venue
// set must also fit the gas bound below, which admits fewer venues than this when their caps are high.
uint256 constant AYC_MAX_VENUES = 4;
// The frames between the vault's entry and the floor check of the mark, each of which keeps 1/64 of the gas it
// forwards: vault logic behind its proxy, keeper, PoolManager.unlock, keeper callback, core proxy, core logic,
// WaterfallLib, AycLib. The keeper's own mark runs two frames fewer. A termination's final mark runs one frame
// deeper than the keeper's own, through TerminationLib after the core.
uint256 constant AYC_MARK_FRAMES = 8;
// The frames a caller may add in front of the path, as a smart account does. Each keeps 1/64 of the gas it forwards.
uint256 constant AYC_RELAY_FRAMES = 3;
// The capped calls one read of a venue's value can make: its valuation, its price time and, when either fails,
// its principal.
uint256 constant AYC_VALUE_READS = 3;
// The passes over every venue that the vault makes before it asks for the mark (the frozen-sum read and the
// loss-marked read) and after it (the float reservation and the manager fee booking, one read of every venue each).
uint256 constant AYC_VAULT_PRE_PASSES = 2;
uint256 constant AYC_VAULT_POST_PASSES = 2;
// The gas a path uses beyond its capped venue calls: a fixed part and a part for each venue. Fitted to the least
// call gas of markYield, deposit, fulfillEpoch, enforceTermination and declareTermination with honest venues on
// two to ten venues, where the fitted overhead inside the frames was 28,000 + 7,000 a venue for the mark, 86,000
// + 7,000 for the termination doors and 100,000 + 33,000 for the vault's deposit; these are rounded up.
// Both arms of the bound count it: raising it raises every figure, and lowering it admits a venue set whose paths
// then run out of gas.
uint256 constant AYC_PATH_OVERHEAD_GAS = 150_000;
uint256 constant AYC_VENUE_OVERHEAD_GAS = 40_000;
// A listing leaves room to raise each venue's caps, taken alone, by this factor, each at most to its compiled
// maximum. A venue's cost can about double before its cap needs a raise, and the raise must still fit one
// transaction.
uint256 constant AYC_RAISE_ROOM_FACTOR = 2;
// The venue index that counts every cap as it is listed.
uint256 constant AYC_NONE_DOUBLED = type(uint256).max;
// The most capped reads one venue costs a mark on any one path: its valuation, its price time, and at most two
// principal reads. A principal read serves the venue's valuation state, a loss and a gain's allowance, and a venue
// that is booked as a loss never reads the allowance.
uint256 constant AYC_MARK_READS = 4;
// The passes over every venue that the write-down of a raise makes: one to total the losses and one to assign them.
uint256 constant AYC_RAISE_PASSES = 2;
// The most capped reads one venue costs the write-down of a raise: each pass reads its valuation, its price time and
// a principal.
uint256 constant AYC_RAISE_READS = AYC_RAISE_PASSES * AYC_VALUE_READS;
// The frames a read of the impairment residual runs below the floor check that guards it, beyond the check's own:
// the check is one call down from the caller, and the read is WaterfallLib and then AycLib, two calls down.
uint256 constant AYC_RESIDUAL_FRAMES = 1;
// The most capped calls one venue costs fund on the first ask: its valuation and liquidity reads, a pull and the
// full-pull fallback. A retry costs the same two reads and one pull.
uint256 constant AYC_FUND_READS = 2;
uint256 constant AYC_FUND_WRITES = 2;
uint256 constant AYC_RETRY_WRITES = 1;

/// @notice The core's AYC registry, asset movements, and isolated valuation reads
/// @dev External library bodies execute by delegatecall. The core supplies storage pointers
/// and its immutable USDC token. Admission parameters are fixed except the exposure cap, which steps
/// inside the ramp. Listing order is payment order.
/// A venue is silent when its valuation or timestamp read reverts or its price is older than
/// maxAge. It stays at its watermark, books no gain or loss, and appears in aycStatus. An empty
/// venue with zero principal instead counts at zero, even if its price source stops answering. A door
/// may use a venue's quote to remove exposure, and only a trusted quote to add exposure. So fund
/// and delistAdapter still use a stale venue that answers, and deployIdle refuses one.
/// Each venue read and each exact withdrawal runs under that venue's own gas cap, set at listing and raised
/// only by the Curator, so a venue that burns its gas or needs more than its cap reads as silent or refuses,
/// and the caller finishes with its own gas. The paths
/// that write from venue reads refuse to start with less gas than all their capped calls can use: the mark, the
/// raise's write-down (two passes over every venue) and a read of the impairment residual before a holder's claim
/// or the rent write-down, each over every venue, and fund before each venue it asks, so a payout that the gas left
/// cannot carry through the next venue reverts as a whole. Views never refuse. deployIdle, delistAdapter and the listing checks
/// refuse as a whole when a venue call fails, so a short call there writes nothing, except that a delisting
/// completes when the sweep reverts with data, and retires an empty venue whose valuation read fails. A deposit and
/// a sweep run with the caller's gas, because only the Allocator and the Curator start them and they can give more. A delisting refuses to ask for the sweep with less
/// than the venue's write cap, and a sweep that fails with no data reverts it. That keeps a short call from reading
/// as a refusal only while the write cap covers the venue's whole sweep: a sweep that needs more, in a venue that
/// answers a starved inner call with revert data, can be delisted unswept when the caller's gas is just above the
/// floor.
/// warnAging reports trusted venues approaching the boundary during every mark
library AycLib {
    using SafeERC20 for IERC20;

    /// @notice The compiled bounds on the AYC exposure ramp, which config may only tighten: shares of AUM in
    /// bps, and the shortest window between two raises
    uint256 internal constant RAMP_INITIAL_MAX_BPS = 500;
    uint256 internal constant RAMP_STEP_MAX_BPS = 500;
    uint256 internal constant RAMP_CEILING_MAX_BPS = 4_000;
    uint256 internal constant RAMP_WINDOW_MIN = 1 days;

    /// @dev The most capped gas of each path that reads every venue, the sum of the read caps they are made of, and
    /// the venue count
    struct GasTotals {
        uint256 mark;
        uint256 raise;
        uint256 reads;
        uint256 venues;
    }

    /// @dev What one venue's attempt inside fund returns: the friction it paid, whether the venue was tried,
    /// whether it paid, and the first four bytes of its refusal
    struct AttemptState {
        uint256 friction;
        bool tried;
        bool paid;
        bytes reason;
    }

    // A linked library has no storage base to hold its state, so the namespaced struct sits here. The registry
    // struct sits in the middle of the core's storage, so a member added to it would move the slots after it.
    /// @custom:storage-location erc7201:vifi.storage.AycLib
    struct AycStorage {
        mapping(address venue => bool retired) retired; // Delisted with a basis left in the adapter, or empty and unread; never listed again.
        mapping(address venue => uint256 markedAt) markedAt; // Listing, a position's first deposit, or the last mark that read the venue.
    }

    // The calls a recovery makes: a valuation, a redemption, a principal read and a sweep, each at the compiled
    // maximum of its cap, since a retired venue's row and its caps are gone.
    uint256 internal constant AYC_RECOVERY_BUDGET =
        AYC_READ_GAS_MAX + AYC_WRITE_GAS_MAX + AYC_READ_GAS_MAX + AYC_WRITE_GAS_MAX;

    // keccak256(abi.encode(uint256(keccak256("vifi.storage.AycLib")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 internal constant AYC_STORAGE_LOCATION = 0xae3e783c6dfcafec82203db0b844b9ab5176768ab4cfc0531347f54e475ecb00;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     External functions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev MetaVifi.initialize's body: writes the venue cap ramp, refusing any value outside the compiled bounds
    function initRamp(DataTypes.AycRegistry storage ayc, DataTypes.RampParams memory _ramp) external {
        // Config may only tighten the compiled ramp. Zero is what a missing key parses to: a zero
        // window would let every step raise again at once, and a zero bps value freezes the ramp.
        if (
            _ramp.initialBps == 0 || _ramp.initialBps > RAMP_INITIAL_MAX_BPS || _ramp.stepBps == 0
                || _ramp.stepBps > RAMP_STEP_MAX_BPS || _ramp.ceilingBps < _ramp.initialBps
                || _ramp.ceilingBps > RAMP_CEILING_MAX_BPS || _ramp.window < RAMP_WINDOW_MIN
        ) {
            revert Errors.AYC__RampOutOfRange(_ramp.initialBps, _ramp.stepBps, _ramp.ceilingBps, _ramp.window);
        }
        ayc.ramp = _ramp;
    }

    /// @dev The first listing in the core's life skips the initial bound, once, and a relisting
    /// does not restore that exemption. The venue's gas caps must lie in the compiled range, the registry holds at
    /// most AYC_MAX_VENUES venues, and one mark over the venue set with this venue must fit one transaction, also
    /// with the caps of any one venue doubled
    function listAdapter(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        address venue,
        DataTypes.AdmissionParams calldata params,
        uint256 pauseMax
    ) external {
        IERC20 usdc = _usdc();
        require(venue != address(0), Errors.AYC__ZeroAdapter());
        require(!registry.listed[venue], Errors.AYC__AlreadyListed(venue));
        require(!aycStore().retired[venue], Errors.AYC__VenueRetired(venue));
        require(registry.venues.length < AYC_MAX_VENUES, Errors.AYC__VenueLimitReached(AYC_MAX_VENUES));
        require(venue.code.length != 0, Errors.AYC__AdapterHasNoCode(venue));
        require(params.maxGainBps <= 10_000, Errors.AYC__GainCeilingOutOfRange(params.maxGainBps));
        require(
            params.maxGainRateBps >= AYC_GAIN_RATE_MIN_BPS && params.maxGainRateBps <= AYC_GAIN_RATE_MAX_BPS,
            Errors.AYC__GainRateOutOfRange(params.maxGainRateBps)
        );
        require(
            params.maxAge >= AYC_MAX_AGE_MIN && params.maxAge <= AYC_MAX_AGE_MAX,
            Errors.AYC__MaxAgeOutOfRange(params.maxAge)
        );
        require(
            params.freezeWindow >= MIN_FREEZE_WINDOW,
            Errors.AYC__FreezeWindowBelowFloor(params.freezeWindow, MIN_FREEZE_WINDOW)
        );
        require(params.freezeWindow <= pauseMax, Errors.AYC__FreezeWindowOutOfRange(params.freezeWindow, pauseMax));
        _requireGasCaps(params.readGas, params.writeGas);
        BaseAYCAdapter candidate = BaseAYCAdapter(venue);
        address metaVifi = candidate.metaVifi{gas: params.readGas}();
        require(metaVifi == address(this), Errors.AYC__WrongMetaVifi(address(this), metaVifi));
        address asset = address(candidate.usdc{gas: params.readGas}());
        require(asset == address(usdc), Errors.AYC__WrongUsdc(address(usdc), asset));
        require(candidate.isSynchronous{gas: params.readGas}(), Errors.AYC__AsynchronousAdapter(venue));
        uint256 roundingBound = candidate.valuationRoundingBound{gas: params.readGas}();
        require(roundingBound <= AYC_ROUNDING_UNIT, Errors.AYC__RoundingBoundTooHigh(venue, roundingBound));
        _requireFits(_gasTotals(registry, venue, params.readGas, params.writeGas, AYC_NONE_DOUBLED));
        _requireRoom(registry, venue, params.readGas, params.writeGas);
        if (registry.exemptionSpent) {
            uint256 bound = Math.mulDiv(_aum(registry, marked), registry.ramp.initialBps, 10_000);
            require(params.exposureCap <= bound, Errors.AYC__CapAboveInitial(venue, params.exposureCap, bound));
        } else {
            registry.exemptionSpent = true;
        }

        registry.listed[venue] = true;
        registry.params[venue] = params;
        registry.roundingBound[venue] = roundingBound;
        registry.capRaisedAt[venue] = block.timestamp;
        aycStore().markedAt[venue] = block.timestamp;
        registry.venues.push(venue);
        emit IAYCRegistry.AdapterListed(venue, params);
    }

    /// @dev The exposure cap moves only when newCap is not the keep value, and the ramp runs only then: a cut
    /// always passes and keeps the raise clock, and a step to zero from a nonzero cap closes the venue, whose
    /// cap is never raised again until it is delisted. A gas cap moves only when it is nonzero and above the
    /// venue's own, and that path never reads the ramp, the closed flag or the raise clock, so the remedy for
    /// a heavier venue works on a closed or zero-cap venue. A call that moves neither reverts
    function stepAdapterCap(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        address venue,
        uint256 newCap,
        uint256 readGas,
        uint256 writeGas
    ) external {
        require(registry.listed[venue], Errors.AYC__NotListed(venue));
        DataTypes.AdmissionParams storage params = registry.params[venue];
        uint256 oldReadGas = params.readGas;
        uint256 oldWriteGas = params.writeGas;
        uint256 newReadGas = readGas == AYC_KEEP_GAS_CAP ? oldReadGas : readGas;
        uint256 newWriteGas = writeGas == AYC_KEEP_GAS_CAP ? oldWriteGas : writeGas;
        require(
            newReadGas >= oldReadGas && newWriteGas >= oldWriteGas,
            Errors.AYC__GasCapLowered(venue, oldReadGas, oldWriteGas, newReadGas, newWriteGas)
        );
        bool gasRaised = newReadGas > oldReadGas || newWriteGas > oldWriteGas;
        bool exposureMoves = newCap != AYC_KEEP_EXPOSURE_CAP;
        require(exposureMoves || gasRaised, Errors.AYC__NothingToStep(venue));
        if (gasRaised) {
            _requireGasCaps(newReadGas, newWriteGas);
            _requireFits(_gasTotals(registry, venue, newReadGas, newWriteGas, AYC_NONE_DOUBLED));
        }
        if (exposureMoves) _stepExposure(registry, marked, venue, newCap);
        if (gasRaised) {
            params.readGas = newReadGas;
            params.writeGas = newWriteGas;
            emit IAYCRegistry.AdapterGasCapsRaised(venue, oldReadGas, newReadGas, oldWriteGas, newWriteGas);
        }
    }

    function _stepExposure(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        address venue,
        uint256 newCap
    ) private {
        uint256 oldCap = registry.params[venue].exposureCap;
        if (newCap > oldCap) {
            // Reopening would book every gain the venue reported while closed, so it never reopens.
            require(!registry.closed[venue], Errors.AYC__VenueClosed(venue));
            DataTypes.RampParams memory ramp = registry.ramp;
            uint256 nextAt = registry.capRaisedAt[venue] + ramp.window;
            require(block.timestamp >= nextAt, Errors.AYC__CapStepTooSoon(venue, nextAt));
            uint256 aum = _aum(registry, marked);
            uint256 ceiling = Math.mulDiv(aum, ramp.ceilingBps, 10_000);
            require(newCap <= ceiling, Errors.AYC__CapAboveCeiling(venue, newCap, ceiling));
            uint256 step = Math.mulDiv(aum, ramp.stepBps, 10_000);
            require(newCap - oldCap <= step, Errors.AYC__CapStepTooLarge(venue, newCap - oldCap, step));
            registry.capRaisedAt[venue] = block.timestamp;
        }
        registry.params[venue].exposureCap = newCap;
        if (newCap == 0 && oldCap != 0) registry.closed[venue] = true;
        emit IAYCRegistry.AdapterCapStepped(venue, newCap);
    }

    /// @dev The forced delisting reads the core's own storage and nothing else: no valuation, no principal and no
    /// sweep, so a venue that reverts, burns its gas or has no code cannot block it. The watermark must be zero, so
    /// no value the core still counts is left behind. The adapter keeps what it holds, which the recovery door
    /// returns, and is never listed again
    function forceDelistAdapter(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        address venue
    ) external {
        require(registry.listed[venue], Errors.AYC__NotListed(venue));
        uint256 since = registry.silentSince[venue];
        require(since != 0, Errors.AYC__SilenceNotMarked(venue));
        uint256 endsAt = since + registry.params[venue].freezeWindow;
        require(block.timestamp >= endsAt, Errors.AYC__FreezeNotOver(venue, endsAt));
        uint256 watermark = marked[venue];
        require(watermark == 0, Errors.AYC__WatermarkNotZero(venue, watermark));
        aycStore().retired[venue] = true;
        _remove(registry, venue);
        emit IAYCRegistry.AdapterDelisted(venue);
        emit IAYCRegistry.AdapterForceDelisted(venue);
    }

    /// @dev Removal keeps the listing order of the other venues, because that order is the payment
    /// order. The venue's watermark is zero here, so a later relisting starts with none. Whatever the
    /// venue still holds is swept to the core after the removal. A sweep that fails with revert data does not stop
    /// the delisting, and the sweep is asked only when the gas left covers the venue's write cap.
    /// A closed venue that answers zero keeps its row's basis through the delisting: it is retired, nothing is
    /// swept, its shares stay in the adapter, and the address is never listed again. A venue whose valuation read
    /// fails is retired the same way when its principal reads zero and its watermark is zero
    function delistAdapter(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        address venue
    ) external {
        require(registry.listed[venue], Errors.AYC__NotListed(venue));
        // Delisting follows the answering rule stated in the library header.
        (uint256 live, bool answered) = _answer(venue, registry.params[venue].readGas);
        if (!answered) {
            _retireEmptyUnreadable(registry, marked, venue);
            return;
        }
        uint256 principal = BaseAYCAdapter(venue).principal{gas: registry.params[venue].readGas}();
        uint256 watermark = marked[venue];
        // A basis blocks the delisting unless the venue is closed and reads zero. Then at most the rounding reserve
        // of unbooked loss may remain, and the row retires with the basis. Each retirement is checked against the
        // whole reserve, which it does not lower, so a mark before the delisting books the loss first.
        bool retiring = principal != 0;
        require(
            live == 0 && (retiring ? registry.closed[venue] && watermark <= registry.roundingReserve : watermark == 0),
            Errors.AYC__VenueNotEmpty(venue, principal, watermark, live)
        );
        // The row is deleted below, so the cap the sweep is held to is read first.
        uint256 sweepGas = registry.params[venue].writeGas;
        if (retiring) {
            aycStore().retired[venue] = true;
            delete marked[venue];
        }
        _remove(registry, venue);
        emit IAYCRegistry.AdapterDelisted(venue);
        // No sweep: the adapter's value reads zero, and a sweep is refused while the adapter still has a basis.
        if (retiring) {
            emit IAYCRegistry.AdapterRetired(venue, principal);
            return;
        }

        // The sweep lands as idle USDC with no basis and no watermark, so it renews no gain allowance.
        IERC20 usdc = _usdc();
        uint256 idleBefore = usdc.balanceOf(address(this));
        // The sweep runs under this call's gas. Checked here, after the effects, because the gas the sweep
        // receives is what is left now. Below the cap, a sweep cut short could look like a refusal.
        _requireGas(sweepGas);
        try BaseAYCAdapter(venue).sweep(address(this)) {
            emit IAYCRegistry.AdapterSwept(venue, usdc.balanceOf(address(this)) - idleBefore);
        } catch (bytes memory reason) {
            // A call that ran out of gas and a bare revert() both return no data, which says nothing about
            // the venue. Revert data, even short, is a refusal and the delisting stands.
            require(reason.length != 0, Errors.AYC__SweepFailedSilently(venue));
            // forge-lint: disable-next-line(unsafe-typecast) , only the leading four bytes of the revert data, its selector, are logged
            emit IAYCRegistry.AdapterSweepFailed(venue, bytes4(reason));
        }
    }

    /// @dev Deposits amount into a trusted venue within its cap, leaving at least floor of idle USDC in
    /// the core. The caller supplies floor as MetaVifi.floatBufferFloor. The cap check runs before the
    /// floor check. Returns the cost booked against the unreserved float: deposit rounding plus any
    /// new rounding buffer for this valuation source
    function deployIdle(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        IERC20 usdc,
        address venue,
        uint256 amount,
        uint256 floor
    ) external returns (uint256 friction) {
        require(registry.listed[venue], Errors.AYC__NotListed(venue));
        uint256 beforeValue;
        {
            // A deposit books the venue's own quote as realized, so a silent venue cannot take one.
            DataTypes.VenueState state;
            uint256 updatedAt;
            (beforeValue, state, updatedAt) = readState(registry, marked, venue);
            if (state == DataTypes.VenueState.Stale) {
                revert Errors.AYC__StaleVenue(venue, updatedAt, registry.params[venue].maxAge);
            }
            require(state == DataTypes.VenueState.Trusted, Errors.AYC__UnreadableVenue(venue));
            // A trusted read ends a silence, as a mark does, so a later silence gets a fresh window.
            if (registry.silentSince[venue] != 0) delete registry.silentSince[venue];
        }
        BaseAYCAdapter adapter = BaseAYCAdapter(venue);
        uint256 principal = adapter.principal{gas: registry.params[venue].readGas}();
        uint256 cap = registry.params[venue].exposureCap;
        require(
            cap != 0 && amount <= cap && principal <= cap - amount,
            Errors.AYC__ExposureCapExceeded(venue, principal, amount, cap)
        );
        // Idle USDC includes the dollars reserved for redeemers and each currency's escrow. Only the
        // floor must stay idle. Open: whether the reserved dollars may sit in a venue.
        uint256 idle = usdc.balanceOf(address(this));
        require(idle >= amount && idle - amount >= floor, Errors.AYC__BufferFloorBreached(idle, amount, floor));
        // A deposit into a venue whose watermark is zero starts its gain clock: nothing accrued while the venue
        // held no capital.
        if (marked[venue] == 0) aycStore().markedAt[venue] = block.timestamp;
        usdc.forceApprove(venue, amount);
        adapter.deposit(amount);
        uint256 afterValue = adapter.valuationInUSDC{gas: registry.params[venue].readGas}();
        if (afterValue >= beforeValue) {
            uint256 realized = Math.min(afterValue - beforeValue, amount);
            marked[venue] += realized;
            friction = amount - realized;
        } else {
            uint256 consumed = beforeValue - afterValue;
            marked[venue] = consumed >= marked[venue] ? 0 : marked[venue] - consumed;
            friction = amount + consumed;
        }
        if (!registry.roundingCovered[venue]) {
            registry.roundingCovered[venue] = true;
            registry.roundingLiability += registry.roundingBound[venue];
            uint256 required =
                registry.roundingLiability > AYC_ROUNDING_DUST ? registry.roundingLiability - AYC_ROUNDING_DUST : 0;
            if (required > registry.roundingReserve) {
                friction += required - registry.roundingReserve;
                registry.roundingReserve = required;
            }
        }
    }

    /// @dev Withdraws from venues in payment order until the core holds amount of idle USDC. A venue that
    /// refused its pull is asked once more, after the later venues have paid, for the shortfall that is
    /// left. Returns the friction: what the venues consumed above what they paid. Reverts with
    /// Core__VenueCannotPay if they cannot cover it, carrying the first four bytes of the last refusal's revert
    /// data. That can still happen while the venues together hold
    /// enough: when two partly liquid venues both report zero, or report more than they can pay, a
    /// venue that refused the first ask is not asked in smaller parts. Before each venue it asks, and before the
    /// retry, it reverts with AYC__GasBelowFloor when the gas left is below what that venue's own capped calls
    /// may use, so no venue call is cut short and the whole payout undoes. Venues that burn their gas ahead of
    /// the paying venue use up the transaction's gas, and only as many fit as the transaction affords
    function fund(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        IERC20 usdc,
        uint256 amount
    ) external returns (uint256 friction) {
        uint256 idle = usdc.balanceOf(address(this));
        if (idle >= amount || registry.venues.length == 0) return 0;
        bytes memory lastReason;
        uint256 n = registry.venues.length;
        // The first venue that refused its pull, n while none has. It is retried only if a venue
        // listed after it paid, because otherwise the shortfall it was asked for has not changed.
        uint256 refusedAt = n;
        bool paidAfterRefusal;
        for (uint256 i = 0; i < n; i++) {
            _requireAsk(registry, registry.venues[i], true);
            AttemptState memory attempt = _tryVenue(registry, marked, registry.venues[i], amount - idle, true);
            if (!attempt.tried) continue;
            if (!attempt.paid) {
                lastReason = attempt.reason;
                if (refusedAt == n) refusedAt = i;
                continue;
            }
            friction += attempt.friction;
            if (refusedAt != n) paidAfterRefusal = true;
            idle = usdc.balanceOf(address(this));
            if (idle >= amount) return friction;
        }
        if (paidAfterRefusal) {
            address refused = registry.venues[refusedAt];
            for (uint256 r = 0; r < AYC_FUND_RETRIES; r++) {
                _requireAsk(registry, refused, false);
                AttemptState memory attempt = _tryVenue(registry, marked, refused, amount - idle, false);
                if (!attempt.tried) break;
                if (!attempt.paid) {
                    lastReason = attempt.reason;
                    continue;
                }
                friction += attempt.friction;
                idle = usdc.balanceOf(address(this));
                if (idle >= amount) return friction;
            }
        }
        revert Errors.Core__VenueCannotPay(idle, amount, lastReason);
    }

    /// @dev Reverts unless the gas left covers the capped calls fund can make on this venue: on the first ask its
    /// two reads, a pull and the full-pull fallback, on the retry the two reads and one pull
    function _requireAsk(DataTypes.AycRegistry storage registry, address venue, bool firstAsk) private view {
        DataTypes.AdmissionParams storage params = registry.params[venue];
        uint256 writes = firstAsk ? AYC_FUND_WRITES : AYC_RETRY_WRITES;
        _requireGas(AYC_FUND_READS * params.readGas + writes * params.writeGas);
    }

    /// @dev One venue's attempt inside fund. tried is false when the venue is silent or has nothing to
    /// pull, and paid is false when it refused. The retry passes fullPullFallback as false, because the
    /// first ask has already tried the full pull of a venue that refuses on friction
    function _tryVenue(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        address venue,
        uint256 need,
        bool fullPullFallback
    ) private returns (AttemptState memory) {
        // Funding follows the answering rule stated in the library header.
        (uint256 live, bool answered) = _answer(venue, registry.params[venue].readGas);
        if (!answered) {
            emit IAYCRegistry.AdapterUnreadable(venue, marked[venue]);
            return AttemptState(0, false, false, "");
        }
        uint256 pull = Math.min(need, live);
        // Cap by what the venue reports it can pay now, so a partly liquid position pays what
        // it can instead of the whole pull reverting. A reported zero or a failed read is
        // "unknown", not "illiquid": some venues misreport zero while a withdrawal succeeds.
        uint256 withdrawable = _withdrawableNow(venue, registry.params[venue].readGas);
        if (withdrawable != 0) pull = Math.min(pull, withdrawable);
        if (pull == 0) return AttemptState(0, false, false, "");
        (bool ok, uint256 consumed, bytes memory failure) = _pull(venue, pull, registry.params[venue].writeGas);
        if (ok) {
            _settlePull(registry, marked, venue, consumed, pull);
            uint256 friction;
            if (consumed > pull) friction = consumed - pull;
            return AttemptState(friction, true, true, "");
        }
        if (
            !fullPullFallback || failure.length < 4
                // forge-lint: disable-next-line(unsafe-typecast) , the length test above proves four bytes, and only the selector is compared
                || bytes4(failure) != Errors.AYCAdapter__WithdrawFrictionExceeded.selector
        ) {
            return AttemptState(0, true, false, failure);
        }
        // A coarse venue cannot pay a part within the bound. Asking for its whole counted
        // value empties the position and consumes exactly that value, so the pull pays no
        // friction. Value above the gain ceiling stays in the venue until it is delisted and swept.
        (ok, consumed, failure) = _pull(venue, live, registry.params[venue].writeGas);
        if (!ok) return AttemptState(0, true, false, failure);
        _settlePull(registry, marked, venue, consumed, live);
        return AttemptState(0, true, true, "");
    }

    /// @dev withdrawExact under the venue's write cap. A failed call returns the first four bytes of its revert, no
    /// more, so a venue cannot make the core copy a large payload. A success with less than one word of
    /// return data reverts the caller, as decoding it would
    function _pull(address venue, uint256 amount, uint256 cap)
        private
        returns (bool ok, uint256 consumed, bytes memory failure)
    {
        bytes memory callData = abi.encodeCall(BaseAYCAdapter.withdrawExact, (amount, address(this)));
        assembly ("memory-safe") {
            ok := call(cap, venue, 0, add(callData, 0x20), mload(callData), 0, 0)
            let size := returndatasize()
            switch ok
            case 0 {
                failure := mload(0x40)
                if gt(size, 4) { size := 4 }
                mstore(failure, size)
                mstore(add(failure, 0x20), 0)
                returndatacopy(add(failure, 0x20), 0, size)
                mstore(0x40, add(failure, 0x40))
            }
            default {
                if lt(size, 0x20) { revert(0, 0) }
                returndatacopy(0, 0, 0x20)
                consumed := mload(0)
            }
        }
    }

    /// @dev A successful pull is announced with AdapterWithdrawn and moves the watermark by the value consumed. A
    /// remaining watermark records an unmarked loss even if the venue is empty; the next mark settles it. Paid value
    /// above the old watermark is carried until the mark can credit live currencies. So is a payment above the value
    /// the venue's valuation fell by, beyond the friction a pull may show: the venue recognised that gain inside
    /// the withdrawal, so the watermark never sees it. A pull that empties the venue leaves nothing to carry
    function _settlePull(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        address venue,
        uint256 consumed,
        uint256 pull
    ) private {
        emit IAYCRegistry.AdapterWithdrawn(venue, pull, consumed);
        uint256 prior = marked[venue];
        marked[venue] = consumed >= prior ? 0 : prior - consumed;
        if (registry.params[venue].exposureCap == 0) return;
        uint256 paidFromValue = Math.min(consumed, pull);
        uint256 gain = paidFromValue > prior ? paidFromValue - prior : 0;
        if (pull > consumed && pull - consumed > AYC_WITHDRAW_FRICTION_MAX) gain += pull - consumed;
        if (gain == 0) return;
        registry.pendingGain += gain;
    }

    /// @dev Warns while a trusted venue's price age is at least 70% of maxAge. The caller passes
    /// the time snapshot already read, so this makes no venue call
    function warnAging(address venue, uint256 updatedAt, uint256 maxAge) internal {
        uint256 age = block.timestamp - updatedAt;
        if (age * 10_000 >= maxAge * AYC_AGE_WARN_BPS) emit IAYCRegistry.AdapterPriceAging(venue, age, maxAge);
    }

    /// @dev Reverts unless the gas left covers budget, the sum of the caps of every venue call a path can
    /// make, with the 1/64 that each call keeps back. Below it a venue call could be cut short and read
    /// as silent, and the path would write from that read. It runs once, where a path starts its venue loop
    function _requireGas(uint256 budget) private view {
        uint256 required = _withReserve(budget);
        uint256 available = gasleft();
        if (available < required) revert Errors.AYC__GasBelowFloor(available, required);
    }

    /// @dev The gas a path must hold to forward budget, rounded up: each call keeps 1/64 back
    function _withReserve(uint256 budget) private pure returns (uint256) {
        return Math.mulDiv(budget, AYC_GAS_FORWARD_DEN, AYC_GAS_FORWARD_NUM, Math.Rounding.Ceil);
    }

    /// @dev The capped gas of the mark and of the write-down over the listed venues. A venue named in changed counts
    /// with the caps given, in place of its listed caps, or as a last venue when it is not listed; address zero
    /// changes nothing. The venue at the index doubled, counted in listing order with an unlisted changed venue
    /// last, has each cap multiplied by the room factor and held at its compiled maximum
    function _gasTotals(
        DataTypes.AycRegistry storage registry,
        address changed,
        uint256 changedReadGas,
        uint256 changedWriteGas,
        uint256 doubled
    ) private view returns (GasTotals memory totals) {
        uint256 n = registry.venues.length;
        bool listed;
        for (uint256 i = 0; i < n; i++) {
            address venue = registry.venues[i];
            if (venue == changed) {
                listed = true;
                _addVenue(totals, changedReadGas, changedWriteGas, i == doubled);
            } else {
                DataTypes.AdmissionParams storage params = registry.params[venue];
                _addVenue(totals, params.readGas, params.writeGas, i == doubled);
            }
        }
        if (changed != address(0) && !listed) {
            _addVenue(totals, changedReadGas, changedWriteGas, n == doubled);
            n++;
        }
        totals.venues = n;
    }

    function _addVenue(GasTotals memory totals, uint256 readGas, uint256 writeGas, bool doubled) private pure {
        if (doubled) {
            readGas = Math.min(readGas * AYC_RAISE_ROOM_FACTOR, AYC_READ_GAS_MAX);
            writeGas = Math.min(writeGas * AYC_RAISE_ROOM_FACTOR, AYC_WRITE_GAS_MAX);
        }
        totals.mark += AYC_MARK_READS * readGas;
        totals.raise += AYC_RAISE_READS * readGas;
        totals.reads += readGas;
    }

    /// @dev The gas the deepest path to a mark needs at the transaction's entry with every venue spending its full
    /// caps: the vault's fulfillEpoch. It reads every venue before the mark, makes the mark's venue calls at the
    /// bottom of the protocol's frames, and reads every venue again after it. Two things must hold. The gas left
    /// at the mark's floor check, after the reads before it, must cover the mark's capped calls through the
    /// protocol's frames; and the whole of what the path uses must fit. The caller's relay frames then wrap both.
    /// The mark's four reads of a venue stand for its capped calls, and a venue read is three capped calls
    function _neededGas(GasTotals memory totals) private pure returns (uint256) {
        uint256 overhead = AYC_PATH_OVERHEAD_GAS + AYC_VENUE_OVERHEAD_GAS * totals.venues;
        uint256 pre = AYC_VAULT_PRE_PASSES * AYC_VALUE_READS * totals.reads;
        uint256 post = AYC_VAULT_POST_PASSES * AYC_VALUE_READS * totals.reads;
        uint256 atTheFloor = pre + overhead + _withFrames(_withReserve(totals.mark) + overhead, AYC_MARK_FRAMES);
        uint256 inAll = pre + totals.mark + post + overhead;
        return _withFrames(Math.max(atTheFloor, inAll), AYC_RELAY_FRAMES);
    }

    /// @dev The gas needed to forward budget through frames nested calls
    function _withFrames(uint256 budget, uint256 frames) private pure returns (uint256 needed) {
        needed = budget;
        for (uint256 k = 0; k < frames; k++) {
            needed = _withReserve(needed);
        }
    }

    function _requireFits(GasTotals memory totals) private pure {
        uint256 needed = _neededGas(totals);
        require(needed <= AYC_TX_GAS_CAP, Errors.AYC__GasBudgetTooLarge(needed, AYC_TX_GAS_CAP));
    }

    /// @dev Reverts unless the bound holds with each venue of the set, the new one included, doubled on its own
    function _requireRoom(DataTypes.AycRegistry storage registry, address venue, uint256 readGas, uint256 writeGas)
        private
        view
    {
        uint256 count = registry.venues.length + 1;
        for (uint256 k = 0; k < count; k++) {
            uint256 needed = _neededGas(_gasTotals(registry, venue, readGas, writeGas, k));
            require(needed <= AYC_TX_GAS_CAP, Errors.AYC__NoRaiseRoom(needed, AYC_TX_GAS_CAP));
        }
    }

    function _requireGasCaps(uint256 readGas, uint256 writeGas) private pure {
        require(readGas >= AYC_READ_GAS_MIN && readGas <= AYC_READ_GAS_MAX, Errors.AYC__ReadGasOutOfRange(readGas));
        require(
            writeGas >= AYC_WRITE_GAS_MIN && writeGas <= AYC_WRITE_GAS_MAX, Errors.AYC__WriteGasOutOfRange(writeGas)
        );
    }

    /// @dev Assigns a stage-3 write-down to venues with losses that remain after stages 1 and 2,
    /// in proportion to each venue's loss. A venue with no trusted loss keeps its mark. Any amount
    /// caused by another asset stays unassigned: a later AYC recovery cannot restore a loss that did
    /// not come from AYC. It reads every venue twice, once to total the losses and once to assign them, and the
    /// gas floor covers both passes
    function lowerWatermarksForRaise(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        uint256 realized
    ) external {
        if (realized != 0) {
            _requireGas(_gasTotals(registry, address(0), 0, 0, AYC_NONE_DOUBLED).raise);
        }
        uint256 totalLoss;
        for (uint256 i = 0; i < registry.venues.length; i++) {
            totalLoss += _trustedLoss(registry, marked, registry.venues[i]);
        }
        uint256 assigned = Math.min(realized, totalLoss);
        uint256 remaining = assigned;
        // Shares round up, so one pass assigns the whole amount.
        for (uint256 i = 0; i < registry.venues.length && remaining != 0; i++) {
            address venue = registry.venues[i];
            uint256 loss = _trustedLoss(registry, marked, venue);
            if (loss == 0) continue;
            uint256 reduction = Math.min(Math.mulDiv(assigned, loss, totalLoss, Math.Rounding.Ceil), remaining);
            marked[venue] -= reduction;
            remaining -= reduction;
        }
    }

    /// @dev A trusted venue's value below its mark, USDC 6 dp; zero for an untrusted venue
    function _trustedLoss(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        address venue
    ) private view returns (uint256) {
        (uint256 live, bool trusted) = read(registry, marked, venue);
        return trusted && live < marked[venue] ? marked[venue] - live : 0;
    }

    /// @dev Reverts unless the gas left covers one read of every venue's value, which is what the impairment residual
    /// makes, with the frames between this check and those reads. The paths that decide from the residual and then
    /// write, a holder's claim and the rent write-down, call it before they read, since the residual itself is a
    /// view and never refuses
    function requireResidualGas(DataTypes.AycRegistry storage registry) external view {
        uint256 reads = _gasTotals(registry, address(0), 0, 0, AYC_NONE_DOUBLED).reads;
        _requireGas(_withFrames(AYC_VALUE_READS * reads, AYC_RESIDUAL_FRAMES));
    }

    /// @dev Checks a write-down of venue to w and returns the AYC total with the venue counted at w, which is what
    /// the caller's loss test needs. The silence must have been stamped by a mark, its freeze window must be
    /// within WRITE_DOWN_LEAD of running out, w must be below the watermark, and the venue's own read must not be
    /// trusted now. Reads every venue once under the mark's gas
    /// floor: the caller then makes at most one more capped read of the venue, the same four a mark counts
    function writeDownTotal(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        address venue,
        uint256 w
    ) external view returns (uint256 total) {
        require(registry.listed[venue], Errors.AYC__NotListed(venue));
        uint256 watermark = marked[venue];
        require(w < watermark, Errors.AYC__WriteDownNotBelowWatermark(venue, w, watermark));
        uint256 since = registry.silentSince[venue];
        require(since != 0, Errors.AYC__SilenceNotMarked(venue));
        uint256 opensAt = since + registry.params[venue].freezeWindow - WRITE_DOWN_LEAD;
        require(block.timestamp >= opensAt, Errors.AYC__FreezeNotOver(venue, opensAt));
        _requireGas(_gasTotals(registry, address(0), 0, 0, AYC_NONE_DOUBLED).mark);
        uint256 n = registry.venues.length;
        for (uint256 i = 0; i < n; i++) {
            address other = registry.venues[i];
            (uint256 live, bool trusted) = read(registry, marked, other);
            if (other != venue) {
                total += live;
                continue;
            }
            // MUTATION: the check that the venue's own read is not trusted dropped
            total += w;
        }
    }

    /// @dev Redeems a retired venue's adapter to the core: its value first, which cuts the principal to zero, then
    /// the sweep of whatever is left. The adapter's value reads at most its principal, since its row is gone. A
    /// refusal from the adapter reverts the call, which the Curator retries. The USDC lands in the core as slack,
    /// backing outside the NAV: a loss the books took is final and nothing is booked back. Returns the USDC the
    /// core received
    function redeemRetired(address venue) external returns (uint256 redeemed) {
        require(aycStore().retired[venue], Errors.AYC__NotRetired(venue));
        _requireGas(AYC_RECOVERY_BUDGET);
        IERC20 usdc = _usdc();
        uint256 idleBefore = usdc.balanceOf(address(this));
        uint256 venueValue = BaseAYCAdapter(venue).valuationInUSDC{gas: AYC_READ_GAS_MAX}();
        if (venueValue != 0) BaseAYCAdapter(venue).withdrawExact{gas: AYC_WRITE_GAS_MAX}(venueValue, address(this));
        if (BaseAYCAdapter(venue).principal{gas: AYC_READ_GAS_MAX}() == 0) {
            BaseAYCAdapter(venue).sweep{gas: AYC_WRITE_GAS_MAX}(address(this));
        }
        redeemed = usdc.balanceOf(address(this)) - idleBefore;
        emit IAYCRegistry.AdapterRecovered(venue, redeemed);
    }

    /// @dev Removes a venue whose valuation read failed, when its principal reads zero and its watermark is zero:
    /// the core counts such a venue at zero already, so no value leaves the books. The adapter is retired with
    /// nothing swept, and recoverRetiredVenue redeems what it holds once its valuation answers. A principal read
    /// that fails, a nonzero principal or a nonzero watermark keeps the delisting refused
    function _retireEmptyUnreadable(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        address venue
    ) private {
        uint256 readGas = registry.params[venue].readGas;
        // The failed valuation read may have been cut short by the caller's gas. The gas left must cover another
        // read, so a short call reverts and retires nothing.
        _requireGas(readGas);
        (bool known, uint256 principal) = readWord(venue, BaseAYCAdapter(venue).principal.selector, readGas);
        require(known && principal == 0 && marked[venue] == 0, Errors.AYC__UnreadableVenue(venue));
        aycStore().retired[venue] = true;
        _remove(registry, venue);
        emit IAYCRegistry.AdapterDelisted(venue);
        emit IAYCRegistry.AdapterRetired(venue, 0);
    }

    /// @dev Deletes a venue's row and closes the gap in the listing order
    function _remove(DataTypes.AycRegistry storage registry, address venue) private {
        if (registry.roundingCovered[venue]) {
            registry.roundingLiability -= registry.roundingBound[venue];
            delete registry.roundingCovered[venue];
        }

        delete registry.listed[venue];
        delete registry.params[venue];
        delete registry.roundingBound[venue];
        delete registry.silentSince[venue];
        delete registry.closed[venue];
        uint256 n = registry.venues.length;
        uint256 i = 0;
        while (registry.venues[i] != venue) i++;
        for (; i + 1 < n; i++) {
            registry.venues[i] = registry.venues[i + 1];
        }
        registry.venues.pop();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Valuation Functions                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev One read of every venue: the total, and each venue's value, whether it is trusted, and its
    /// price time. An empty silent venue contributes a trusted zero. Only the mark calls it, and the mark
    /// writes from these reads, so it refuses to start with less gas than every venue call of the mark can use
    function snapshot(DataTypes.AycRegistry storage registry, mapping(address => uint256) storage marked)
        external
        view
        returns (uint256 total, uint256[] memory values, bool[] memory readable, uint256[] memory updatedAt)
    {
        uint256 n = registry.venues.length;
        _requireGas(_gasTotals(registry, address(0), 0, 0, AYC_NONE_DOUBLED).mark);
        values = new uint256[](n);
        readable = new bool[](n);
        updatedAt = new uint256[](n);
        for (uint256 i = 0; i < n; i++) {
            address venue = registry.venues[i];
            DataTypes.VenueState state;
            (values[i], state, updatedAt[i]) = _valuationState(registry, marked, venue);
            readable[i] = state == DataTypes.VenueState.Trusted;
            total += values[i];
        }
    }

    /// @dev The AYC total, with each nonempty silent venue at its watermark
    function value(DataTypes.AycRegistry storage registry, mapping(address => uint256) storage marked)
        external
        view
        returns (uint256 total)
    {
        return _value(registry, marked);
    }

    /// @dev One sweep for the total, the silent venues, and the frozen sum. A silent venue is frozen
    /// until its freezeWindow ends after the first mark that saw it silent, and before a mark has seen it
    function status(DataTypes.AycRegistry storage registry, mapping(address => uint256) storage marked)
        external
        view
        returns (uint256 total, address[] memory unreadable, uint256 frozenHeld)
    {
        uint256 n = registry.venues.length;
        address[] memory failed = new address[](n);
        uint256 count;
        for (uint256 i = 0; i < n; i++) {
            address venue = registry.venues[i];
            (uint256 live, bool readable) = read(registry, marked, venue);
            total += live;
            if (readable) continue;
            failed[count++] = venue;
            if (_frozen(registry, venue)) frozenHeld += live;
        }
        unreadable = new address[](count);
        for (uint256 i = 0; i < count; i++) {
            unreadable[i] = failed[i];
        }
    }

    function read(DataTypes.AycRegistry storage registry, mapping(address => uint256) storage marked, address venue)
        internal
        view
        returns (uint256 venueValue, bool trusted)
    {
        DataTypes.VenueState state;
        (venueValue, state,) = _valuationState(registry, marked, venue);
        trusted = state == DataTypes.VenueState.Trusted;
    }

    /// @dev An empty venue has no position to value even when its price source stops answering.
    /// This read is for accounting; deployIdle still uses the strict readState admission check.
    function _valuationState(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        address venue
    ) private view returns (uint256 venueValue, DataTypes.VenueState state, uint256 updatedAt) {
        (venueValue, state, updatedAt) = readState(registry, marked, venue);
        if (state == DataTypes.VenueState.Trusted) return (venueValue, state, updatedAt);
        (bool answered, uint256 principal) =
            readWord(venue, BaseAYCAdapter(venue).principal.selector, registry.params[venue].readGas);
        if (answered && principal == 0) return (0, DataTypes.VenueState.Trusted, block.timestamp);
    }

    /// @dev The silence rule, stated once. A future price time is stale. updatedAt is zero when
    /// the venue does not answer
    function readState(
        DataTypes.AycRegistry storage registry,
        mapping(address => uint256) storage marked,
        address venue
    ) internal view returns (uint256 venueValue, DataTypes.VenueState state, uint256 updatedAt) {
        (uint256 live, bool answered) = _answer(venue, registry.params[venue].readGas);
        if (!answered) return (marked[venue], DataTypes.VenueState.Unreadable, 0);

        uint256 time;
        (answered, time) = readWord(venue, BaseAYCAdapter.priceUpdatedAt.selector, registry.params[venue].readGas);
        if (!answered) return (marked[venue], DataTypes.VenueState.Unreadable, 0);
        if (time <= block.timestamp && block.timestamp - time <= registry.params[venue].maxAge) {
            // A zero-cap venue books losses and no gain. Governance closed it because its value
            // is in doubt, so a donation of mispriced shares into it must not lift the price.
            if (registry.params[venue].exposureCap == 0 && live > marked[venue]) live = marked[venue];
            return (live, DataTypes.VenueState.Trusted, time);
        }
        return (marked[venue], DataTypes.VenueState.Stale, time);
    }

    function _value(DataTypes.AycRegistry storage registry, mapping(address => uint256) storage marked)
        private
        view
        returns (uint256 total)
    {
        uint256 n = registry.venues.length;
        for (uint256 i = 0; i < n; i++) {
            address venue = registry.venues[i];
            (uint256 live,) = read(registry, marked, venue);
            total += live;
        }
    }

    /// @dev Stamps a mark that read the venue and returns the time since the previous stamp. Internal, for the mark
    function stampMark(address venue) internal returns (uint256 elapsed) {
        AycStorage storage $ = aycStore();
        elapsed = block.timestamp - $.markedAt[venue];
        $.markedAt[venue] = block.timestamp;
    }

    /// @dev The most gain one mark may book for a venue: its base, the larger of the watermark and the adapter's
    /// principal, at the venue's rate for the elapsed time, which counts at most AYC_GAIN_ELAPSED_CAP. Rounds down.
    /// A principal read that fails counts as zero, so the base falls back to the watermark. Internal, for the mark
    function gainAllowance(address venue, uint256 readGas, uint256 rateBps, uint256 watermark, uint256 elapsed)
        internal
        view
        returns (uint256)
    {
        (bool answered, uint256 principal) = readWord(venue, BaseAYCAdapter(venue).principal.selector, readGas);
        uint256 base = answered ? Math.max(watermark, principal) : watermark;
        return Math.mulDiv(base, rateBps * Math.min(elapsed, AYC_GAIN_ELAPSED_CAP), AYC_GAIN_BPS * AYC_GAIN_YEAR);
    }

    /// @dev The library's own namespace. Internal, so the other libraries that book against the same per-venue
    /// amounts reach it without a call
    function aycStore() internal pure returns (AycStorage storage $) {
        bytes32 location = AYC_STORAGE_LOCATION;
        assembly {
            $.slot := location
        }
    }

    /// @dev The core's USDC, read from the core and not passed in. The two governance doors that
    /// need it are rare, so the call costs gas there and saves the core the bytes of an argument
    function _usdc() private view returns (IERC20) {
        return MetaVifi(address(this)).usdc();
    }

    /// @dev Idle USDC plus every venue at its priced value: the right side of the backing bound
    function _aum(DataTypes.AycRegistry storage registry, mapping(address => uint256) storage marked)
        private
        view
        returns (uint256)
    {
        return _usdc().balanceOf(address(this)) + _value(registry, marked);
    }

    function _frozen(DataTypes.AycRegistry storage registry, address venue) private view returns (bool) {
        uint256 since = registry.silentSince[venue];
        return since == 0 || block.timestamp < since + registry.params[venue].freezeWindow;
    }

    function _answer(address venue, uint256 readGas) private view returns (uint256 live, bool answered) {
        (answered, live) = readWord(venue, BaseAYCAdapter.valuationInUSDC.selector, readGas);
    }

    /// @dev A failed read is "unknown", the same as a reported zero; fund does not cap a pull on
    /// either. It returns type(uint256).max, so the caller's own cap at the venue's value is the
    /// only bound left
    function _withdrawableNow(address venue, uint256 readGas) private view returns (uint256 amount) {
        bool answered;
        (answered, amount) = readWord(venue, BaseAYCAdapter.withdrawableNow.selector, readGas);
        if (!answered) return type(uint256).max;
    }

    /// @dev One uint256 read under the venue's read cap. A revert and a success with less than one word of
    /// return data are both no answer, so no venue can revert its caller through the return decoder
    function readWord(address venue, bytes4 selector, uint256 readGas) internal view returns (bool ok, uint256 word) {
        assembly ("memory-safe") {
            mstore(0, selector)
            ok := staticcall(readGas, venue, 0, 4, 0, 0x20)
            if lt(returndatasize(), 0x20) { ok := 0 }
            if ok { word := mload(0) }
        }
    }
}
