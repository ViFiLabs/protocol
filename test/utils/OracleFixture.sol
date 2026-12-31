// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {AccessManager} from "@openzeppelin/contracts/access/manager/AccessManager.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {DateText} from "test/utils/DateText.sol";
import {newOracleGate} from "test/utils/OracleCoreStub.sol";
import {Reclaim} from "@reclaim/Reclaim.sol";
import {Claims} from "@reclaim/Claims.sol";
import {StringUtils} from "@reclaim/StringUtils.sol";

/// @notice One chain's oracle pair over a local Reclaim verifier, admitting KES from its shipped config.
/// @dev The URL, request JSON, genesis rate, and guard are read from `config/kes.config.toml`, so
/// these tests run on the values a deployment would register. The request is the feeder's real
/// canonical zkFetch JSON, so every proof here carries the bytes a live proof carries.
abstract contract OracleFixture is Test {
    bytes32 internal constant CCY = keccak256("KES");
    uint256 internal constant WITNESS_KEY = 0xA11CE;
    string internal constant CONFIG_PATH = "config/kes.config.toml";

    // The ruled source-age limit and the new errors as literals, so the regressions below compile and fail
    // on an OracleZk that has none of them.
    uint64 internal constant SOURCE_AGE_LIMIT = 8 days;

    // The publication event with the observation date, declared here so the suites compile on a build without it.
    event RatePublished(
        bytes32 indexed currencyId, uint256 rate, uint64 publishedAt, uint256 observedAt, address indexed submitter
    );
    bytes4 internal constant DATE_NOT_IN_PROOF = bytes4(keccak256("OracleZk__ObservationDateNotInProof()"));
    bytes4 internal constant OBSERVATION_AFTER_CLAIM =
        bytes4(keccak256("OracleZk__ObservationAfterClaim(uint256,uint64)"));
    bytes4 internal constant SOURCE_TOO_OLD = bytes4(keccak256("OracleZk__SourceObservationTooOld(uint256,uint256)"));
    bytes4 internal constant MALFORMED_DATE = bytes4(keccak256("ReclaimProofUtils__MalformedDate()"));

    AccessManager internal governance;
    Reclaim internal verifier;
    OracleGate internal gate;
    OracleZk internal oracle;
    string internal url;
    string internal request;
    uint256 internal genesisRate;
    DataTypes.OracleGuardParams internal guard;
    // The source's date format and age: the currency file's when it carries them, else the ruled defaults.
    DataTypes.SourceDateFormat internal sourceFormat;
    uint64 internal sourceAge = SOURCE_AGE_LIMIT;

    /// @dev The currency file the oracle is built from; a suite for another source overrides it.
    function configPath() internal view virtual returns (string memory) {
        return CONFIG_PATH;
    }

    function deployOracle() internal {
        deployOracleUnder(new AccessManager(address(this)));
    }

    /// @dev The same pair under a governance the caller built. This contract must hold the admin role, so
    /// it can register and bind before the gate's doors are mapped to any other role.
    function deployOracleUnder(AccessManager _governance) internal {
        vm.warp(1_700_000_000);
        string memory toml = vm.readFile(configPath());
        url = vm.parseTomlString(toml, ".zk_oracle.trusted_url_prefix");
        request = vm.parseTomlString(toml, ".zk_oracle.request_parameters");
        genesisRate = vm.parseUint(vm.parseTomlString(toml, ".zk_oracle.genesis_rate"));
        if (vm.keyExistsToml(toml, ".zk_oracle.max_source_age")) {
            sourceAge = uint64(vm.parseTomlUint(toml, ".zk_oracle.max_source_age"));
            sourceFormat = keccak256(bytes(vm.parseTomlString(toml, ".zk_oracle.date_format"))) == keccak256("iso")
                ? DataTypes.SourceDateFormat.IsoDate
                : DataTypes.SourceDateFormat.MonthNameDayYear;
        }
        guard = DataTypes.OracleGuardParams({
            bandBps: uint64(vm.parseTomlUint(toml, ".zk_oracle.band_bps")),
            moveBudgetBps: uint64(vm.parseTomlUint(toml, ".zk_oracle.move_budget_bps")),
            tauO: uint64(vm.parseTomlUint(toml, ".zk_oracle.tau_o")),
            tauM: uint64(vm.parseTomlUint(toml, ".zk_oracle.tau_m")),
            tauStale: uint64(vm.parseTomlUint(toml, ".zk_oracle.tau_stale"))
        });

        governance = _governance;
        verifier = new Reclaim();
        Reclaim.Witness[] memory witnesses = new Reclaim.Witness[](1);
        witnesses[0] = Reclaim.Witness(vm.addr(WITNESS_KEY), "test-only");
        verifier.addNewEpoch(witnesses, 1);
        gate = newOracleGate(address(governance));
        oracle = OracleZk(gate.zk());
        gate.registerCurrency(CCY, genesisRate, guard);
        gate.bindProofRequest(CCY, source(address(verifier)));
    }

    function source(address v) internal view returns (DataTypes.RateProofRequestParams memory) {
        return DataTypes.RateProofRequestParams(v, sourceFormat, sourceAge, url, keccak256(bytes(request)));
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

    /// @dev A proof of the bound request, with the context shape a Reclaim attestor signs. The source
    /// observed the rate on the day the claim was signed.
    function proofFor(string memory rate, uint32 timestamp) internal view returns (Reclaim.Proof memory) {
        return proofForDate(rate, DateText.format(timestamp), timestamp);
    }

    /// @dev A proof of the bound request whose source observation date is `date`, as the page prints it.
    function proofForDate(string memory rate, string memory date, uint32 timestamp)
        internal
        view
        returns (Reclaim.Proof memory)
    {
        return signedProof("http", request, proofContext(rate, date), timestamp);
    }

    /// @dev The context a Reclaim attestor signs for a request that captures a rate and a date.
    function proofContext(string memory rate, string memory date) internal pure returns (string memory) {
        return string.concat(
            '{"contextAddress":"0x0","contextMessage":"","extractedParameters":{"rate":"',
            rate,
            '","date":"',
            date,
            '"},"providerHash":"0x4e2a4f1d5b0c7a1f9e5c3d2b8a6f4e1c0d9b7a5f3e1c2d4b6a8f0e2c4d6b8a0f"}'
        );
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

    /// @dev Publishes a signed print of `rate` at `timestamp`; true when the gate accepted it, as the
    /// pending print or, for an unchanged rate, as the live rate.
    function publish(bytes32 currencyId, uint256 rate, uint64 timestamp) internal returns (bool accepted) {
        oracle.publishRate(currencyId, abi.encode(proofFor(rateText(rate), uint32(timestamp))));
        return gate.lastAcceptedPublishedAt(currencyId) == timestamp;
    }

    /// @dev Warps to the pending print's deadline, if one is ahead, and pokes, so the pending print is
    /// the stored live rate.
    function activate(bytes32 currencyId) internal {
        uint64 deadline = gate.currencyState(currencyId).pendingDeadline;
        if (deadline > vm.getBlockTimestamp()) vm.warp(deadline);
        gate.poke(currencyId);
    }

    /// @dev The Guardian's approval of the range, then the Curator's reset. Under the plain AccessManager
    /// this contract holds every role, so one caller does both.
    function approveAndReset(bytes32 currencyId, uint256 minPrint, uint256 maxPrint) internal {
        gate.approveAnchorReset(currencyId, minPrint, maxPrint);
        gate.resetAnchor(currencyId, minPrint, maxPrint);
    }

    /// @dev Publishes a print and, if the gate accepted it, makes it the stored live rate.
    function publishLive(bytes32 currencyId, uint256 rate, uint64 timestamp) internal returns (bool accepted) {
        accepted = publish(currencyId, rate, timestamp);
        if (accepted) activate(currencyId);
    }
}
