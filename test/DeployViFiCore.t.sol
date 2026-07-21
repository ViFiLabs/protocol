// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Test} from "@forge-std/Test.sol";
import {DeployViFiCore} from "script/DeployViFiCore.s.sol";

/// @dev Exercises the deploy script itself: the post-deploy self-test asserts are only worth
/// anything if something runs them. Config is injected via `setConfigToml`, so the suite never
/// reads or writes a tracked file.
contract DeployViFiCoreTest is Test {
    DeployViFiCore internal deployScript;

    string internal constant GOVERNANCE_ADDR = "0x00000000000000000000000000000000000000A1";

    /// @dev Base Sepolia. Chain ids live at the invocation layer (Makefile recipes), so tests pin
    /// them literally rather than importing a registry.
    uint256 internal constant TEST_CHAIN_ID = 84_532;

    function setUp() public {
        deployScript = new DeployViFiCore();
        vm.chainId(TEST_CHAIN_ID);
    }

    function _configWithOwner(string memory owner) internal pure returns (string memory) {
        return string.concat("[owner]\naddress = \"", owner, "\"\n");
    }

    function test_run_deploysCoreBoundToConfiguredGovernance() public {
        deployScript.setConfigToml(_configWithOwner(GOVERNANCE_ADDR));

        DeployViFiCore.Deployment memory d = deployScript.run();

        assertEq(d.governance, vm.parseAddress(GOVERNANCE_ADDR));
        assertEq(d.core.governance(), d.governance);
        assertEq(d.chainId, TEST_CHAIN_ID);
        assertGt(address(d.core).code.length, 0);
    }

    /// @dev The config gate must reject an unset owner BEFORE broadcasting, not leave the core to
    /// revert on it downstream.
    function test_run_revertsIfConfiguredOwnerIsZero() public {
        deployScript.setConfigToml(_configWithOwner("0x0000000000000000000000000000000000000000"));

        vm.expectRevert(bytes("config: owner.address unset"));
        deployScript.run();
    }

    /// @dev Regression: a run must leave `config.toml` byte-for-byte intact, comments and all.
    /// `vm.writeToml` rebuilds the file from parsed values and silently strips every comment, so
    /// the script writes the JSON registry instead and treats this file as read-only. The file's
    /// primary guard is fs_permissions (read-only grant in foundry.toml); this test also catches
    /// that grant being widened.
    function test_run_leavesConfigTomlByteForByteIntact() public {
        string memory path = "config.toml";
        string memory before = vm.readFile(path);
        assertTrue(bytes(before).length > 0, "fixture: config.toml unreadable");
        // Guard the guard: if the file ever loses its comments, this test proves nothing.
        assertTrue(vm.contains(before, "#"), "fixture: config.toml has no comments to protect");

        deployScript.setConfigToml(_configWithOwner(GOVERNANCE_ADDR));
        deployScript.run();

        assertEq(vm.readFile(path), before, "config.toml was modified by a run");
    }
}
