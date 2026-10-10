// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {Claims} from "@reclaim/Claims.sol";
import {Reclaim} from "@reclaim/Reclaim.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Publishes a rate to `OracleZk` with a hand-built proof. TESTNET ONLY: it works only where
/// the bound verifier is the `MockReclaimVerifier`, which accepts any proof.
/// @dev The proof carries the bound request's parameters from the currency file, so `OracleZk` still
/// checks the provider, the parameters hash, the URL prefix, the rate and the timestamp. Anyone may
/// send it. The gate still applies its own band and move budget to the rate.
///
///   make publish-mock-rate ORACLE_ZK=0x... CURRENCY=ngn RATE=1330.5 CHAIN_ID=5042002
contract PublishMockRate is ScriptUtils {
    function run(address oracleZk, string memory currencyConfigPath, string memory rate) external {
        require(block.chainid == Addresses.ARC_TESTNET, "mock verifier chain only");
        _requireCode(oracleZk, "oracle zk");
        string memory toml = _currencyConfig(currencyConfigPath);
        bytes32 currencyId = keccak256(bytes(vm.parseTomlString(toml, ".currency.currency_name")));
        (address verifier,,) = OracleZk(oracleZk).proofRequests(currencyId);
        require(verifier == Addresses.RECLAIM_VERIFIER_ARC_TESTNET, "bound verifier is not the mock");

        Reclaim.Proof memory proof;
        proof.claimInfo = Claims.ClaimInfo({
            provider: "http",
            parameters: vm.parseTomlString(toml, ".zk_oracle.request_parameters"),
            context: string.concat('{"extractedParameters":{"rate":"', rate, '"}}')
        });
        proof.signedClaim.claim = Claims.CompleteClaimData({
            identifier: Claims.hashClaimInfo(proof.claimInfo),
            owner: msg.sender,
            timestampS: uint32(block.timestamp),
            epoch: 1
        });

        vm.startBroadcast(msg.sender);
        OracleZk(oracleZk).publishRate(currencyId, abi.encode(proof));
        vm.stopBroadcast();

        (uint256 published, uint64 publishedAt) = OracleZk(oracleZk).latestPrint(currencyId);
        console.log("published rate:   %s", published);
        console.log("published at:     %s", publishedAt);
    }
}
