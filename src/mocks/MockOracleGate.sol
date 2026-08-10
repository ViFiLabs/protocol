// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IOracleGate} from "src/interfaces/IOracleGate.sol";

/// @notice TESTNET-ONLY permissive OracleGate stub; never deploy to mainnet.
/// @dev #40 replaces this steerable stub with the production acceptance logic.
contract MockOracleGate is IOracleGate {
    uint256 public nextRate;
    bool public acceptNext = true;
    RejectReason public rejectReason = RejectReason.NO_PRINT;

    function setNextRate(uint256 _nextRate) external {
        nextRate = _nextRate;
    }

    function setVerdict(bool _acceptNext, RejectReason _rejectReason) external {
        acceptNext = _acceptNext;
        rejectReason = _rejectReason;
    }

    function poke() external view returns (bool accepted, uint256 newRate, RejectReason reason) {
        if (acceptNext) return (true, nextRate, RejectReason.NONE);
        reason = rejectReason == RejectReason.NONE ? RejectReason.NO_PRINT : rejectReason;
        return (false, nextRate, reason);
    }
}
