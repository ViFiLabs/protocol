// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {stdToml} from "@forge-std/StdToml.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice Writes the Curator's rebind of a registered currency's proof request as a Safe batch,
/// for when a bank changes its API. The first binding is part of the admission batch
/// (`03_PrepareCurrency`); this is for every one after it.
/// @dev Sends nothing. Refuses a currency the gate does not know, simulates the call as the Curator
/// (the gate exposes no governance getter, so the simulation is what proves the Curator may call
/// it now: a non-member or a delayed member reverts there), and writes
/// `output/safe/<chainId>/<currency>-rebind-proof-request.curator.json`.
///
///   make bind-proof-request ORACLE_GATE=0x... CURRENCY=ngn CHAIN_ID=84532
contract BindProofRequest is ScriptUtils {
    using stdToml for string;

    function run(address gate, string memory currencyConfigPath) external {
        _requireCode(gate, "oracle gate");
        address curator = Deploy.resolveGovernance(_config(), block.chainid).curator;
        string memory toml = _currencyConfig(currencyConfigPath);
        (bytes32 currencyId, DataTypes.RateProofRequestParams memory request) = Deploy.resolveProofRequest(toml);
        require(OracleGate(gate).rate(currencyId) != 0, "currency not registered: admit it first");

        SafeBatch.Call[] memory calls = Deploy.proofRequestCall(OracleGate(gate), currencyId, request);
        vm.prank(curator);
        (bool ok, bytes memory ret) = calls[0].to.call(calls[0].data);
        if (!ok) {
            assembly ("memory-safe") {
                revert(add(ret, 0x20), mload(ret))
            }
        }

        string memory name = toml.readString(".currency.currency_name");
        string memory path = _writeSafeBatch(
            curator,
            string.concat(vm.toLowercase(name), "-rebind-proof-request.curator"),
            string.concat(name, ": rebind proof request"),
            string.concat("Curator rebinds ", name, "'s proof request: OracleGate.bindProofRequest"),
            calls
        );
        console.log("OracleZk:   %s", OracleGate(gate).zk());
        console.log("currency:   %s", vm.toString(currencyId));
        console.log("verifier:   %s", request.verifier);
        console.log("prefix:     %s", request.trustedUrlPrefix);
        console.log("request:    %s", vm.toString(request.parametersHash));
        console.log("batch:      %s", path);
    }
}
