// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";

/// @dev The three reads the oracle contracts make of their core, for a suite that needs a gate and no core. The
/// account that creates it is its upgrader.
contract OracleCoreStub {
    address public immutable governance;
    address public immutable upgrader;
    IPoolManager public constant poolManager = IPoolManager(Addresses.POOL_MANAGER);

    constructor(address governance_) {
        governance = governance_;
        upgrader = msg.sender;
    }
}

/// @dev The gate and OracleZk behind their proxies, built by the deploy helper over a stand-in core whose upgrader
/// is the calling contract.
function newOracleGate(address governance) returns (OracleGate) {
    return Deploy.oracleGate(address(new OracleCoreStub(governance)));
}
