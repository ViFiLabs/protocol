// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {DataTypes} from "src/utils/DataTypes.sol";

abstract contract OracleZkStorage {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Constant Variables                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/
    uint64 internal constant LONGEST_SOURCE_GAP = 5 days; // longest run between two observation dates in two years of Central Bank of Nigeria rates
    uint64 internal constant SOURCE_PUBLICATION_LAG = 1 days; // allowance for the source to publish after the date it names
    uint64 internal constant SOURCE_AGE_MARGIN = 1 days; // room for a longer holiday run than the history holds

    /// @notice The oldest source observation a print may carry, measured from 00:00 UTC of the observation
    /// date to the block that publishes it or judges it
    uint64 public constant MAX_SOURCE_AGE = LONGEST_SOURCE_GAP + SOURCE_PUBLICATION_LAG + SOURCE_AGE_MARGIN;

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
