// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The Curator binds or replaces a registered currency's proof request from its currency file.
/// From then on, every new rate must carry a valid zk proof of that exact request.
/// @dev Run it again to rebind when a bank changes its API. An immediate Curator call, like
/// `RegisterOracle`. The gate refuses an unregistered currency in simulation.
contract BindProofRequest is ScriptUtils {
    function run(address gate, string memory currencyConfigPath) external {
        address curator = Deploy.resolveGovernance(_config(), block.chainid).curator;
        _requireSigner(curator, "curator");
        _requireCode(gate, "oracle gate");
        (bytes32 currencyId, DataTypes.RateProofRequestParams memory request) =
            Deploy.resolveProofRequest(_currencyConfig(currencyConfigPath));

        vm.startBroadcast(curator);
        Deploy.bindProofRequest(OracleGate(gate), currencyId, request);
        vm.stopBroadcast();

        console.log("OracleZk:   %s", OracleGate(gate).zk());
        console.log("currency:   %s", vm.toString(currencyId));
        console.log("verifier:   %s", request.verifier);
        console.log("prefix:     %s", request.trustedUrlPrefix);
        console.log("request:    %s", vm.toString(request.parametersHash));
    }
}
