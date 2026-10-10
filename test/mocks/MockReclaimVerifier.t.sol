// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {OracleFixture} from "test/utils/OracleFixture.sol";
import {MockReclaimVerifier} from "src/mocks/MockReclaimVerifier.sol";
import {Errors} from "src/utils/Errors.sol";
import {Reclaim} from "@reclaim/Reclaim.sol";

/// @notice `OracleZk` behind the permissive mock: the verifier accepts, the oracle's own checks stay.
contract MockReclaimVerifierTest is OracleFixture {
    function setUp() public {
        deployOracle();
        MockReclaimVerifier mock = new MockReclaimVerifier();
        gate.bindProofRequest(CCY, source(address(mock)));
    }

    function test_publishRate_acceptsAProofWithNoSignature() public {
        Reclaim.Proof memory proof = proofFor("129", uint32(vm.getBlockTimestamp()));
        proof.signedClaim.signatures = new bytes[](0);
        oracle.publishRate(CCY, abi.encode(proof));
        (uint256 rate,) = oracle.latestPrint(CCY);
        assertEq(rate, 129e18);
    }

    function test_publishRate_stillRejectsAWrongParametersHash() public {
        Reclaim.Proof memory proof = signedProof(
            "http",
            '{"url":"https://www.centralbank.go.ke/rates/forex-exchange-rates/","method":"GET","responseMatches":[]}',
            '{"extractedParameters":{"rate":"129"}}',
            uint32(vm.getBlockTimestamp())
        );
        vm.expectRevert(Errors.OracleZk__WrongProofRequest.selector);
        oracle.publishRate(CCY, abi.encode(proof));
    }

    function test_publishRate_stillRejectsAWrongUrlPrefix() public {
        Reclaim.Proof memory proof = signedProof(
            "http",
            '{"url":"https://www.centralbank.go.ke.attacker.example/fx"}',
            '{"extractedParameters":{"rate":"129"}}',
            uint32(vm.getBlockTimestamp())
        );
        vm.expectRevert(Errors.OracleZk__WrongProofRequest.selector);
        oracle.publishRate(CCY, abi.encode(proof));
    }
}
