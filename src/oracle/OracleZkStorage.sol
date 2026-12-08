// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

/// @dev The longest tauStale the gate allows. A source observation older than a currency may stay stale is not
/// a freshness policy, so it is also the largest source age a proof request may carry, and a value in
/// milliseconds or years is a typo. Declared once here so the gate and the deploy scripts read the same value.
uint64 constant ORACLE_TAU_STALE_MAX = 14 days;

/// @dev The shortest source age a proof request may carry. Dates have a one-day resolution, so a shorter age
/// refuses almost every honest proof, and an age written in days instead of seconds falls under it.
uint64 constant ORACLE_MIN_SOURCE_AGE = 1 days;

abstract contract OracleZkStorage {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Constant Variables                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    /// @notice The smallest and largest maxSourceAge a proof request may carry, seconds
    uint64 public constant MIN_SOURCE_AGE = ORACLE_MIN_SOURCE_AGE;
    uint64 public constant MAX_SOURCE_AGE_LIMIT = ORACLE_TAU_STALE_MAX;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                            Storage Variables                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    address internal immutable i_gate;
    mapping(bytes32 currencyId => DataTypes.RateProofRequestParams request) internal s_proofRequests;
    mapping(bytes32 currencyId => DataTypes.OraclePrint print) internal s_prints;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                               Constructor                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    /// @dev The deploying OracleGate is the only registrar and the gate every print is judged by.
    constructor() {
        i_gate = msg.sender;
    }
}
