// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Addresses} from "src/Addresses.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @dev Foundry cannot call `internal` library functions directly, so the network config, the
/// resolver and the currency file's chain tables are reached through this thin wrapper.
contract NetworkConfigWrapper {
    function networkConfig(uint256 chainId) external pure returns (Deploy.NetworkConfig memory) {
        return Deploy.networkConfig(chainId);
    }

    function resolve(address mapped, address supplied, string memory name) external view returns (address) {
        return Deploy.resolve(mapped, supplied, name);
    }

    function resolveCurrency(string memory toml, uint256 chainId)
        external
        view
        returns (ViFiFactory.CurrencyParams memory)
    {
        return Deploy.resolveCurrency(toml, chainId, address(1), address(2), address(3));
    }

    function resolveCurrencyOracle(string memory toml, uint256 chainId) external view returns (address) {
        return Deploy.resolveCurrencyOracle(toml, chainId);
    }

    function resolveOracleOpen(string memory toml, uint256 chainId) external view returns (int256) {
        return Deploy.resolveOracleOpen(toml, chainId);
    }

    function resolveCommitmentLock(string memory toml) external pure returns (uint256) {
        return Deploy.resolveCommitmentLock(toml);
    }
}

/// @notice The per-network config, the one rule every chain-varying protocol address resolves
/// by, and the chain tables of the committed currency file. No fork, no RPC.
/// @dev WHAT THIS PINS AND WHAT IT CANNOT. It pins which constant each network selects, every
/// branch of `resolve`, and which `rwa` / `oracle` the currency file carries per chain, plus the
/// per-chain `oracle_open` and `premium`. It cannot pin that those addresses hold code on
/// the live chain; that is `test/Addresses.t.sol` and `test/Sepolia.t.sol` on forks, and the
/// scripts' own code checks before a broadcast.
contract NetworkConfigTest is Test {
    string internal constant CURRENCY_CONFIG_PATH = "config/ngn.config.toml";

    NetworkConfigWrapper internal wrapper;
    string internal currencyToml;

    /// @dev Two addresses that hold code, standing in for a rented and a supplied dependency.
    address internal mapped;
    address internal supplied;

    function setUp() public {
        wrapper = new NetworkConfigWrapper();
        currencyToml = vm.readFile(CURRENCY_CONFIG_PATH);
        mapped = address(wrapper);
        supplied = address(this);
    }

    function test_networkConfig_baseMapsEveryDependency() public view {
        Deploy.NetworkConfig memory network = wrapper.networkConfig(Addresses.BASE);
        assertEq(network.usdc, Addresses.USDC, "usdc");
        assertEq(network.poolManager, Addresses.POOL_MANAGER, "poolmanager");
        assertEq(network.positionManager, Addresses.POSITION_MANAGER, "positionmanager");
        assertEq(network.aycVault, Addresses.MORPHO_PRIME_USDC, "ayc vault");
    }

    /// @dev USDC is unmapped although Circle deploys it on Base Sepolia: the testnet float runs
    /// over the mock, so a run without `USDC=` must be refused rather than rebound to Circle's.
    function test_networkConfig_baseSepoliaMapsOnlyTheRentedV4Infra() public view {
        Deploy.NetworkConfig memory network = wrapper.networkConfig(Addresses.BASE_SEPOLIA);
        assertEq(network.poolManager, Addresses.POOL_MANAGER_BASE_SEPOLIA, "poolmanager");
        assertEq(network.positionManager, Addresses.POSITION_MANAGER_BASE_SEPOLIA, "positionmanager");
        assertEq(network.usdc, address(0), "usdc is the operator's");
        assertEq(network.aycVault, address(0), "ayc vault is the operator's");
    }

    function test_networkConfig_unlistedChainIsEmpty() public view {
        Deploy.NetworkConfig memory network = wrapper.networkConfig(31_337);
        assertEq(network.usdc, address(0), "usdc");
        assertEq(network.poolManager, address(0), "poolmanager");
        assertEq(network.positionManager, address(0), "positionmanager");
        assertEq(network.aycVault, address(0), "ayc vault");
    }

    function test_resolve_mappedTakesTheNetworkAddress() public view {
        assertEq(wrapper.resolve(mapped, address(0), "usdc"), mapped);
    }

    function test_resolve_mappedRefusesAnArgument() public {
        vm.expectRevert(bytes("usdc: mapped on this chain, drop the argument"));
        wrapper.resolve(mapped, supplied, "usdc");
    }

    function test_resolve_unmappedTakesTheArgument() public view {
        assertEq(wrapper.resolve(address(0), supplied, "usdc"), supplied);
    }

    function test_resolve_unmappedRefusesAMissingArgument() public {
        vm.expectRevert(bytes("usdc: unmapped on this chain, pass it"));
        wrapper.resolve(address(0), address(0), "usdc");
    }

    function test_resolve_refusesAMappedAddressWithoutCode() public {
        vm.expectRevert(bytes("usdc"));
        wrapper.resolve(makeAddr("codeless"), address(0), "usdc");
    }

    function test_resolve_refusesASuppliedAddressWithoutCode() public {
        vm.expectRevert(bytes("usdc"));
        wrapper.resolve(address(0), makeAddr("codeless"), "usdc");
    }

    /// @dev The mainnet table must name the same cNGN and feed `src/Addresses.sol` carries the
    /// evidence for, so the TOML cannot drift from the constants the fork tests pin.
    function test_resolveCurrency_baseTableIsTheEvidencedConstants() public view {
        ViFiFactory.CurrencyParams memory p = wrapper.resolveCurrency(currencyToml, Addresses.BASE);
        assertEq(p.rwaFiat, Addresses.CNGN, "rwa is cNGN");
        assertEq(wrapper.resolveCurrencyOracle(currencyToml, Addresses.BASE), Addresses.NGN_USD_FEED, "oracle");
    }

    function test_resolveCurrency_baseSepoliaTableIsTheMocks() public view {
        ViFiFactory.CurrencyParams memory p = wrapper.resolveCurrency(currencyToml, Addresses.BASE_SEPOLIA);
        assertEq(p.rwaFiat, 0x40177725C6a68f33F483D1D702aC4aA6A9c0BFa2, "rwa is the MockFiat");
        assertEq(
            wrapper.resolveCurrencyOracle(currencyToml, Addresses.BASE_SEPOLIA),
            0xeeaF87f4f73c22ea2897D566A1DC8F3d1c3Ea6AF,
            "oracle is the MockAggregator"
        );
    }

    /// @dev `premium` and `oracle_open` are per chain, keys in each `[currency.<chainId>]` table: a
    /// chain's premium is stated against that chain's own oracle, so the two tables need not agree.
    /// The Sepolia premium is `O_R / 20` off its `oracle_open`; the mainnet premium is derived off
    /// the live feed instead, so it is pinned as its own value.
    function test_resolveCurrency_rateKeysArePerChain() public view {
        ViFiFactory.CurrencyParams memory base = wrapper.resolveCurrency(currencyToml, Addresses.BASE);
        ViFiFactory.CurrencyParams memory sepolia = wrapper.resolveCurrency(currencyToml, Addresses.BASE_SEPOLIA);
        assertEq(base.code, "NGN", "the code both legs and the id are derived from");
        assertEq(base.issuer, sepolia.issuer, "issuer");
        assertEq(base.provision, sepolia.provision, "provision");
        assertEq(base.buffer, sepolia.buffer, "buffer");
        assertEq(base.ssammA, sepolia.ssammA, "A");
        assertEq(base.vpammTickSpacing, sepolia.vpammTickSpacing, "tick spacing");
        assertEq(base.premium, 66_650_670_505_745_287_797, "the mainnet premium is its own stated value");
        assertEq(
            sepolia.premium,
            uint256(1e26) / uint256(wrapper.resolveOracleOpen(currencyToml, Addresses.BASE_SEPOLIA)) / 20,
            "the Sepolia premium is O_R / 20 off that chain's oracle_open"
        );
    }

    function test_resolveCurrency_refusesAChainWithNoTable() public {
        vm.expectRevert(bytes("currency: no table for this chain"));
        wrapper.resolveCurrency(currencyToml, 31_337);
        vm.expectRevert(bytes("currency: no table for this chain"));
        wrapper.resolveCurrencyOracle(currencyToml, 31_337);
    }

    /// @dev `tau`, an `SSAMMHook` constructor argument the mine needs before the hook exists
    /// (D117), separate from `resolveCurrency` for that reason.
    function test_resolveCommitmentLock_readsTheConfiguredTau() public view {
        assertEq(wrapper.resolveCommitmentLock(currencyToml), 7 days, "tau from config/ngn.config.toml");
    }

    /// @dev Guarded here rather than left to `ViFiFactory`: an under-floor `tau` would still mine
    /// and deploy a real `SSAMMHook` before `createCurrency` ever reads it back off the hook and
    /// refuses `CommitmentLockTooShort` -- a wasted broadcast this catches one frame earlier.
    function test_resolveCommitmentLock_refusesUnderOneDay() public {
        string memory badToml = "[currency.ssamm]\ncommitment_lock = 3600\n";
        vm.expectRevert(bytes("commitment_lock"));
        wrapper.resolveCommitmentLock(badToml);
    }
}
