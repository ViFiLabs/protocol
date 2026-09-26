// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {Addresses} from "src/Addresses.sol";
import {IOracleGate} from "src/interfaces/IOracleGate.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {OracleGate} from "src/OracleGate.sol";
import {OracleZk} from "src/OracleZk.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";

contract OracleZkConfigWrapper {
    function resolveZkOracle(string memory toml) external view returns (Deploy.ZkOracleParams memory) {
        return Deploy.resolveZkOracle(toml);
    }

    function resolveOracleSource(string memory toml) external view returns (bytes32, DataTypes.OracleSource memory) {
        return Deploy.resolveOracleSource(toml);
    }
}

contract OracleZkDeployWrapper {
    function oracleGate(address governance) external returns (OracleGate) {
        return Deploy.oracleGate(governance);
    }

    function currencyRateSource(string memory toml, address supplied) external view returns (IRateSource) {
        return Deploy.currencyRateSource(toml, supplied);
    }
}

/// @dev Runs the oracle deploy path on the shipped currency files. Registration reads them as they
/// ship. Their request JSON stays empty until the feeder exists, so tests that bind a source fill it
/// with a request under the file's own trusted URL; every other value is the file's.
contract OracleZkDeployTest is Test {
    string internal constant EMPTY_REQUEST = "request_parameters = ''";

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
    /*                  Registration (no request)                 */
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

    /// @dev The genesis rate is a governance seed, so every shipped file registers as it ships, with
    /// its request still empty, and each guard passes the compiled bounds. No source is bound yet.
    function test_shippedConfigs_registerEveryCurrencyWithoutARequest() public {
        OracleGate gate = _deploy();
        string[5] memory names = _names();
        for (uint256 i = 0; i < names.length; i++) {
            string memory toml = vm.readFile(string.concat("config/", names[i], ".config.toml"));
            Deploy.ZkOracleParams memory p = configWrapper.resolveZkOracle(toml);
            Deploy.registerOracle(gate, p);
            assertEq(gate.rate(p.currencyId), vm.parseUint(vm.parseTomlString(toml, ".zk_oracle.genesis_rate")));
            (address verifier,,) = OracleZk(gate.zk()).sources(p.currencyId);
            assertEq(verifier, address(0));
        }
    }

    function test_oracleGate_deploysThePairAndBindsEveryCuratorDoor() public {
        OracleGate gate = _deploy();
        assertEq(OracleZk(gate.zk()).gate(), address(gate));
        bytes4[8] memory curated = [
            IOracleGate.registerCurrency.selector,
            IOracleGate.bindSource.selector,
            IOracleGate.setGuard.selector,
            IOracleGate.setBandBps.selector,
            IOracleGate.setMoveBudgetBps.selector,
            IOracleGate.setTauO.selector,
            IOracleGate.setTauM.selector,
            IOracleGate.setTauStale.selector
        ];
        for (uint256 i = 0; i < curated.length; i++) {
            assertEq(governance.getTargetFunctionRole(address(gate), curated[i]), governance.CURATOR_ROLE());
        }
    }

    /// @dev `register-oracle` makes an immediate call only. A delayed Curator can still admit a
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

    function test_currencyRateSource_requiresAFreshAdmission() public {
        OracleGate gate = _deploy();
        string memory toml = vm.readFile("config/kes.config.toml");
        vm.expectRevert(bytes("rate source"));
        wrapper.currencyRateSource(toml, address(0));
        vm.expectRevert(bytes("oracle registration"));
        wrapper.currencyRateSource(toml, address(gate));

        Deploy.registerOracle(gate, _kes());
        assertEq(address(wrapper.currencyRateSource(toml, address(gate))), address(gate));

        vm.warp(block.timestamp + 3 days + 1);
        vm.expectRevert(bytes("oracle stale at admission"));
        wrapper.currencyRateSource(toml, address(gate));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Source binding (request)                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_resolveOracleSource_readsTheFilledKesRequest() public view {
        string memory request = _request("https://www.centralbank.go.ke/");
        (bytes32 id, DataTypes.OracleSource memory source) = configWrapper.resolveOracleSource(_filled("kes", request));
        assertEq(id, keccak256("KES"));
        assertEq(source.verifier, Addresses.RECLAIM_VERIFIER_BASE_SEPOLIA);
        assertEq(source.trustedUrlPrefix, "https://www.centralbank.go.ke/");
        assertEq(source.parametersHash, keccak256(bytes(request)));
    }

    /// @dev The request hash is a permanent trust anchor, so an unfinished request must never bind.
    function test_shippedConfigs_refuseSourceBindingWhileTheRequestIsEmpty() public {
        string[5] memory names = _names();
        for (uint256 i = 0; i < names.length; i++) {
            string memory toml = vm.readFile(string.concat("config/", names[i], ".config.toml"));
            vm.expectRevert(bytes("request_parameters empty"));
            configWrapper.resolveOracleSource(toml);
        }
    }

    /// @dev Once filled, every shipped trusted URL binds on the chain's one gate, which checks each
    /// against OracleZk's source rules.
    function test_shippedConfigs_bindEverySourceOnceTheRequestExists() public {
        OracleGate gate = _deploy();
        string[5] memory names = _names();
        for (uint256 i = 0; i < names.length; i++) {
            string memory toml = vm.readFile(string.concat("config/", names[i], ".config.toml"));
            string memory prefix = vm.parseTomlString(toml, ".zk_oracle.trusted_url_prefix");
            Deploy.registerOracle(gate, configWrapper.resolveZkOracle(toml));
            (bytes32 id, DataTypes.OracleSource memory source) =
                configWrapper.resolveOracleSource(vm.replace(toml, EMPTY_REQUEST, _line(prefix)));
            source.verifier = address(this); // The official verifier has no code off-chain.
            Deploy.bindOracleSource(gate, id, source);
            (, string memory bound, bytes32 hash) = OracleZk(gate.zk()).sources(id);
            assertEq(bound, prefix);
            assertEq(hash, source.parametersHash);
        }
    }

    function test_resolveOracleSource_refusesInvalidSourceFields() public {
        string memory toml = _filled("kes", _request("https://www.centralbank.go.ke/"));

        string memory plainHttp = vm.replace(
            toml,
            'trusted_url_prefix = "https://www.centralbank.go.ke/"',
            'trusted_url_prefix = "http://www.centralbank.go.ke/"'
        );
        vm.expectRevert(bytes("trusted_url_prefix"));
        configWrapper.resolveOracleSource(plainHttp);

        // A lookalike host that merely starts with the official name is outside the prefix.
        string memory lookalike = _filled("kes", _request("https://www.centralbank.go.ke.attacker.example/"));
        vm.expectRevert(bytes("request url"));
        configWrapper.resolveOracleSource(lookalike);

        string memory post = vm.replace(toml, '"method":"GET"', '"method":"POST"');
        vm.expectRevert(bytes("request method"));
        configWrapper.resolveOracleSource(post);

        string memory noRate = vm.replace(toml, "(?<rate>[0-9.,]+)", "([0-9.,]+)");
        vm.expectRevert(bytes("rate extraction"));
        configWrapper.resolveOracleSource(noRate);
    }

    function test_resolveOracleSource_refusesUnsupportedChains() public {
        string memory toml = _filled("kes", _request("https://www.centralbank.go.ke/"));
        vm.chainId(31_337);
        vm.expectRevert(abi.encodeWithSelector(Addresses.UnsupportedChain.selector, 31_337));
        configWrapper.resolveOracleSource(toml);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Helpers                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _names() internal pure returns (string[5] memory) {
        return ["kes", "ngn", "brl", "cop", "ttd"];
    }

    /// @dev A GET request under `prefix` with a named rate capture, as the feeder will sign it.
    function _request(string memory prefix) internal pure returns (string memory) {
        return string.concat(
            '{"method":"GET","url":"',
            prefix,
            'rates","responseMatches":[{"type":"regex","value":"USD (?<rate>[0-9.,]+)"}]}'
        );
    }

    function _line(string memory prefix) internal pure returns (string memory) {
        return string.concat("request_parameters = '", _request(prefix), "'");
    }

    /// @dev A shipped currency file with its empty request replaced by `request`.
    function _filled(string memory name, string memory request) internal view returns (string memory) {
        string memory toml = vm.readFile(string.concat("config/", name, ".config.toml"));
        return vm.replace(toml, EMPTY_REQUEST, string.concat("request_parameters = '", request, "'"));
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
