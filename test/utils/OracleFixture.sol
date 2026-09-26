// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {AccessManager} from "@openzeppelin/contracts/access/manager/AccessManager.sol";
import {OracleZk} from "src/OracleZk.sol";
import {OracleGate} from "src/OracleGate.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Reclaim} from "@reclaim/Reclaim.sol";
import {Claims} from "@reclaim/Claims.sol";
import {StringUtils} from "@reclaim/StringUtils.sol";

/// @notice One chain's oracle pair over a local Reclaim verifier, admitting KES from its shipped config.
/// @dev The URL, genesis rate, and guard are read from `config/kes.config.toml`, so these tests run
/// on the values a deployment would register. Only the request JSON is the fixture's own: the
/// config leaves it empty until the feeder exists.
abstract contract OracleFixture is Test {
    bytes32 internal constant CCY = keccak256("KES");
    uint256 internal constant WITNESS_KEY = 0xA11CE;
    string internal constant CONFIG_PATH = "config/kes.config.toml";
    string internal constant PARAMETERS =
        '{"method":"GET","url":"https://www.centralbank.go.ke/rates/forex-exchange-rates/","responseMatches":[{"type":"regex","value":"US DOLLAR (?<rate>[0-9.,]+)"}]}';

    AccessManager internal governance;
    Reclaim internal verifier;
    OracleGate internal gate;
    OracleZk internal oracle;
    string internal url;
    uint256 internal genesisRate;
    DataTypes.OracleGuard internal guard;

    function deployOracle() internal {
        vm.warp(1_700_000_000);
        string memory toml = vm.readFile(CONFIG_PATH);
        url = vm.parseTomlString(toml, ".zk_oracle.trusted_url_prefix");
        genesisRate = vm.parseUint(vm.parseTomlString(toml, ".zk_oracle.genesis_rate"));
        guard = DataTypes.OracleGuard({
            bandBps: uint64(vm.parseTomlUint(toml, ".zk_oracle.band_bps")),
            moveBudgetBps: uint64(vm.parseTomlUint(toml, ".zk_oracle.move_budget_bps")),
            tauO: uint64(vm.parseTomlUint(toml, ".zk_oracle.tau_o")),
            tauM: uint64(vm.parseTomlUint(toml, ".zk_oracle.tau_m")),
            tauStale: uint64(vm.parseTomlUint(toml, ".zk_oracle.tau_stale"))
        });

        governance = new AccessManager(address(this));
        verifier = new Reclaim();
        Reclaim.Witness[] memory witnesses = new Reclaim.Witness[](1);
        witnesses[0] = Reclaim.Witness(vm.addr(WITNESS_KEY), "test-only");
        verifier.addNewEpoch(witnesses, 1);
        gate = new OracleGate(address(governance));
        oracle = OracleZk(gate.zk());
        gate.registerCurrency(CCY, genesisRate, guard);
        gate.bindSource(CCY, source(address(verifier)));
    }

    function source(address v) internal view returns (DataTypes.OracleSource memory) {
        return DataTypes.OracleSource(v, url, keccak256(bytes(PARAMETERS)));
    }

    /// @dev The genesis rate moved to `bps` of itself: `at(11_000)` is 10% above genesis.
    function at(uint256 bps) internal view returns (uint256) {
        return genesisRate * bps / 10_000;
    }

    function signedProof(string memory provider, string memory parameters, string memory context, uint32 timestamp)
        internal
        view
        returns (Reclaim.Proof memory proof)
    {
        proof.claimInfo = Claims.ClaimInfo(provider, parameters, context);
        proof.signedClaim.claim = Claims.CompleteClaimData({
            identifier: Claims.hashClaimInfo(proof.claimInfo),
            owner: address(this),
            timestampS: timestamp,
            epoch: verifier.currentEpoch()
        });
        bytes memory content = Claims.serialise(proof.signedClaim.claim);
        bytes32 digest = keccak256(
            abi.encodePacked("\x19Ethereum Signed Message:\n", StringUtils.uint2str(content.length), content)
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(WITNESS_KEY, digest);
        proof.signedClaim.signatures = new bytes[](1);
        proof.signedClaim.signatures[0] = abi.encodePacked(r, s, v);
    }

    function proofFor(string memory rate, uint32 timestamp) internal view returns (Reclaim.Proof memory) {
        return
            signedProof("http", PARAMETERS, string.concat('{"extractedParameters":{"rate":"', rate, '"}}'), timestamp);
    }

    /// @dev The page text for an 18-decimal rate, for example 141.9e18 as "141.900000000000000000".
    function rateText(uint256 wad) internal pure returns (string memory) {
        bytes memory fraction = bytes(vm.toString(wad % 1e18 + 1e18)); // "1" then 18 digits
        bytes memory digits = new bytes(18);
        for (uint256 i = 0; i < 18; i++) {
            digits[i] = fraction[i + 1];
        }
        return string.concat(vm.toString(wad / 1e18), ".", string(digits));
    }

    /// @dev Publishes a signed print of `rate` at `timestamp`; true when the gate accepted it.
    function publish(bytes32 currencyId, uint256 rate, uint64 timestamp) internal returns (bool accepted) {
        oracle.publishRate(currencyId, abi.encode(proofFor(rateText(rate), uint32(timestamp))));
        return gate.currencyState(currencyId).acceptedPublishedAt == timestamp;
    }
}
