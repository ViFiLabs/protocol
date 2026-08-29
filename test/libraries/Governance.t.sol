// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {Errors} from "src/utils/Errors.sol";
import {GovernanceHarness} from "test/utils/GovernanceHarness.sol";

contract GovernanceTest is Test {
    address internal constant GOVERNANCE = address(0xBEEF);
    address internal constant OWNER = address(0x0A11);
    address internal constant CURATOR = address(0xC0A7);
    address internal constant ALLOCATOR = address(0xA110);
    address internal constant GUARDIAN = address(0x6A4D);
    address internal constant STRANGER = address(0xBAD);

    GovernanceHarness internal governance;

    function setUp() public {
        governance = new GovernanceHarness(GOVERNANCE);
        governance.seedRoles(OWNER, CURATOR, ALLOCATOR, GUARDIAN);
    }

    function test_requireAtLeastCurator_acceptsCuratorAndGovernance() public {
        vm.prank(CURATOR);
        governance.requireAtLeastCurator();

        vm.prank(GOVERNANCE);
        governance.requireAtLeastCurator();
    }

    function test_requireAtLeastCurator_revertsForUnwiredOwner() public {
        vm.prank(OWNER);
        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__NotRole.selector, OWNER, CURATOR));
        governance.requireAtLeastCurator();
    }

    function test_requireAtLeastCurator_revertsForAllocator() public {
        vm.prank(ALLOCATOR);
        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__NotRole.selector, ALLOCATOR, CURATOR));
        governance.requireAtLeastCurator();
    }

    function test_requireAtLeastCurator_revertsForGuardian() public {
        vm.prank(GUARDIAN);
        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__NotRole.selector, GUARDIAN, CURATOR));
        governance.requireAtLeastCurator();
    }

    function test_requireAtLeastCurator_revertsForStranger() public {
        vm.prank(STRANGER);
        vm.expectRevert(abi.encodeWithSelector(Errors.VFC__NotRole.selector, STRANGER, CURATOR));
        governance.requireAtLeastCurator();
    }
}
