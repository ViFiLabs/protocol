// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Vm} from "@forge-std/Vm.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";

/// @dev Test-only: writes an ssAMM hook's scales and reserves straight into its storage, for pool states that no
/// deposit or swap sets up cheaply. It reads them back, so a layout change fails here
library ssAMMSlots {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    // Slot 3 holds wadScale0, wadScale1, the amplification and the lock, from the low bits up; slot 4 holds
    // reserve0 and reserve1.
    bytes32 private constant SCALES_AND_PARAMETERS = bytes32(uint256(3));
    bytes32 private constant RESERVES = bytes32(uint256(4));

    function store(ssAMMHook hook, uint64 s0, uint64 s1, uint128 r0, uint128 r1) internal {
        uint256 parameters = uint256(vm.load(address(hook), SCALES_AND_PARAMETERS)) >> 128;
        uint256 packed = uint256(s0) | (uint256(s1) << 64) | (parameters << 128);
        vm.store(address(hook), SCALES_AND_PARAMETERS, bytes32(packed));
        vm.store(address(hook), RESERVES, bytes32(uint256(r0) | (uint256(r1) << 128)));
        (uint256 read0, uint256 read1) = hook.reserves();
        (uint256 scale0, uint256 scale1) = hook.wadScales();
        require(read0 == r0 && read1 == r1 && scale0 == s0 && scale1 == s1, "ssAMMSlots: layout");
    }

    /// @dev Keeps the pool's frozen scales
    function storeReserves(ssAMMHook hook, uint128 r0, uint128 r1) internal {
        (uint256 s0, uint256 s1) = hook.wadScales();
        store(hook, uint64(s0), uint64(s1), r0, r1);
    }
}
