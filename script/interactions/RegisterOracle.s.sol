// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";

/// @notice The Curator admits one currency to the chain's OracleGate at its genesis rate, from its
/// `[zk_oracle]` table. The genesis rate is a governance decision and needs no proof or request JSON;
/// `BindProofRequest` binds the proof request next.
/// @dev An immediate call, like `createCurrency` and `setAdapter`: the signer must hold the Curator
/// role with no execution delay. The gate refuses anyone else, and a currency it already admitted,
/// in simulation before any broadcast.
contract RegisterOracle is ScriptUtils {
    function run(address gate, string memory currencyConfigPath) external {
        address curator = Deploy.resolveGovernance(_config()).curator;
        _requireSigner(curator, "curator");
        _requireCode(gate, "oracle gate");
        Deploy.ZkOracleParams memory params = Deploy.resolveZkOracle(_currencyConfig(currencyConfigPath));

        vm.startBroadcast(curator);
        Deploy.registerOracle(OracleGate(gate), params);
        vm.stopBroadcast();

        console.log("OracleGate: %s", gate);
        console.log("OracleZk: %s", OracleGate(gate).zk());
        console.log("admitted: %s", vm.toString(params.currencyId));
    }
}
