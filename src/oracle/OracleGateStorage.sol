// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";

abstract contract OracleGateStorage is IOracleGate {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Constant Variables                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    uint64 public constant BAND_BPS_MIN = 50; // 0.5%
    uint64 public constant BAND_BPS_MAX = 2500; // 25%

    /// @dev The move budget bounds cumulative poison, not single prints; its floor keeps
    /// a poisoned feed from leaning on many tiny steps.
    uint64 public constant MOVE_BPS_MIN = 500; // 5%
    uint64 public constant MOVE_BPS_MAX = 5000; // 50%

    /// @dev A print older than a day is already yesterday's observation; older than three
    /// days it is not an observation of the market the corridor is sized against.
    uint64 public constant TAU_O_MIN = 1 hours;
    uint64 public constant TAU_O_MAX = 72 hours;

    /// @dev The move window's own clock, decoupled from the settlement epoch by canon:
    /// short enough that walked poison is bounded per day, long enough that honest
    /// volatility does not exhaust the budget on ordinary days.
    uint64 public constant TAU_M_MIN = 6 hours;
    uint64 public constant TAU_M_MAX = 7 days;

    /// @dev The staleness bound follows the oracle policy range: below
    /// a day it rejects a weekend-quiet but honest feed, past a fortnight it stops being a
    /// staleness check at all.
    uint64 public constant TAU_STALE_MIN = 24 hours;
    uint64 public constant TAU_STALE_MAX = 14 days;

    uint256 internal constant BPS = 10_000;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Storage Variables                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    address internal immutable i_governance;
    address internal immutable i_zk;
    mapping(bytes32 currencyId => DataTypes.OracleGateState state) internal s_states;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Constructor                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    /// @dev Deploys the chain's OracleZk, so each contract holds the other as an immutable.
    constructor(address _governance) {
        require(_governance.code.length != 0, Errors.Oracle__InvalidDependency(_governance));
        i_governance = _governance;
        i_zk = address(new OracleZk());
    }

    function _validateGuard(DataTypes.OracleGuardParams memory limits) internal pure {
        require(limits.bandBps >= BAND_BPS_MIN && limits.bandBps <= BAND_BPS_MAX, Errors.OracleGate__BandOutOfRange());
        require(
            limits.moveBudgetBps >= MOVE_BPS_MIN && limits.moveBudgetBps <= MOVE_BPS_MAX,
            Errors.OracleGate__MoveBudgetOutOfRange()
        );
        require(limits.tauO >= TAU_O_MIN && limits.tauO <= TAU_O_MAX, Errors.OracleGate__TauOOutOfRange());
        require(limits.tauM >= TAU_M_MIN && limits.tauM <= TAU_M_MAX, Errors.OracleGate__TauMOutOfRange());
        require(
            limits.tauStale >= TAU_STALE_MIN && limits.tauStale <= TAU_STALE_MAX,
            Errors.OracleGate__TauStaleOutOfRange()
        );
        require(limits.tauStale > limits.tauO, Errors.OracleGate__IncoherentTiming());
    }
}
