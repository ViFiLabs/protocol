// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";
import {OracleGate} from "src/OracleGate.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The Curator binds a registered currency's proof source, once the feeder's request exists.
/// From then on, every new rate must carry a valid zk proof from that source.
/// @dev Once per currency and permanent: `OracleZk` refuses a second binding. An immediate Curator
/// call, like `RegisterOracle`. The gate refuses an unregistered currency in simulation.
contract BindOracleSource is ScriptUtils {
    function run(address gate, string memory currencyConfigPath) external {
        address curator = Deploy.resolveGovernance(_config()).curator;
        _requireSigner(curator, "curator");
        _requireCode(gate, "oracle gate");
        (bytes32 currencyId, DataTypes.OracleSource memory source) =
            Deploy.resolveOracleSource(_currencyConfig(currencyConfigPath));

        vm.startBroadcast(curator);
        Deploy.bindOracleSource(OracleGate(gate), currencyId, source);
        vm.stopBroadcast();

        console.log("OracleZk:   %s", OracleGate(gate).zk());
        console.log("currency:   %s", vm.toString(currencyId));
        console.log("verifier:   %s", source.verifier);
        console.log("prefix:     %s", source.trustedUrlPrefix);
        console.log("request:    %s", vm.toString(source.parametersHash));
    }
}
