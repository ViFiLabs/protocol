// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Deployers} from "test/utils/Deployers.sol";
import {ViFiCore} from "src/ViFiCore.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {Errors} from "src/utils/Errors.sol";

contract ViFiCoreTest is Deployers {
    function setUp() public {
        deployFreshCore();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        constructor                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_constructor_bindsGovernance() public view {
        assertEq(core.governance(), GOVERNANCE);
    }

    function test_constructor_emitsDeployed() public {
        vm.expectEmit(true, false, false, false);
        emit IViFiCore.Deployed(GOVERNANCE);
        new ViFiCore(GOVERNANCE);
    }

    function test_constructor_revertsIfGovernanceIsZero() public {
        vm.expectRevert(Errors.VFC__ZeroGovernance.selector);
        new ViFiCore(address(0));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Snapshots                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_governance_gas() public {
        core.governance();
        vm.snapshotGasLastCall("ViFiCore", "governance");
    }

    /// @dev Doubles as the 24 KB deployability gate under FORGE_SNAPSHOT_CHECK.
    function test_viFiCore_bytecodeSize() public {
        vm.snapshotValue("ViFiCore bytecode size", address(core).code.length);
        assertLt(address(core).code.length, 24_576);
    }
}
