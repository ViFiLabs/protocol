// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

/// @notice Deploy the chain's one OracleGate (and, through it, its OracleZk) and bind every
/// Curator door. Once per chain; each currency is then admitted by `RegisterOracle`.
/// @dev The gate uses the core's own governance, read off `metaVifi`, so the two cannot disagree.
/// The binding is the Admin's, so the signer must be `[governance].admin`.
contract DeployOracleGate is ScriptUtils {
    function run(address metaVifi) external returns (OracleGate gate) {
        address admin = Deploy.resolveGovernance(_config()).admin;
        _requireSigner(admin, "admin");
        _requireCode(metaVifi, "metavifi");
        address governance = MetaVifi(metaVifi).governance();

        vm.startBroadcast(admin);
        gate = Deploy.oracleGate(governance);
        Deploy.bindOracleGate(VifiGovernance(governance), address(gate));
        vm.stopBroadcast();

        console.log("VifiGovernance: %s", governance);
        console.log("OracleGate:     %s", address(gate));
        console.log("OracleZk:       %s", gate.zk());
    }
}
