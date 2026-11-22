// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IAccessManager} from "@openzeppelin/contracts/access/manager/IAccessManager.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {IOracleZk} from "src/interfaces/IOracleZk.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {OracleGateStorage} from "src/oracle/OracleGateStorage.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/*
  ___                 _       ____       _
 / _ \ _ __ __ _  ___| | ___ / ___| __ _| |_ ___
| | | | '__/ _` |/ __| |/ _ \ |  _ / _` | __/ _ \
| |_| | | | (_| | (__| |  __/ |_| | (_| | ||  __/
 \___/|_|  \__,_|\___|_|\___|\____|\__,_|\__\___|
*/
contract OracleGate is OracleGateStorage {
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

    constructor(address _governance) OracleGateStorage(_governance) {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     External functions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IOracleGate
    function registerCurrency(bytes32 currencyId, uint256 genesisRate, DataTypes.OracleGuardParams calldata limits)
        external
        onlyGovernance
    {
        require(currencyId != bytes32(0), Errors.Oracle__ZeroCurrency());
        require(s_states[currencyId].acceptedRate == 0, Errors.OracleGate__CurrencyAlreadyRegistered(currencyId));
        require(genesisRate != 0 && genesisRate <= type(uint128).max, Errors.OracleGate__BadGenesisRate());
        _validateGuard(limits);

        s_states[currencyId] = DataTypes.OracleGateState({
            guard: limits,
            // forge-lint: disable-next-line(unsafe-typecast) , genesisRate <= type(uint128).max was checked above
            acceptedRate: uint128(genesisRate),
            // forge-lint: disable-next-line(unsafe-typecast) , block.timestamp cannot exceed type(uint64).max (year ~586 billion) for the lifetime of this chain
            acceptedAt: uint64(block.timestamp),
            acceptedPublishedAt: 0,
            // forge-lint: disable-next-line(unsafe-typecast) , block.timestamp cannot exceed type(uint64).max (year ~586 billion) for the lifetime of this chain; the + tauM addition is checked uint64 arithmetic
            windowEnd: uint64(block.timestamp) + limits.tauM,
            moveAccumBps: 0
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
        _registered(currencyId);
        // This gate's own OracleZk validates the request and replaces any earlier one.
        IOracleZk(i_zk).registerProofRequest(currencyId, request);
    }

    /// @inheritdoc IOracleGate
    function poke(bytes32 currencyId) external returns (bool accepted, uint256 newRate, DataTypes.RejectReason reason) {
        DataTypes.OracleGateState storage state = _registered(currencyId);
        (uint256 printRate, uint64 publishedAt) = IOracleZk(i_zk).latestPrint(currencyId);
        if (printRate == 0) return _reject(currencyId, DataTypes.RejectReason.NO_PRINT, 0);
        // One print is judged once; a second poke must not spend the move budget again.
        if (publishedAt <= state.acceptedPublishedAt) {
            return _reject(currencyId, DataTypes.RejectReason.ALREADY_ACCEPTED, printRate);
        }
        if (block.timestamp - publishedAt > state.guard.tauO) {
            return _reject(currencyId, DataTypes.RejectReason.STALE_PUBLICATION, printRate);
        }
        uint256 anchor = state.acceptedRate;
        uint256 deviation = printRate > anchor ? printRate - anchor : anchor - printRate;
        // The band check runs before the mulDiv below, which keeps moveBps bounded for any print.
        if (deviation > Math.mulDiv(anchor, state.guard.bandBps, BPS)) {
            return _reject(currencyId, DataTypes.RejectReason.DEVIATION, printRate);
        }
        uint256 moveBps = Math.mulDiv(deviation, BPS, anchor, Math.Rounding.Ceil);
        uint256 currentAccum = block.timestamp >= state.windowEnd ? 0 : state.moveAccumBps;
        uint256 nextAccum = currentAccum + moveBps;
        // A retune can leave the budget below the movement already spent in this window. A print with
        // no movement still passes and refreshes freshness, so a steady rate keeps the currency fresh.
        // Any move is refused until the window ends, and the spent total is kept until then.
        if (moveBps != 0 && nextAccum > state.guard.moveBudgetBps) {
            return _reject(currencyId, DataTypes.RejectReason.MOVE_BUDGET, printRate);
        }

        _rollWindow(state);
        // forge-lint: disable-next-line(unsafe-typecast) , a nonzero move passed the budget check and a zero move preserves a previously capped sum
        state.moveAccumBps = uint64(nextAccum);
        // forge-lint: disable-next-line(unsafe-typecast) , OracleZk publishes only rates that fit uint128
        state.acceptedRate = uint128(printRate);
        // forge-lint: disable-next-line(unsafe-typecast) , block.timestamp cannot exceed type(uint64).max (year ~586 billion) for the lifetime of this chain
        state.acceptedAt = uint64(block.timestamp);
        state.acceptedPublishedAt = publishedAt;
        emit IOracleGate.PrintAccepted(currencyId, printRate, publishedAt, nextAccum);
        return (true, printRate, DataTypes.RejectReason.NONE);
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
    function rate(bytes32 currencyId) external view returns (uint256) {
        return s_states[currencyId].acceptedRate;
    }

    /// @inheritdoc IRateSource
    function isStale(bytes32 currencyId) external view returns (bool) {
        DataTypes.OracleGateState storage state = s_states[currencyId];
        return block.timestamp - state.acceptedAt > state.guard.tauStale;
    }

    /// @inheritdoc IOracleGate
    function currencyState(bytes32 currencyId) external view returns (DataTypes.OracleGateState memory) {
        return s_states[currencyId];
    }

    /// @inheritdoc IOracleGate
    function zk() external view returns (address) {
        return i_zk;
    }

    /// @inheritdoc IOracleGate
    function isBound(bytes32 currencyId) external view returns (bool) {
        (address verifier,,) = IOracleZk(i_zk).proofRequests(currencyId);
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

    /// @dev Advances an expired window to the one containing now, in whole tauM steps.
    function _rollWindow(DataTypes.OracleGateState storage state) internal {
        uint64 windowEnd = state.windowEnd;
        if (block.timestamp < windowEnd) return;
        uint256 windows = (block.timestamp - windowEnd) / state.guard.tauM + 1;
        // forge-lint: disable-next-line(unsafe-typecast) , the new end is at most one tauM past block.timestamp
        state.windowEnd = windowEnd + uint64(windows * state.guard.tauM);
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
