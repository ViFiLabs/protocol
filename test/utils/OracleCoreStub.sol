// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";

/// @dev The three reads the oracle contracts make of their core, for a suite that needs a gate and no core.
contract OracleCoreStub {
    address public immutable governance;
    address public immutable upgrader;
    IPoolManager public constant poolManager = IPoolManager(Addresses.POOL_MANAGER);

    constructor(address governance_, address upgrader_) {
        governance = governance_;
        upgrader = upgrader_;
    }
}

/// @dev Builds the pair from its own account. The caller spends one nonce, as on a single contract, so the contracts
/// it deploys afterwards keep their addresses and their token order.
contract OracleGateBuilder {
    OracleGate public immutable gate;

    constructor(address governance) {
        gate = Deploy.oracleGate(address(new OracleCoreStub(governance, msg.sender)));
    }
}

/// @dev The gate and OracleZk behind their proxies, built by the deploy helper over a stand-in core whose upgrader
/// is the calling contract.
function newOracleGate(address governance) returns (OracleGate) {
    return new OracleGateBuilder(governance).gate();
}
