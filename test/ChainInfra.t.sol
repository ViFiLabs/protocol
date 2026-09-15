// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Addresses} from "src/Addresses.sol";
import {Deploy} from "script/helpers/Deploy.sol";

/// @dev Foundry cannot call `internal` library functions directly, so the chain table and the
/// resolver are reached through this thin wrapper.
contract ChainInfraWrapper {
    function chainInfra(uint256 chainId) external pure returns (Deploy.ChainInfra memory) {
        return Deploy.chainInfra(chainId);
    }

    function resolve(address mapped, address supplied, string memory name) external view returns (address) {
        return Deploy.resolve(mapped, supplied, name);
    }
}

/// @notice The per-chain table and the one rule every chain-varying address resolves by. Pure:
/// no fork, no RPC.
/// @dev WHAT THIS PINS AND WHAT IT CANNOT. It pins which constant each row selects and every
/// branch of `resolve`. It cannot pin that a row's addresses hold code on the live chain; that
/// is `test/Addresses.t.sol` and `test/Sepolia.t.sol` on forks, and `resolve`'s own code check
/// before a broadcast.
contract ChainInfraTest is Test {
    ChainInfraWrapper internal wrapper;

    /// @dev Two addresses that hold code, standing in for a rented and a supplied dependency.
    address internal mapped;
    address internal supplied;

    function setUp() public {
        wrapper = new ChainInfraWrapper();
        mapped = address(wrapper);
        supplied = address(this);
    }

    function test_chainInfra_baseMapsEveryDependency() public view {
        Deploy.ChainInfra memory infra = wrapper.chainInfra(Addresses.BASE);
        assertEq(infra.usdc, Addresses.USDC, "usdc");
        assertEq(infra.poolManager, Addresses.POOL_MANAGER, "poolmanager");
        assertEq(infra.positionManager, Addresses.POSITION_MANAGER, "positionmanager");
        assertEq(infra.aycVault, Addresses.MORPHO_PRIME_USDC, "ayc vault");
        assertEq(infra.cngn, Addresses.CNGN, "cngn");
        assertEq(infra.ngnUsdFeed, Addresses.NGN_USD_FEED, "feed");
        assertEq(infra.ngnCurrencyFile, "config/ngn.config.toml", "currency file");
    }

    /// @dev USDC is unmapped although Circle deploys it on Base Sepolia: the testnet float runs
    /// over the mock, so a run without `USDC=` must be refused rather than rebound to Circle's.
    function test_chainInfra_baseSepoliaMapsOnlyTheRentedV4Infra() public view {
        Deploy.ChainInfra memory infra = wrapper.chainInfra(Addresses.BASE_SEPOLIA);
        assertEq(infra.poolManager, Addresses.POOL_MANAGER_BASE_SEPOLIA, "poolmanager");
        assertEq(infra.positionManager, Addresses.POSITION_MANAGER_BASE_SEPOLIA, "positionmanager");
        assertEq(infra.ngnCurrencyFile, "config/ngn.sepolia.config.toml", "currency file");
        assertEq(infra.usdc, address(0), "usdc is the operator's");
        assertEq(infra.aycVault, address(0), "ayc vault is the operator's");
        assertEq(infra.cngn, address(0), "cngn is the operator's");
        assertEq(infra.ngnUsdFeed, address(0), "feed is the operator's");
    }

    function test_chainInfra_unlistedChainIsEmpty() public view {
        Deploy.ChainInfra memory infra = wrapper.chainInfra(31_337);
        assertEq(infra.usdc, address(0), "usdc");
        assertEq(infra.poolManager, address(0), "poolmanager");
        assertEq(infra.positionManager, address(0), "positionmanager");
        assertEq(infra.aycVault, address(0), "ayc vault");
        assertEq(infra.cngn, address(0), "cngn");
        assertEq(infra.ngnUsdFeed, address(0), "feed");
        assertEq(bytes(infra.ngnCurrencyFile).length, 0, "currency file");
    }

    function test_resolve_mappedTakesTheRow() public view {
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
}
