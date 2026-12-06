// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {SafeBatch} from "script/helpers/SafeBatch.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {IBindings} from "src/interfaces/core/IBindings.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {OracleGate} from "src/oracle/OracleGate.sol";
import {OracleZk} from "src/oracle/OracleZk.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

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
    function oracleGate(address governance) external returns (OracleGate) {
        return Deploy.oracleGate(governance);
    }

    function currencyRateSource(string memory toml, MetaVifi core) external view returns (IRateSource) {
        return Deploy.currencyRateSource(toml, core);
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
        string[5] memory names = _names();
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
        OracleGate gate = Deploy.oracleGate(address(delayed));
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
        MetaVifi core = MetaVifi(address(wrapper));
        bytes memory factoryCall = abi.encodeCall(IBindings.factory, ());
        vm.mockCall(address(core), factoryCall, abi.encode(address(0)));
        vm.expectRevert(bytes("factory"));
        wrapper.currencyRateSource(toml, core);

        vm.mockCall(address(core), factoryCall, abi.encode(address(configWrapper)));
        vm.mockCall(address(configWrapper), abi.encodeCall(ViFiFactory.oracleGate, ()), abi.encode(address(gate)));
        vm.expectRevert(bytes("oracle registration"));
        wrapper.currencyRateSource(toml, core);

        Deploy.registerOracle(gate, _kes());
        vm.expectRevert(bytes("oracle proof request unbound"));
        wrapper.currencyRateSource(toml, core);

        (bytes32 id, DataTypes.RateProofRequestParams memory request) = configWrapper.resolveProofRequest(toml);
        request.verifier = address(this); // The official verifier has no code off-chain.
        Deploy.bindProofRequest(gate, id, request);
        assertEq(address(wrapper.currencyRateSource(toml, core)), address(gate));

        vm.warp(block.timestamp + 3 days + 1);
        vm.expectRevert(bytes("oracle stale at admission"));
        wrapper.currencyRateSource(toml, core);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Source binding                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_resolveProofRequest_readsTheShippedKesRequest() public view {
        string memory toml = vm.readFile("config/kes.config.toml");
        (bytes32 id, DataTypes.RateProofRequestParams memory source) = configWrapper.resolveProofRequest(toml);
        assertEq(id, keccak256("KES"));
        assertEq(source.verifier, Addresses.RECLAIM_VERIFIER_BASE_SEPOLIA);
        assertEq(source.trustedUrlPrefix, "https://www.centralbank.go.ke/");
        assertEq(source.parametersHash, keccak256(bytes(vm.parseTomlString(toml, ".zk_oracle.request_parameters"))));
    }

    /// @dev Each shipped request is the feeder's fixed request: these are the hashes its
    /// `print-request-params.js` prints. A change on either side must change both, or every proof
    /// of that currency is refused on-chain.
    function test_shippedConfigs_carryTheFeederRequests() public view {
        string[5] memory names = _names();
        bytes32[5] memory feeder = [
            bytes32(0xeb9c786bd3fc33cf176124693ebfcfdc77c9d1302874bb4e6af2e99ffa9ca6ce), // KES
            bytes32(0xa3b2d6461acbf148def5d33d01551c46d72b4b3f635c946251127b2efda326e2), // NGN
            bytes32(0x2fffff8bbba356816fbc1c0543521d4be488cb9d90e3de8253c49281891c25cb), // BRL
            bytes32(0xf7906335b061858eec9af1a94a015335cdc38a46b55d1c59657db753737df7e0), // COP
            bytes32(0x9fe608e5fc21be7a2c4243d8c57cb81bc86d47cb3f0eb98753f3eddcb94f5b29) // TTD
        ];
        for (uint256 i = 0; i < names.length; i++) {
            string memory toml = vm.readFile(string.concat("config/", names[i], ".config.toml"));
            (, DataTypes.RateProofRequestParams memory source) = configWrapper.resolveProofRequest(toml);
            assertEq(source.parametersHash, feeder[i], names[i]);
        }
    }

    /// @dev Every shipped source binds on the chain's one gate, which checks each against OracleZk's
    /// source rules.
    function test_shippedConfigs_bindEverySource() public {
        OracleGate gate = _deploy();
        string[5] memory names = _names();
        for (uint256 i = 0; i < names.length; i++) {
            string memory toml = vm.readFile(string.concat("config/", names[i], ".config.toml"));
            Deploy.registerOracle(gate, configWrapper.resolveZkOracle(toml));
            (bytes32 id, DataTypes.RateProofRequestParams memory source) = configWrapper.resolveProofRequest(toml);
            source.verifier = address(this); // The official verifier has no code off-chain.
            Deploy.bindProofRequest(gate, id, source);
            (, string memory bound, bytes32 hash) = OracleZk(gate.zk()).proofRequests(id);
            assertEq(bound, vm.parseTomlString(toml, ".zk_oracle.trusted_url_prefix"));
            assertEq(hash, source.parametersHash);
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

    function _names() internal pure returns (string[5] memory) {
        return ["kes", "ngn", "brl", "cop", "ttd"];
    }

    /// @dev KES's registration values, read from the file exactly as it ships.
    function _kes() internal view returns (Deploy.ZkOracleParams memory) {
        return configWrapper.resolveZkOracle(vm.readFile("config/kes.config.toml"));
    }

    function _deploy() internal returns (OracleGate gate) {
        gate = wrapper.oracleGate(address(governance));
        Deploy.bindOracleGate(governance, address(gate));
    }
}
