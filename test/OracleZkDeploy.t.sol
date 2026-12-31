// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {IBindings} from "src/interfaces/core/IBindings.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";
import {ORACLE_MIN_SOURCE_AGE, ORACLE_TAU_STALE_MAX} from "src/oracle/OracleZkStorage.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {OracleCoreStub, newOracleGate} from "test/utils/OracleCoreStub.sol";

contract OracleZkConfigWrapper {
    function resolveZkOracle(string memory toml) external view returns (Deploy.ZkOracleParams memory) {
        return Deploy.resolveZkOracle(toml);
    }

    function oracleGuardCall(OracleGate gate, string memory toml) external view returns (SafeBatch.Call[] memory) {
        return Deploy.oracleGuardCall(gate, toml);
    }

    function resolveProofRequest(string memory toml)
        external
        view
        returns (bytes32, DataTypes.RateProofRequestParams memory)
    {
        return Deploy.resolveProofRequest(toml);
    }
}

contract OracleZkDeployWrapper {
    function oracleGate(address core) external returns (OracleGate) {
        return Deploy.oracleGate(core);
    }

    function currencyRateSource(string memory toml, MetaVifi metaVifi) external view returns (IRateSource) {
        return Deploy.currencyRateSource(toml, metaVifi);
    }
}

/// @dev Runs the oracle deploy path on the shipped currency files, exactly as they ship.
contract OracleZkDeployTest is Test {
    OracleZkConfigWrapper internal configWrapper;
    OracleZkDeployWrapper internal wrapper;
    VifiGovernance internal governance;

    function setUp() public {
        vm.warp(1_700_000_000);
        vm.chainId(Addresses.BASE_SEPOLIA);
        configWrapper = new OracleZkConfigWrapper();
        wrapper = new OracleZkDeployWrapper();
        VifiGovernance.Appointment memory appointment = VifiGovernance.Appointment({
            admin: address(this),
            owner: address(this),
            curator: address(this),
            allocator: address(this),
            guardian: address(this)
        });
        governance = new VifiGovernance(appointment, VifiGovernance.Delays({curator: 0, grant: 0}), 1 days);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Registration                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_resolveZkOracle_readsTheShippedKesConfig() public view {
        Deploy.ZkOracleParams memory p = _kes();
        assertEq(p.currencyId, keccak256("KES"));
        assertEq(p.genesisRate, 129e18);
        assertEq(p.guard.bandBps, 1_000);
        assertEq(p.guard.moveBudgetBps, 2_500);
        assertEq(p.guard.tauO, 1 days);
        assertEq(p.guard.tauM, 1 days);
        assertEq(p.guard.tauStale, 3 days);
    }

    /// @dev The genesis rate is a governance seed: registration reads no request, and each guard
    /// passes the compiled bounds. No source is bound yet.
    function test_shippedConfigs_registerEveryCurrency() public {
        OracleGate gate = _deploy();
        string[6] memory names = _names();
        for (uint256 i = 0; i < names.length; i++) {
            string memory toml = vm.readFile(string.concat("config/", names[i], ".config.toml"));
            Deploy.ZkOracleParams memory p = configWrapper.resolveZkOracle(toml);
            Deploy.registerOracle(gate, p);
            assertEq(gate.rate(p.currencyId), vm.parseUint(vm.parseTomlString(toml, ".zk_oracle.genesis_rate")));
            (address verifier,,) = OracleZk(gate.zk()).proofRequests(p.currencyId);
            assertEq(verifier, address(0));
        }
    }

    /// @dev The config check refuses a genesis rate the gate would refuse, before broadcast. Both bounds are
    /// exclusive, and every shipped file passes
    function test_resolveZkOracle_refusesAGenesisRateOutsideTheAdmittedRange() public {
        string memory toml = vm.readFile("config/kes.config.toml");
        string memory shipped = 'genesis_rate = "129000000000000000000"';
        string[4] memory refused =
            ["1000000000000000000", "100000000000000000000000", "1000", "340000000000000000000000000000000000000"];
        for (uint256 i = 0; i < refused.length; i++) {
            vm.expectRevert(bytes("genesis_rate range"));
            configWrapper.resolveZkOracle(vm.replace(toml, shipped, string.concat('genesis_rate = "', refused[i], '"')));
        }
        string memory above = vm.replace(toml, shipped, 'genesis_rate = "1000000000000000001"');
        assertEq(configWrapper.resolveZkOracle(above).genesisRate, 1e18 + 1);
        string memory below = vm.replace(toml, shipped, 'genesis_rate = "99999999999999999999999"');
        assertEq(configWrapper.resolveZkOracle(below).genesisRate, 100_000e18 - 1);
        string memory tenThousand = vm.replace(toml, shipped, 'genesis_rate = "10000000000000000000000"');
        assertEq(configWrapper.resolveZkOracle(tenThousand).genesisRate, 10_000e18);

        string[6] memory names = ["ars", "brl", "cop", "kes", "ngn", "ttd"];
        for (uint256 i = 0; i < names.length; i++) {
            string memory file = vm.readFile(string.concat("config/", names[i], ".config.toml"));
            assertGt(configWrapper.resolveZkOracle(file).genesisRate, 1e18, "a shipped rate is inside the range");
        }
    }

    function test_OracleTimingChecks_refuseWindowsThatOutlastFreshness() public {
        OracleGate gate = _deploy();
        string memory toml = vm.readFile("config/kes.config.toml");
        Deploy.registerOracle(gate, configWrapper.resolveZkOracle(toml));
        // KES: tauM and tauO are one day each, so the bound is two days plus the activation delay.
        uint256 bound = 2 days + gate.ACTIVATION_DELAY();
        string memory invalid =
            vm.replace(toml, "tau_stale = 259200", string.concat("tau_stale = ", vm.toString(bound - 1)));

        vm.expectRevert(bytes("oracle timing"));
        configWrapper.resolveZkOracle(invalid);
        vm.expectRevert(bytes("oracle timing"));
        configWrapper.oracleGuardCall(gate, invalid);

        // tauM + tauO alone fits, but the delay does not.
        string memory noDelay = vm.replace(toml, "tau_stale = 259200", "tau_stale = 172800");
        vm.expectRevert(bytes("oracle timing"));
        configWrapper.resolveZkOracle(noDelay);

        string memory equal = vm.replace(toml, "tau_stale = 259200", string.concat("tau_stale = ", vm.toString(bound)));
        assertEq(configWrapper.resolveZkOracle(equal).guard.tauStale, bound);
        assertEq(configWrapper.oracleGuardCall(gate, equal).length, 1);
    }

    function test_shippedConfigs_buildAndExecuteEveryGuardRetune() public {
        OracleGate gate = _deploy();
        string[6] memory names = ["ars", "brl", "cop", "kes", "ngn", "ttd"];
        for (uint256 i = 0; i < names.length; i++) {
            string memory toml = vm.readFile(string.concat("config/", names[i], ".config.toml"));
            Deploy.ZkOracleParams memory p = configWrapper.resolveZkOracle(toml);

            vm.expectRevert(bytes("oracle registration"));
            configWrapper.oracleGuardCall(gate, toml);
            Deploy.registerOracle(gate, p);

            SafeBatch.Call[] memory calls = configWrapper.oracleGuardCall(gate, toml);
            assertEq(calls.length, 1);
            assertEq(calls[0].to, address(gate));
            assertEq(calls[0].value, 0);
            assertEq(calls[0].data, abi.encodeCall(IOracleGate.setGuard, (p.currencyId, p.guard)));
            (bool applied,) = calls[0].to.call(calls[0].data);
            assertTrue(applied, names[i]);
        }
    }

    function test_oracleGate_deploysThePairAndBindsEveryCuratorDoor() public {
        OracleGate gate = _deploy();
        assertEq(OracleZk(gate.zk()).gate(), address(gate));
        bytes4[9] memory curated = [
            IOracleGate.registerCurrency.selector,
            IOracleGate.bindProofRequest.selector,
            IOracleGate.setGuard.selector,
            IOracleGate.setBandBps.selector,
            IOracleGate.setMoveBudgetBps.selector,
            IOracleGate.setTauO.selector,
            IOracleGate.setTauM.selector,
            IOracleGate.setTauStale.selector,
            IOracleGate.resetAnchor.selector
        ];
        for (uint256 i = 0; i < curated.length; i++) {
            assertEq(governance.getTargetFunctionRole(address(gate), curated[i]), governance.CURATOR_ROLE());
        }
    }

    /// @dev The reset stays a Curator door and reverts without approval. The approval is the Guardian's door
    /// and no other role's, so neither role moves the rate beyond the band alone.
    function test_oracleGate_bindsTheAnchorResetApprovalToTheGuardian() public {
        OracleGate gate = _deploy();
        assertEq(
            governance.getTargetFunctionRole(address(gate), IOracleGate.approveAnchorReset.selector),
            governance.GUARDIAN_ROLE()
        );
        assertEq(
            governance.getTargetFunctionRole(address(gate), IOracleGate.resetAnchor.selector), governance.CURATOR_ROLE()
        );
    }

    /// @dev The admission batch makes an immediate call only. A delayed Curator can still admit a
    /// currency by scheduling the same call on governance, which is the path this proves.
    function test_registerCurrency_delayedCuratorSchedulesThenExecutes() public {
        address curator = address(0xCAFE);
        VifiGovernance.Appointment memory appointment = VifiGovernance.Appointment({
            admin: address(this),
            owner: address(this),
            curator: curator,
            allocator: address(this),
            guardian: address(this)
        });
        VifiGovernance delayed =
            new VifiGovernance(appointment, VifiGovernance.Delays({curator: 1 days, grant: 0}), 2 days);
        Deploy.ZkOracleParams memory p = _kes();
        OracleGate gate = newOracleGate(address(delayed));
        Deploy.bindOracleGate(delayed, address(gate));
        bytes memory registration = abi.encodeCall(IOracleGate.registerCurrency, (p.currencyId, p.genesisRate, p.guard));

        vm.prank(curator);
        vm.expectPartialRevert(Errors.Oracle__NotAuthorized.selector);
        gate.registerCurrency(p.currencyId, p.genesisRate, p.guard);

        vm.prank(curator);
        delayed.schedule(address(gate), registration, 0);
        vm.warp(block.timestamp + 1 days);
        vm.prank(curator);
        delayed.execute(address(gate), registration);
        assertEq(gate.rate(p.currencyId), 129e18);
    }

    function test_currencyRateSource_requiresAFreshBoundAdmission() public {
        OracleGate gate = _deploy();
        string memory toml = vm.readFile("config/kes.config.toml");
        MetaVifi metaVifi = MetaVifi(address(wrapper));
        bytes memory factoryCall = abi.encodeCall(IBindings.factory, ());
        vm.mockCall(address(metaVifi), factoryCall, abi.encode(address(0)));
        vm.expectRevert(bytes("factory"));
        wrapper.currencyRateSource(toml, metaVifi);

        vm.mockCall(address(metaVifi), factoryCall, abi.encode(address(configWrapper)));
        vm.mockCall(address(configWrapper), abi.encodeCall(ViFiFactory.oracleGate, ()), abi.encode(address(gate)));
        vm.expectRevert(bytes("oracle registration"));
        wrapper.currencyRateSource(toml, metaVifi);

        Deploy.registerOracle(gate, _kes());
        vm.expectRevert(bytes("oracle proof request unbound"));
        wrapper.currencyRateSource(toml, metaVifi);

        // KES ships without a date, so its request is refused; the NGN request is bound under KES's id.
        (, DataTypes.RateProofRequestParams memory request) =
            configWrapper.resolveProofRequest(vm.readFile("config/ngn.config.toml"));
        request.verifier = address(this); // The official verifier has no code off-chain.
        Deploy.bindProofRequest(gate, keccak256("KES"), request);
        assertEq(address(wrapper.currencyRateSource(toml, metaVifi)), address(gate));

        vm.warp(block.timestamp + 3 days + 1);
        vm.expectRevert(bytes("oracle stale at admission"));
        wrapper.currencyRateSource(toml, metaVifi);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Source binding                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_resolveProofRequest_readsTheShippedNgnRequest() public view {
        string memory toml = vm.readFile("config/ngn.config.toml");
        (bytes32 id, DataTypes.RateProofRequestParams memory source) = configWrapper.resolveProofRequest(toml);
        assertEq(id, keccak256("NGN"));
        assertEq(source.verifier, Addresses.RECLAIM_VERIFIER_BASE_SEPOLIA);
        assertEq(source.trustedUrlPrefix, "https://www.cbn.gov.ng/");
        assertEq(source.parametersHash, keccak256(bytes(vm.parseTomlString(toml, ".zk_oracle.request_parameters"))));
        assertEq(uint8(source.dateFormat), uint8(DataTypes.SourceDateFormat.MonthNameDayYear));
        assertEq(source.maxSourceAge, 8 days);
    }

    /// @dev Each source states its own date format and age: the Central Bank of Nigeria writes month names
    /// and the others write ISO dates, and the ages come from each source's own history of dates.
    function test_resolveProofRequest_readsEachSourcesDateFormatAndAge() public view {
        string[4] memory names = ["ngn", "ars", "cop", "brl"];
        DataTypes.SourceDateFormat[4] memory formats = [
            DataTypes.SourceDateFormat.MonthNameDayYear,
            DataTypes.SourceDateFormat.IsoDate,
            DataTypes.SourceDateFormat.IsoDate,
            DataTypes.SourceDateFormat.IsoDate
        ];
        uint64[4] memory ages = [uint64(8 days), 8 days, 8 days, 8 days];
        for (uint256 i = 0; i < names.length; i++) {
            (, DataTypes.RateProofRequestParams memory source) =
                configWrapper.resolveProofRequest(vm.readFile(string.concat("config/", names[i], ".config.toml")));
            assertEq(uint8(source.dateFormat), uint8(formats[i]), names[i]);
            assertEq(source.maxSourceAge, ages[i], names[i]);
        }
    }

    /// @dev A source with no date, or no age, cannot be told from a stalled one, so its file is refused
    /// before broadcast. KES carries no date capture and TTD carries no age.
    function test_resolveProofRequest_refusesADraftWithoutADatePolicy() public {
        vm.expectRevert(bytes("date extraction"));
        configWrapper.resolveProofRequest(vm.readFile("config/kes.config.toml"));
        vm.expectRevert(bytes("max_source_age"));
        configWrapper.resolveProofRequest(vm.readFile("config/ttd.config.toml"));
    }

    function test_resolveProofRequest_refusesABadDatePolicy() public {
        string memory toml = vm.readFile("config/cop.config.toml");

        vm.expectRevert(bytes("date extraction"));
        configWrapper.resolveProofRequest(vm.replace(toml, "(?<date>", "("));

        vm.expectRevert(bytes("date_format"));
        configWrapper.resolveProofRequest(vm.replace(toml, 'date_format = "iso"', 'date_format = "rfc"'));
        vm.expectRevert(bytes("date_format"));
        configWrapper.resolveProofRequest(vm.replace(toml, 'date_format = "iso"', ""));

        vm.expectRevert(bytes("max_source_age"));
        configWrapper.resolveProofRequest(vm.replace(toml, "max_source_age = 691200", "max_source_age = 0"));
        vm.expectRevert(bytes("max_source_age"));
        configWrapper.resolveProofRequest(vm.replace(toml, "max_source_age = 691200", ""));
        string memory above = vm.replace(
            toml, "max_source_age = 691200", string.concat("max_source_age = ", vm.toString(ORACLE_TAU_STALE_MAX + 1))
        );
        vm.expectRevert(bytes("max_source_age"));
        configWrapper.resolveProofRequest(above);

        // An age under one day refuses almost every honest proof, and an age written in days passes a
        // bare non-zero check, so both fall under the floor.
        vm.expectRevert(bytes("max_source_age"));
        configWrapper.resolveProofRequest(vm.replace(toml, "max_source_age = 691200", "max_source_age = 7"));
        string memory belowFloor = vm.replace(
            toml, "max_source_age = 691200", string.concat("max_source_age = ", vm.toString(ORACLE_MIN_SOURCE_AGE - 1))
        );
        vm.expectRevert(bytes("max_source_age"));
        configWrapper.resolveProofRequest(belowFloor);

        string memory floor = vm.replace(
            toml, "max_source_age = 691200", string.concat("max_source_age = ", vm.toString(ORACLE_MIN_SOURCE_AGE))
        );
        (, DataTypes.RateProofRequestParams memory floored) = configWrapper.resolveProofRequest(floor);
        assertEq(floored.maxSourceAge, ORACLE_MIN_SOURCE_AGE);

        string memory limit = vm.replace(
            toml, "max_source_age = 691200", string.concat("max_source_age = ", vm.toString(ORACLE_TAU_STALE_MAX))
        );
        (, DataTypes.RateProofRequestParams memory source) = configWrapper.resolveProofRequest(limit);
        assertEq(source.maxSourceAge, ORACLE_TAU_STALE_MAX);
    }

    /// @dev Each shipped request is the feeder's fixed request: these are the hashes its
    /// `print-request-params.js` prints. A change on either side must change both, or every proof
    /// of that currency is refused on-chain.
    function test_shippedConfigs_carryTheFeederRequests() public view {
        string[6] memory names = _names();
        bytes32[6] memory feeder = [
            bytes32(0xeb9c786bd3fc33cf176124693ebfcfdc77c9d1302874bb4e6af2e99ffa9ca6ce), // KES
            bytes32(0x27ad8771a6f94f303593c23bf41780f8952fb07f8ce110d8b8d73a118125a24f), // NGN
            bytes32(0x6ce301b6ee0aecaa0d7e12eedbbe8f54e7f35ef2170273b6879ba656db0f2f62), // BRL
            bytes32(0xba645d1454868d9cee17e68ac9d6556e772581397bcf90543199dba574a2ad3b), // COP
            bytes32(0xa41a96bd4c6d49b562d6bd28ec92b23b513c4091eee90c3f4befd8f3911b098e), // TTD
            bytes32(0xcdfa4253c58100f18b146105a5851593d3b77dd4eaeeda7630e3c19a6b8a58cd) // ARS
        ];
        for (uint256 i = 0; i < names.length; i++) {
            string memory toml = vm.readFile(string.concat("config/", names[i], ".config.toml"));
            assertEq(keccak256(bytes(vm.parseTomlString(toml, ".zk_oracle.request_parameters"))), feeder[i], names[i]);
        }
    }

    /// @dev Every shipped source that carries a date policy binds on the chain's one gate, which checks
    /// each against OracleZk's source rules, and the gate stores its date format and age.
    function test_shippedConfigs_bindEverySource() public {
        OracleGate gate = _deploy();
        string[4] memory names = ["ngn", "ars", "cop", "brl"];
        for (uint256 i = 0; i < names.length; i++) {
            string memory toml = vm.readFile(string.concat("config/", names[i], ".config.toml"));
            Deploy.registerOracle(gate, configWrapper.resolveZkOracle(toml));
            (bytes32 id, DataTypes.RateProofRequestParams memory source) = configWrapper.resolveProofRequest(toml);
            source.verifier = address(this); // The official verifier has no code off-chain.
            Deploy.bindProofRequest(gate, id, source);
            (, string memory bound, bytes32 hash) = OracleZk(gate.zk()).proofRequests(id);
            assertEq(bound, vm.parseTomlString(toml, ".zk_oracle.trusted_url_prefix"));
            assertEq(hash, source.parametersHash);
            (DataTypes.SourceDateFormat format, uint64 age) = OracleZk(gate.zk()).sourceDatePolicy(id);
            assertEq(uint8(format), uint8(source.dateFormat), names[i]);
            assertEq(age, source.maxSourceAge, names[i]);
        }
    }

    function test_resolveProofRequest_refusesAnEmptyRequest() public {
        string memory toml = vm.readFile("config/kes.config.toml");
        string memory empty = vm.replace(toml, vm.parseTomlString(toml, ".zk_oracle.request_parameters"), "");
        vm.expectRevert(bytes("request_parameters empty"));
        configWrapper.resolveProofRequest(empty);
    }

    function test_resolveProofRequest_refusesInvalidRequestFields() public {
        string memory toml = vm.readFile("config/cop.config.toml");

        string memory plainHttp = vm.replace(
            toml, 'trusted_url_prefix = "https://www.datos.gov.co/"', 'trusted_url_prefix = "http://www.datos.gov.co/"'
        );
        vm.expectRevert(bytes("trusted_url_prefix"));
        configWrapper.resolveProofRequest(plainHttp);

        // A lookalike host that merely starts with the official name is outside the prefix.
        string memory lookalike =
            vm.replace(toml, '"url":"https://www.datos.gov.co/', '"url":"https://www.datos.gov.co.attacker.example/');
        vm.expectRevert(bytes("request url"));
        configWrapper.resolveProofRequest(lookalike);

        string memory put = vm.replace(toml, '"method":"GET"', '"method":"PUT"');
        vm.expectRevert(bytes("request method"));
        configWrapper.resolveProofRequest(put);

        string memory noRate = vm.replace(toml, "(?<rate>", "(");
        vm.expectRevert(bytes("rate extraction"));
        configWrapper.resolveProofRequest(noRate);
    }

    function test_resolveProofRequest_refusesUnsupportedChains() public {
        string memory toml = vm.readFile("config/kes.config.toml");
        vm.chainId(31_337);
        vm.expectRevert(abi.encodeWithSelector(Addresses.UnsupportedChain.selector, 31_337));
        configWrapper.resolveProofRequest(toml);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _names() internal pure returns (string[6] memory) {
        return ["kes", "ngn", "brl", "cop", "ttd", "ars"];
    }

    /// @dev KES's registration values, read from the file exactly as it ships.
    function _kes() internal view returns (Deploy.ZkOracleParams memory) {
        return configWrapper.resolveZkOracle(vm.readFile("config/kes.config.toml"));
    }

    function _deploy() internal returns (OracleGate gate) {
        gate = wrapper.oracleGate(address(new OracleCoreStub(address(governance), address(this))));
        Deploy.bindOracleGate(governance, address(gate));
    }
}
