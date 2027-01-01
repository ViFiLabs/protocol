/* ── MUTATION OracleGate #105 ──────────────────────────────
 * @desc:   the staleness test of a print measures the time since the last acceptance instead of the print's own age, so a print older than the longest print age is accepted while the last acceptance is recent.
 * @rules:  acceptedPrintObservedWithinTheLongestAgeAndOneDelayOfAcceptance, pendingDeadlineWithinTheLongestAgeAndOneDelayOfItsSignature
 * @conf:   certora/confs/oracle/OracleGate/valid_state_fixed_clocks.conf
 * @target: src/oracle/OracleGate.sol
 * Was:     (poke, :114) if (block.timestamp - publishedAt > state.guard.tauO) {
 * Now:     if (block.timestamp - state.acceptedAt > state.guard.tauO) {
 * ────────────────────────────────────────────────────────────────────*/
// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {IOracleZk} from "src/interfaces/IOracleZk.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {OracleGateStorage} from "src/oracle/OracleGateStorage.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {UUPSLogic} from "src/utils/UUPSLogic.sol";

/*
  ___                 _       ____       _
 / _ \ _ __ __ _  ___| | ___ / ___| __ _| |_ ___
| | | | '__/ _` |/ __| |/ _ \ |  _ / _` | __/ _ \
| |_| | | | (_| | (__| |  __/ |_| | (_| | ||  __/
 \___/|_|  \__,_|\___|_|\___|\____|\__,_|\__\___|
*/
contract OracleGate is OracleGateStorage, UUPSLogic {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Modifiers Definition                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    modifier onlyGovernance() {
        _onlyGovernance();
        _;
    }

    function _onlyGovernance() internal view {
        (bool immediate,) = IAccessManager(i_governance).canCall(msg.sender, address(this), msg.sig);
        require(immediate, Errors.Oracle__NotAuthorized(msg.sender, msg.sig));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Constructor                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    constructor(address _core) OracleGateStorage(_core) UUPSLogic(_core, DataTypes.UpgradeKind.OracleGate) {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     External functions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IOracleGate
    function initialize(address zkLogic) external initializer {
        _checkLogicId(zkLogic, DataTypes.UpgradeKind.OracleZk);
        s_zk = address(new ERC1967Proxy(zkLogic, abi.encodeCall(IOracleZk.initialize, ())));
    }

    /// @inheritdoc IOracleGate
    function registerCurrency(bytes32 currencyId, uint256 genesisRate, DataTypes.OracleGuardParams calldata limits)
        external
        onlyGovernance
    {
        require(currencyId != bytes32(0), Errors.Oracle__ZeroCurrency());
        require(s_states[currencyId].acceptedRate == 0, Errors.OracleGate__CurrencyAlreadyRegistered(currencyId));
        require(_admitted(genesisRate), Errors.OracleGate__BadGenesisRate());
        _validateGuard(limits);

        s_states[currencyId] = DataTypes.OracleGateState({
            guard: limits,
            // forge-lint: disable-next-line(unsafe-typecast) , genesisRate is below RATE_CEILING, which fits uint128
            acceptedRate: uint128(genesisRate),
            // forge-lint: disable-next-line(unsafe-typecast) , block.timestamp cannot exceed type(uint64).max (year ~586 billion) for the lifetime of this chain
            acceptedAt: uint64(block.timestamp),
            acceptedPublishedAt: 0,
            // forge-lint: disable-next-line(unsafe-typecast) , block.timestamp cannot exceed type(uint64).max (year ~586 billion) for the lifetime of this chain; the + tauM addition is checked uint64 arithmetic
            windowEnd: uint64(block.timestamp) + limits.tauM,
            moveAccumBps: 0,
            pendingRate: 0,
            pendingDeadline: 0,
            pendingPublishedAt: 0,
            pendingChargeWindowEnd: 0,
            pendingChargeBps: 0,
            pendingReset: false
        });
        emit IOracleGate.OracleCurrencyRegistered(currencyId, genesisRate);
        emit IOracleGate.GuardTuned(
            currencyId, limits.bandBps, limits.moveBudgetBps, limits.tauO, limits.tauM, limits.tauStale
        );
    }

    /// @inheritdoc IOracleGate
    function bindProofRequest(bytes32 currencyId, DataTypes.RateProofRequestParams calldata request)
        external
        onlyGovernance
    {
        DataTypes.OracleGateState storage state = _registered(currencyId);
        // A pending print whose delay has passed is already the served rate, so it stays as the live rate.
        // One still inside its delay came from the old request and must never go live, so it is dropped.
        _activate(currencyId, state);
        // A dropped print's proof can still fit the new request, so its signed time stays the order floor.
        if (state.pendingRate != 0) s_droppedPublishedAt[currencyId] = state.pendingPublishedAt;
        _dropPending(state);
        // This gate's own OracleZk validates the request, replaces any earlier one and drops its stored print.
        IOracleZk(s_zk).registerProofRequest(currencyId, request);
    }

    /// @inheritdoc IOracleGate
    function poke(bytes32 currencyId) external returns (bool accepted, uint256 newRate, DataTypes.RejectReason reason) {
        DataTypes.OracleGateState storage state = _registered(currencyId);
        // A pending print whose delay has passed is already the served rate. It becomes the live rate the
        // next print is judged against.
        _activate(currencyId, state);
        (uint256 printRate, uint64 publishedAt) = IOracleZk(s_zk).latestPrint(currencyId);
        if (printRate == 0) return _reject(currencyId, DataTypes.RejectReason.NO_PRINT, 0);
        // One print is judged once; a second poke must not spend the move budget again.
        if (publishedAt <= _lastAcceptedPublishedAt(currencyId, state)) {
            return _reject(currencyId, DataTypes.RejectReason.ALREADY_ACCEPTED, printRate);
        }
        if (block.timestamp - state.acceptedAt > state.guard.tauO) { // MUTATION: the print age measured from the last acceptance
            return _reject(currencyId, DataTypes.RejectReason.STALE_PUBLICATION, printRate);
        }
        // A print outside the admitted rates is refused whole: it is never pending and never live, so the
        // live rate ages as it does for any refused print.
        if (!_admitted(printRate)) return _reject(currencyId, DataTypes.RejectReason.OUT_OF_RANGE, printRate);
        // A Curator reset waits out its own delay. This check sits before the unchanged-print branch, which
        // would otherwise clear it. The refused print stays stored and is judged once the reset is live.
        if (state.pendingReset) return _reject(currencyId, DataTypes.RejectReason.PENDING_RESET, printRate);
        // A print that would replace a pending one is still measured from the live rate. Measured from the
        // pending print instead, a chain of replacements could move the live rate by many bands at once.
        uint256 anchor = state.acceptedRate;
        uint256 deviation = printRate > anchor ? printRate - anchor : anchor - printRate;
        // The band check runs before the mulDiv below, which keeps moveBps bounded for any print.
        if (deviation > Math.mulDiv(anchor, state.guard.bandBps, BPS)) {
            return _reject(currencyId, DataTypes.RejectReason.DEVIATION, printRate);
        }
        uint256 moveBps = Math.mulDiv(deviation, BPS, anchor, Math.Rounding.Ceil);
        uint256 currentAccum = block.timestamp >= state.windowEnd ? 0 : state.moveAccumBps;
        // A replacement first takes the replaced print's charge back, so a window pays once per activation.
        uint256 nextAccum = currentAccum - _pendingChargeInWindow(state) + moveBps;
        // A retune can leave the budget below the movement already spent in this window. A print with
        // no movement still passes and refreshes freshness, so a steady rate keeps the currency fresh.
        // Any move is refused until the window ends, and the spent total is kept until then.
        if (moveBps != 0 && nextAccum > state.guard.moveBudgetBps) {
            return _reject(currencyId, DataTypes.RejectReason.MOVE_BUDGET, printRate);
        }

        _rollWindow(state);
        // forge-lint: disable-next-line(unsafe-typecast) , a nonzero move passed the budget check and a zero move preserves a previously capped sum
        state.moveAccumBps = uint64(nextAccum);
        if (moveBps == 0) {
            // An unchanged rate moves no price, so it refreshes the live rate at once and supersedes any
            // pending print, whose charge was taken back above.
            _clearPending(state);
            // forge-lint: disable-next-line(unsafe-typecast) , block.timestamp cannot exceed type(uint64).max (year ~586 billion) for the lifetime of this chain
            state.acceptedAt = uint64(block.timestamp);
            state.acceptedPublishedAt = publishedAt;
            emit IOracleGate.PrintAccepted(currencyId, printRate, publishedAt, nextAccum, block.timestamp);
            return (true, printRate, DataTypes.RejectReason.NONE);
        }
        // A replacement keeps the first pending print's deadline, so newer prints cannot postpone activation.
        if (state.pendingRate == 0) {
            // forge-lint: disable-next-line(unsafe-typecast) , block.timestamp cannot exceed type(uint64).max (year ~586 billion) for the lifetime of this chain; the + ACTIVATION_DELAY addition is checked uint64 arithmetic
            state.pendingDeadline = uint64(block.timestamp) + ACTIVATION_DELAY;
        }
        // forge-lint: disable-next-line(unsafe-typecast) , the print is below RATE_CEILING, which fits uint128
        state.pendingRate = uint128(printRate);
        state.pendingPublishedAt = publishedAt;
        state.pendingChargeWindowEnd = state.windowEnd;
        // forge-lint: disable-next-line(unsafe-typecast) , moveBps passed the band check, so it is at most BAND_BPS_MAX
        state.pendingChargeBps = uint32(moveBps);
        emit IOracleGate.PrintAccepted(currencyId, printRate, publishedAt, nextAccum, state.pendingDeadline);
        return (true, printRate, DataTypes.RejectReason.NONE);
    }

    /// @inheritdoc IOracleGate
    function approveAnchorReset(bytes32 currencyId, uint256 minPrint, uint256 maxPrint) external onlyGovernance {
        _registered(currencyId);
        require(minPrint <= maxPrint, Errors.OracleGate__ApprovalRangeInverted(minPrint, maxPrint));

        // forge-lint: disable-next-line(unsafe-typecast) , block.timestamp cannot exceed type(uint64).max (year ~586 billion) for the lifetime of this chain
        uint64 approvedAt = uint64(block.timestamp);
        s_resetApprovals[currencyId] =
            DataTypes.OracleResetApproval({minPrint: minPrint, maxPrint: maxPrint, approvedAt: approvedAt});
        emit IOracleGate.AnchorResetApproved(currencyId, minPrint, maxPrint, approvedAt + RESET_APPROVAL_LAPSE);
    }

    /// @inheritdoc IOracleGate
    function resetAnchor(bytes32 currencyId, uint256 minPrint, uint256 maxPrint) external onlyGovernance {
        DataTypes.OracleGateState storage state = _registered(currencyId);
        _requireApproval(currencyId, minPrint, maxPrint);
        (uint256 printRate, uint64 publishedAt) = IOracleZk(s_zk).latestPrint(currencyId);
        require(printRate != 0, Errors.OracleGate__ResetNoPrint(currencyId));
        require(_admitted(printRate), Errors.OracleGate__ResetPrintOutsideAdmittedRates(printRate));
        // The print's own signed time becomes the order key, so it must be newer than any accepted print.
        uint64 floor = _lastAcceptedPublishedAt(currencyId, state);
        require(publishedAt > floor, Errors.OracleGate__ResetPrintNotNewer(publishedAt, floor));
        require(block.timestamp - publishedAt <= state.guard.tauO, Errors.OracleGate__ResetPrintStale(publishedAt));
        require(
            printRate >= minPrint && printRate <= maxPrint,
            Errors.OracleGate__ResetPrintOutOfRange(printRate, minPrint, maxPrint)
        );
        // Measured from the served rate, which a matured pending print already is. A print in band of it
        // goes through poke and its budget instead.
        (uint256 live,) = _live(state);
        uint256 deviation = printRate > live ? printRate - live : live - printRate;
        require(
            deviation > Math.mulDiv(live, state.guard.bandBps, BPS),
            Errors.OracleGate__ResetPrintInBand(printRate, live)
        );

        // The approval is used up once every check has passed, so a second reset needs a new approval.
        delete s_resetApprovals[currencyId];
        _activate(currencyId, state);
        // An ordinary pending print gives its charge back first. The reset then holds the whole budget of
        // the current window, so no ordinary print moves the rate before that window ends. It records no
        // charge of its own, so a replacement or a rebind gives nothing back.
        _dropPending(state);
        uint256 spent = block.timestamp >= state.windowEnd ? 0 : state.moveAccumBps;
        _rollWindow(state);
        // forge-lint: disable-next-line(unsafe-typecast) , both terms fit uint64: a stored total and a guard value
        state.moveAccumBps = uint64(Math.max(spent, state.guard.moveBudgetBps));
        // forge-lint: disable-next-line(unsafe-typecast) , the print is below RATE_CEILING, which fits uint128
        state.pendingRate = uint128(printRate);
        // A reset never inherits a replaced print's deadline: it waits a full delay of its own.
        // forge-lint: disable-next-line(unsafe-typecast) , block.timestamp cannot exceed type(uint64).max (year ~586 billion) for the lifetime of this chain; the + ACTIVATION_DELAY addition is checked uint64 arithmetic
        state.pendingDeadline = uint64(block.timestamp) + ACTIVATION_DELAY;
        state.pendingPublishedAt = publishedAt;
        state.pendingReset = true;
        emit IOracleGate.AnchorReset(currencyId, printRate, publishedAt);
    }

    /// @inheritdoc IOracleGate
    function setGuard(bytes32 currencyId, DataTypes.OracleGuardParams calldata limits) external onlyGovernance {
        _setGuard(currencyId, limits);
    }

    /// @inheritdoc IOracleGate
    function setBandBps(bytes32 currencyId, uint64 bandBps) external onlyGovernance {
        DataTypes.OracleGuardParams memory limits = _registered(currencyId).guard;
        limits.bandBps = bandBps;
        _setGuard(currencyId, limits);
    }

    /// @inheritdoc IOracleGate
    function setMoveBudgetBps(bytes32 currencyId, uint64 moveBudgetBps) external onlyGovernance {
        DataTypes.OracleGuardParams memory limits = _registered(currencyId).guard;
        limits.moveBudgetBps = moveBudgetBps;
        _setGuard(currencyId, limits);
    }

    /// @inheritdoc IOracleGate
    function setTauO(bytes32 currencyId, uint64 tauO) external onlyGovernance {
        DataTypes.OracleGuardParams memory limits = _registered(currencyId).guard;
        limits.tauO = tauO;
        _setGuard(currencyId, limits);
    }

    /// @inheritdoc IOracleGate
    function setTauM(bytes32 currencyId, uint64 tauM) external onlyGovernance {
        DataTypes.OracleGuardParams memory limits = _registered(currencyId).guard;
        limits.tauM = tauM;
        _setGuard(currencyId, limits);
    }

    /// @inheritdoc IOracleGate
    function setTauStale(bytes32 currencyId, uint64 tauStale) external onlyGovernance {
        DataTypes.OracleGuardParams memory limits = _registered(currencyId).guard;
        limits.tauStale = tauStale;
        _setGuard(currencyId, limits);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Getter functions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IRateSource
    function rate(bytes32 currencyId) external view returns (uint256 value) {
        (value,) = _live(s_states[currencyId]);
    }

    /// @inheritdoc IRateSource
    function isStale(bytes32 currencyId) external view returns (bool) {
        DataTypes.OracleGateState storage state = s_states[currencyId];
        (, uint256 liveAt) = _live(state);
        return block.timestamp - liveAt > state.guard.tauStale;
    }

    /// @inheritdoc IRateSource
    function isPending(bytes32 currencyId) external view returns (bool) {
        return s_states[currencyId].pendingRate != 0;
    }

    /// @inheritdoc IOracleGate
    function lastAcceptedPublishedAt(bytes32 currencyId) external view returns (uint64) {
        return _lastAcceptedPublishedAt(currencyId, s_states[currencyId]);
    }

    /// @inheritdoc IOracleGate
    function currencyState(bytes32 currencyId) external view returns (DataTypes.OracleGateState memory) {
        return s_states[currencyId];
    }

    /// @inheritdoc IOracleGate
    function resetApproval(bytes32 currencyId) external view returns (DataTypes.OracleResetApproval memory) {
        return s_resetApprovals[currencyId];
    }

    /// @inheritdoc IOracleGate
    function zk() external view returns (address) {
        return s_zk;
    }

    /// @inheritdoc IOracleGate
    function isBound(bytes32 currencyId) external view returns (bool) {
        (address verifier,,) = IOracleZk(s_zk).proofRequests(currencyId);
        return verifier != address(0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Internal helpers                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _setGuard(bytes32 currencyId, DataTypes.OracleGuardParams memory limits) internal {
        DataTypes.OracleGateState storage state = _registered(currencyId);
        _validateGuard(limits);
        // End an expired window under the old duration before a retune can change future windows.
        if (block.timestamp >= state.windowEnd) {
            _rollWindow(state);
            state.moveAccumBps = 0;
        }
        state.guard = limits;
        emit IOracleGate.GuardTuned(
            currencyId, limits.bandBps, limits.moveBudgetBps, limits.tauO, limits.tauM, limits.tauStale
        );
    }

    /// @dev Reverts unless the Guardian's approval of this currency stands, has not lapsed and names exactly
    /// this range.
    function _requireApproval(bytes32 currencyId, uint256 minPrint, uint256 maxPrint) internal view {
        DataTypes.OracleResetApproval storage approval = s_resetApprovals[currencyId];
        uint64 approvedAt = approval.approvedAt;
        require(approvedAt != 0, Errors.OracleGate__ResetNotApproved(currencyId));
        require(
            block.timestamp - approvedAt < RESET_APPROVAL_LAPSE,
            Errors.OracleGate__ResetApprovalExpired(currencyId, approvedAt)
        );
        uint256 approvedMin = approval.minPrint;
        uint256 approvedMax = approval.maxPrint;
        require(
            approvedMin == minPrint && approvedMax == maxPrint,
            Errors.OracleGate__ResetApprovalRangeMismatch(currencyId, approvedMin, approvedMax)
        );
    }

    /// @dev Advances an expired window to the one containing now, in whole tauM steps.
    function _rollWindow(DataTypes.OracleGateState storage state) internal {
        uint64 windowEnd = state.windowEnd;
        if (block.timestamp < windowEnd) return;
        uint256 windows = (block.timestamp - windowEnd) / state.guard.tauM + 1;
        // forge-lint: disable-next-line(unsafe-typecast) , the new end is at most one tauM past block.timestamp
        state.windowEnd = windowEnd + uint64(windows * state.guard.tauM);
    }

    /// @dev Makes a pending print whose delay has passed the live rate. It went live at its deadline, which
    /// is what the views already served, so the clock starts there.
    function _activate(bytes32 currencyId, DataTypes.OracleGateState storage state) internal {
        uint128 pendingRate = state.pendingRate;
        if (pendingRate == 0 || block.timestamp < state.pendingDeadline) return;
        uint64 publishedAt = state.pendingPublishedAt;
        state.acceptedRate = pendingRate;
        state.acceptedAt = state.pendingDeadline;
        state.acceptedPublishedAt = publishedAt;
        _clearPending(state);
        emit IOracleGate.PrintActivated(currencyId, pendingRate, publishedAt);
    }

    /// @dev Drops a pending print and takes its charge back out of the window that holds it.
    function _dropPending(DataTypes.OracleGateState storage state) internal {
        if (state.pendingRate == 0) return;
        // forge-lint: disable-next-line(unsafe-typecast) , the charge sits inside the current window's total, so the difference fits
        state.moveAccumBps = uint64(state.moveAccumBps - _pendingChargeInWindow(state));
        _clearPending(state);
    }

    function _clearPending(DataTypes.OracleGateState storage state) internal {
        state.pendingRate = 0;
        state.pendingDeadline = 0;
        state.pendingPublishedAt = 0;
        state.pendingChargeWindowEnd = 0;
        state.pendingChargeBps = 0;
        state.pendingReset = false;
    }

    /// @dev The pending print's charge while the window it was charged to is still open, else zero. Once
    /// that window has ended the charge is not in the current total, so nothing is taken back.
    function _pendingChargeInWindow(DataTypes.OracleGateState storage state) internal view returns (uint256) {
        if (state.pendingRate == 0 || block.timestamp >= state.windowEnd) return 0;
        return state.pendingChargeWindowEnd == state.windowEnd ? state.pendingChargeBps : 0;
    }

    /// @dev The served rate and when it went live: a pending print once its delay has passed, which no poke
    /// may have committed yet, otherwise the stored live rate.
    function _live(DataTypes.OracleGateState storage state) internal view returns (uint256, uint256) {
        uint256 pendingRate = state.pendingRate;
        if (pendingRate != 0 && block.timestamp >= state.pendingDeadline) return (pendingRate, state.pendingDeadline);
        return (state.acceptedRate, state.acceptedAt);
    }

    /// @dev The signed time of the newest print the gate has accepted. A pending print is always newer
    /// than the live one, so it sets the floor while it waits. A print a rebind dropped still counts.
    function _lastAcceptedPublishedAt(bytes32 currencyId, DataTypes.OracleGateState storage state)
        internal
        view
        returns (uint64)
    {
        uint64 kept = state.pendingRate != 0 ? state.pendingPublishedAt : state.acceptedPublishedAt;
        uint64 dropped = s_droppedPublishedAt[currencyId];
        return kept > dropped ? kept : dropped;
    }

    /// @dev True when the rate lies strictly between RATE_FLOOR and RATE_CEILING.
    function _admitted(uint256 rateWad) internal pure returns (bool) {
        return rateWad > RATE_FLOOR && rateWad < RATE_CEILING;
    }

    /// @dev Emits the rejection and returns poke's result for it: not accepted, zero rate.
    function _reject(bytes32 currencyId, DataTypes.RejectReason reason, uint256 offeredRate)
        internal
        returns (bool, uint256, DataTypes.RejectReason)
    {
        emit IOracleGate.PrintRejected(currencyId, reason, offeredRate);
        return (false, 0, reason);
    }

    /// @dev Returns the currency's state, reverting if it is not registered.
    function _registered(bytes32 currencyId) internal view returns (DataTypes.OracleGateState storage state) {
        state = s_states[currencyId];
        require(state.acceptedRate != 0, Errors.OracleGate__CurrencyNotRegistered(currencyId));
    }
}
