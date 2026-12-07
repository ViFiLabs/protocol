// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

/// @dev The largest source age a proof request may carry. Equal to the gate's longest tauStale: a source
/// observation older than a currency may stay stale is not a freshness policy, and a value in
/// milliseconds or years is a typo. Declared once here so deploy scripts can read it as well.
uint64 constant ORACLE_MAX_SOURCE_AGE_LIMIT = 14 days;

abstract contract OracleZkStorage {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Constant Variables                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    /// @notice The largest maxSourceAge a proof request may carry, seconds
    uint64 public constant MAX_SOURCE_AGE_LIMIT = ORACLE_MAX_SOURCE_AGE_LIMIT;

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
