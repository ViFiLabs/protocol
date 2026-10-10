// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Addresses} from "src/utils/Addresses.sol";

/// @dev Foundry cannot call `internal` library functions directly, so the chain-resolved views
/// are reached through this thin wrapper.
contract AddressesViewWrapper {
    function usdc() external view returns (address) {
        return Addresses.usdc();
    }

    function poolManager() external view returns (address) {
        return Addresses.poolManager();
    }

    function reclaimVerifier() external view returns (address) {
        return Addresses.reclaimVerifier();
    }
}

/// @notice The chain-resolved views, pure: no fork, no RPC.
/// @dev WHAT THIS PINS AND WHAT IT CANNOT. It pins the mapping — which row each covered chain
/// id resolves to, and that an uncovered chain is refused rather than served a Base address
/// that holds no code. It cannot pin that the Sepolia constants answer the right symbols or
/// hold code on the live chain; that evidence is `docs/sepolia-recon.md` (every row verified
/// with `cast` at block ~46,620,365) and the pre-broadcast `Deploy.checkRentedInfra` guard.
contract AddressesChainTest is Test {
    AddressesViewWrapper internal views;

    function setUp() public {
        views = new AddressesViewWrapper();
    }

    function test_views_resolveBaseMainnetRows() public {
        vm.chainId(Addresses.BASE);
        assertEq(views.usdc(), Addresses.USDC, "usdc");
        assertEq(views.poolManager(), Addresses.POOL_MANAGER, "poolmanager");
    }

    function test_views_resolveBaseSepoliaRows() public {
        vm.chainId(Addresses.BASE_SEPOLIA);
        assertEq(views.usdc(), Addresses.USDC_BASE_SEPOLIA, "usdc");
        assertEq(views.poolManager(), Addresses.POOL_MANAGER_BASE_SEPOLIA, "poolmanager");
    }

    function test_views_resolveArcTestnetRows() public {
        vm.chainId(Addresses.ARC_TESTNET);
        assertEq(views.poolManager(), Addresses.POOL_MANAGER_ARC_TESTNET, "poolmanager");
        assertEq(views.reclaimVerifier(), Addresses.RECLAIM_VERIFIER_ARC_TESTNET, "reclaim verifier");
        vm.expectRevert(abi.encodeWithSelector(Addresses.UnsupportedChain.selector, Addresses.ARC_TESTNET));
        views.usdc();
    }

    function test_views_refuseAnUncoveredChain() public {
        vm.chainId(1);
        vm.expectRevert(abi.encodeWithSelector(Addresses.UnsupportedChain.selector, uint256(1)));
        views.usdc();
        vm.expectRevert(abi.encodeWithSelector(Addresses.UnsupportedChain.selector, uint256(1)));
        views.poolManager();
    }
}
