// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {LockHarness} from "test/utils/LockHarness.sol";

/// @notice Adversarial gate that re-enters Core while its poke call is active.
contract ReentrantOracleGate is IOracleGate {
    enum Attack {
        NONE,
        NESTED_POKE,
        SESSION_INTERIOR
    }

    LockHarness internal immutable i_core;
    bytes32 internal immutable i_ccy;
    Attack public attack;
    uint256 public nextRate;
    bytes4 public observedRevertSelector;

    constructor(LockHarness core, bytes32 ccy) {
        i_core = core;
        i_ccy = ccy;
    }

    function setAttack(Attack _attack) external {
        attack = _attack;
    }

    function setNextRate(uint256 _nextRate) external {
        nextRate = _nextRate;
    }

    function poke() external returns (bool accepted, uint256 newRate, RejectReason reason) {
        bytes memory callData;
        if (attack == Attack.NESTED_POKE) {
            callData = abi.encodeCall(i_core.poke, (i_ccy));
        } else if (attack == Attack.SESSION_INTERIOR) {
            callData = abi.encodeCall(i_core.mint, (i_ccy, address(this), 1));
        }

        if (callData.length != 0) {
            (bool ok, bytes memory result) = address(i_core).call(callData);
            if (!ok && result.length >= 4) {
                observedRevertSelector = bytes4(result);
            }
        }
        return (true, nextRate, RejectReason.NONE);
    }
}

/// @notice Adversarial gate that fails its external read/call outright.
contract RevertingOracleGate is IOracleGate {
    error GateReadFailed();

    function poke() external pure returns (bool, uint256, RejectReason) {
        revert GateReadFailed();
    }
}

/// @notice Adversarial raw-return gate for malformed ABI reply postures.
contract MalformedOracleGate {
    enum Reply {
        EMPTY,
        SHORT,
        NONCANONICAL_BOOL,
        OVERSIZED,
        RETURN_BOMB,
        ACCEPTED_INVALID_REASON
    }

    Reply public reply;

    function setReply(Reply _reply) external {
        reply = _reply;
    }

    fallback() external {
        Reply selected = reply;
        uint256 length = selected == Reply.EMPTY
            ? 0
            : selected == Reply.SHORT
                ? 64
                : selected == Reply.OVERSIZED ? 128 : selected == Reply.RETURN_BOMB ? 1_048_576 : 96;
        bytes memory result = new bytes(length);
        assembly ("memory-safe") {
            let ptr := add(result, 0x20)
            switch selected
            case 2 { mstore(ptr, 2) }
            case 5 {
                mstore(ptr, 1)
                mstore(add(ptr, 0x20), 19000000000000000000)
                mstore(add(ptr, 0x40), 7)
            }
            return(ptr, length)
        }
    }
}
