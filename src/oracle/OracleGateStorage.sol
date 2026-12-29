// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";
import {ORACLE_TAU_STALE_MAX} from "src/oracle/OracleZkStorage.sol";

/// @dev The gate's activation delay, declared once here so deploy scripts can read it as well.
uint64 constant ORACLE_ACTIVATION_DELAY = 1 hours;

/// @dev The admitted rate range, fiat per USD in WAD, both bounds exclusive. Declared once here so deploy
/// scripts can read it as well.
uint256 constant ORACLE_RATE_FLOOR = 1e18;
uint256 constant ORACLE_RATE_CEILING = 100_000e18;

abstract contract OracleGateStorage is IOracleGate {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Constant Variables                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    /// @notice The range the Curator may set for one print's band
    uint64 public constant BAND_BPS_MIN = 50; // 0.5%
    uint64 public constant BAND_BPS_MAX = 2500; // 25%

    /// @notice The range the Curator may set for the move budget per window
    uint64 public constant MOVE_BPS_MIN = 500; // 5%
    uint64 public constant MOVE_BPS_MAX = 5000; // 50%

    /// @notice The range the Curator may set for a print's maximum observation age
    uint64 public constant TAU_O_MIN = 1 hours;
    uint64 public constant TAU_O_MAX = 72 hours;

    /// @notice The range the Curator may set for the move window's length
    uint64 public constant TAU_M_MIN = 6 hours;
    uint64 public constant TAU_M_MAX = 7 days;

    /// @notice The range the Curator may set for the live age after which a rate is stale
    uint64 public constant TAU_STALE_MIN = 24 hours;
    uint64 public constant TAU_STALE_MAX = ORACLE_TAU_STALE_MAX;

    /// @notice How long an accepted print waits before the gate serves it as the live rate
    uint64 public constant ACTIVATION_DELAY = ORACLE_ACTIVATION_DELAY;

    /// @notice The rates the gate admits, fiat per USD in WAD. Both bounds are exclusive: a rate must lie
    /// strictly between them
    uint256 public constant RATE_FLOOR = ORACLE_RATE_FLOOR;
    uint256 public constant RATE_CEILING = ORACLE_RATE_CEILING;

    /// @notice How long the Guardian's approval of an anchor reset stays usable
    /// @dev The same seven days as the Guardian's termination co-sign. It is longer than the Curator's
    /// longest execution delay, so an approval given when a delayed reset is scheduled still stands when it
    /// executes
    uint64 public constant RESET_APPROVAL_LAPSE = 7 days;

    uint256 internal constant BPS = 10_000;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Storage Variables                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    address internal immutable i_governance;
    address internal immutable i_zk;
    mapping(bytes32 currencyId => DataTypes.OracleGateState state) internal s_states;
    mapping(bytes32 currencyId => DataTypes.OracleResetApproval approval) internal s_resetApprovals;
    /// @dev The signed time of the newest pending print a rebind has dropped; zero until one is dropped.
    mapping(bytes32 currencyId => uint64 publishedAt) internal s_droppedPublishedAt;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Constructor                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    /// @dev Deploys the chain's OracleZk, so each contract holds the other as an immutable.
    constructor(address _governance) {
        require(_governance.code.length != 0, Errors.Oracle__InvalidDependency(_governance));
        i_governance = _governance;
        i_zk = address(new OracleZk());
    }

    /// @dev Checks the guard ranges, timing, and whether the budget covers the band.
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
        require(limits.bandBps <= limits.moveBudgetBps, Errors.OracleGate__BandAboveMoveBudget());
    }
}
