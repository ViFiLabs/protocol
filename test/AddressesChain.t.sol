// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Addresses} from "script/helpers/Addresses.sol";

/// @dev Foundry cannot call `internal` library functions directly, so the chain-resolved view
/// is reached through this thin wrapper.
contract AddressesViewWrapper {
    function reclaimVerifier() external view returns (address) {
        return Addresses.reclaimVerifier();
    }
}

/// @notice The chain-resolved view, pure: no fork, no RPC.
/// @dev WHAT THIS PINS AND WHAT IT CANNOT. It pins the mapping — which row each covered chain
/// id resolves to, and that an uncovered chain is refused rather than served a Base address
/// that holds no code. It cannot pin that the Sepolia constant answers as the verifier or
/// holds code on the live chain; that evidence is `docs/sepolia-recon.md` (every row verified
/// with `cast` at block ~46,620,365) and the pre-broadcast `Deploy.checkRentedInfra` guard.
contract AddressesChainTest is Test {
    AddressesViewWrapper internal views;

    function setUp() public {
        views = new AddressesViewWrapper();
    }

    function test_views_resolveBaseMainnetRows() public {
        vm.chainId(Addresses.BASE);
        assertEq(views.reclaimVerifier(), Addresses.RECLAIM_VERIFIER, "reclaim verifier");
    }

    function test_views_resolveBaseSepoliaRows() public {
        vm.chainId(Addresses.BASE_SEPOLIA);
        assertEq(views.reclaimVerifier(), Addresses.RECLAIM_VERIFIER_BASE_SEPOLIA, "reclaim verifier");
    }

    function test_views_refuseAnUncoveredChain() public {
        vm.chainId(1);
        vm.expectRevert(abi.encodeWithSelector(Addresses.UnsupportedChain.selector, uint256(1)));
        views.reclaimVerifier();
    }
}
