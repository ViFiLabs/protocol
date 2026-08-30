// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Deployers} from "test/utils/Deployers.sol";
import {ViFiCore} from "src/ViFiCore.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {CoreSlots} from "src/libraries/CoreSlots.sol";
import {Errors} from "src/utils/Errors.sol";

contract ViFiCoreTest is Deployers {
    function setUp() public {
        deployFreshCore();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        constructor                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_constructor_bindsGovernance() public view {
        assertEq(deployedCore.governance(), GOVERNANCE);
    }

    function test_constructor_emitsDeployed() public {
        vm.expectEmit(true, false, false, false);
        emit IViFiCore.Deployed(GOVERNANCE);
        new ViFiCore(GOVERNANCE, TEST_USDC);
    }

    function test_constructor_revertsIfGovernanceIsZero() public {
        vm.expectRevert(Errors.VFC__ZeroGovernance.selector);
        new ViFiCore(address(0), TEST_USDC);
    }

    /// @dev The boundary asset is immutable, so a zero binding would leave
    /// every expansion booking its external leg against address(0).
    function test_constructor_revertsIfUsdcIsZero() public {
        vm.expectRevert(Errors.VFC__ZeroUsdc.selector);
        new ViFiCore(GOVERNANCE, address(0));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Snapshots                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_governance_gas() public {
        deployedCore.governance();
        vm.snapshotGasLastCall("ViFiCore", "governance");
    }

    function test_extsload_single_gas() public {
        bytes32 value = deployedCore.extsload(CoreSlots.aUSlot());
        vm.snapshotGasLastCall("ViFiCore.extsload single");
        assertEq(value, bytes32(0));
    }

    function test_extsload_contiguous_gas() public {
        bytes32[] memory values = deployedCore.extsload(CoreSlots.aUSlot(), 8);
        vm.snapshotGasLastCall("ViFiCore.extsload contiguous 8");
        assertEq(values.length, 8);
    }

    function test_extsload_sparse_gas() public {
        bytes32[] memory slots = new bytes32[](3);
        slots[0] = CoreSlots.aUSlot();
        slots[1] = CoreSlots.tUSlot();
        slots[2] = CoreSlots.rolesSlot();

        bytes32[] memory values = deployedCore.extsload(slots);
        vm.snapshotGasLastCall("ViFiCore.extsload sparse 3");
        assertEq(values.length, 3);
    }

    /// @dev Doubles as the 24 KB deployability gate under FORGE_SNAPSHOT_CHECK.
    function test_viFiCore_bytecodeSize() public {
        vm.snapshotValue("ViFiCore bytecode size", address(deployedCore).code.length);
        assertLt(address(deployedCore).code.length, 24_576);
    }
}
