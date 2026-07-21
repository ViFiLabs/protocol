// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {ViFiCoreDeploy} from "script/helpers/ViFiCoreDeploy.sol";
import {ViFiCore} from "src/ViFiCore.sol";

/// @dev Exercises the shared deploy logic directly - never the script entry point, which stays a
/// thin untested shell around broadcast and logging. The post-deploy `verify` asserts are only
/// worth anything if something runs them, and it is this suite that runs them.
contract ViFiCoreDeployTest is Test {
    string internal constant GOVERNANCE_ADDR = "0x00000000000000000000000000000000000000A1";

    function _configWithOwner(string memory owner) internal pure returns (string memory) {
        return string.concat("[owner]\naddress = \"", owner, "\"\n");
    }

    function test_resolveGovernance_readsOwnerAddress() public pure {
        address governance = ViFiCoreDeploy.resolveGovernance(_configWithOwner(GOVERNANCE_ADDR));

        assertEq(governance, vm.parseAddress(GOVERNANCE_ADDR));
    }

    function test_resolveGovernance_revertsIfOwnerIsZero() public {
        string memory toml = _configWithOwner("0x0000000000000000000000000000000000000000");

        vm.expectRevert(bytes("config: owner.address unset"));
        this.resolveGovernanceExternal(toml);
    }

    function test_deploy_bindsGovernanceAndVerifies() public {
        address governance = vm.parseAddress(GOVERNANCE_ADDR);

        ViFiCore core = ViFiCoreDeploy.deploy(governance);
        ViFiCoreDeploy.verify(core, governance);

        assertEq(core.governance(), governance);
        assertGt(address(core).code.length, 0);
    }

    /// @dev Verifying an address that holds no code must fail rather than read garbage. `core` is
    /// a free parameter, so this is the stale-or-mistyped-address case, not a fabricated one: no
    /// `vm.etch`, just an address nothing was ever deployed to.
    function test_verify_revertsOnAddressWithNoCode() public {
        vm.expectRevert(bytes("core: no code"));
        this.verifyExternal(ViFiCore(address(0xDEAD)), vm.parseAddress(GOVERNANCE_ADDR));
    }

    /// @dev The verify block must actually reject a mismatch, not rubber-stamp whatever deployed.
    function test_verify_revertsOnGovernanceMismatch() public {
        ViFiCore core = ViFiCoreDeploy.deploy(vm.parseAddress(GOVERNANCE_ADDR));

        vm.expectRevert(bytes("core: governance"));
        this.verifyExternal(core, address(0xBEEF));
    }

    /// @dev Library functions are internal; external trampolines give `expectRevert` a call frame.
    function resolveGovernanceExternal(string memory toml) external pure returns (address) {
        return ViFiCoreDeploy.resolveGovernance(toml);
    }

    function verifyExternal(ViFiCore core, address governance) external view {
        ViFiCoreDeploy.verify(core, governance);
    }
}
