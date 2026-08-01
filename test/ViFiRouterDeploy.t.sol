// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {ViFiCore} from "src/ViFiCore.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {ViFiRouterDeploy} from "script/helpers/ViFiRouterDeploy.sol";
import {Addresses} from "script/helpers/Addresses.sol";

/// @notice Covers router configuration resolution, deployment, and verification.
contract ViFiRouterDeployTest is Test {
    function test_resolveCore_readsCommittedBroadcastAddress() public pure {
        string memory json = '{"transactions":[{"contractAddress":"0x00000000000000000000000000000000000000A1"}]}';
        assertEq(address(ViFiRouterDeploy.resolveCore(json)), address(0xA1));
    }

    function test_resolveCore_revertsIfBroadcastAddressIsZero() public {
        string memory json = '{"transactions":[{"contractAddress":"0x0000000000000000000000000000000000000000"}]}';

        vm.expectRevert(bytes("router: core unset"));
        this.resolveCoreExternal(json);
    }

    function test_resolveUsdc_readsCanonicalChainAddress() public pure {
        assertEq(ViFiRouterDeploy.resolveUsdc(8453), Addresses.USDC_BASE);
        assertEq(ViFiRouterDeploy.resolveUsdc(84532), Addresses.USDC_BASE_SEPOLIA);
    }

    function test_resolveUsdc_revertsOnUnsupportedChain() public {
        vm.expectRevert(bytes("router: unsupported chain"));
        this.resolveUsdcExternal(31337);
    }

    function test_coreBroadcastPath_bindsChainId() public pure {
        assertEq(ViFiRouterDeploy.coreBroadcastPath(84532), "broadcast/DeployViFiCore.s.sol/84532/run-latest.json");
        assertEq(ViFiRouterDeploy.coreBroadcastPath(0), "broadcast/DeployViFiCore.s.sol/0/run-latest.json");
    }

    function test_deploy_bindsCoreAndUsdcAndVerifies() public {
        ViFiCore core = new ViFiCore(address(0xBEEF));
        ViFiRouter router = ViFiRouterDeploy.deploy(IViFiCore(address(core)), Addresses.USDC_BASE_SEPOLIA);
        ViFiRouterDeploy.verify(router, IViFiCore(address(core)), Addresses.USDC_BASE_SEPOLIA);

        assertEq(address(router.core()), address(core));
        assertEq(router.usdc(), Addresses.USDC_BASE_SEPOLIA);
    }

    function test_verify_revertsOnAddressWithNoCode() public {
        ViFiCore core = new ViFiCore(address(0xBEEF));

        vm.expectRevert(bytes("router: no code"));
        this.verifyExternal(ViFiRouter(address(0xDEAD)), IViFiCore(address(core)), Addresses.USDC_BASE_SEPOLIA);
    }

    function test_verify_revertsOnCoreMismatch() public {
        ViFiCore core = new ViFiCore(address(0xBEEF));
        ViFiCore otherCore = new ViFiCore(address(0xCAFE));
        ViFiRouter router = ViFiRouterDeploy.deploy(IViFiCore(address(core)), Addresses.USDC_BASE_SEPOLIA);

        vm.expectRevert(bytes("router: core"));
        this.verifyExternal(router, IViFiCore(address(otherCore)), Addresses.USDC_BASE_SEPOLIA);
    }

    function test_verify_revertsOnUsdcMismatch() public {
        ViFiCore core = new ViFiCore(address(0xBEEF));
        ViFiRouter router = ViFiRouterDeploy.deploy(IViFiCore(address(core)), Addresses.USDC_BASE_SEPOLIA);

        vm.expectRevert(bytes("router: usdc"));
        this.verifyExternal(router, IViFiCore(address(core)), Addresses.USDC_BASE);
    }

    // External wrappers expose internal-library reverts to `vm.expectRevert`.
    function resolveCoreExternal(string memory json) external pure returns (IViFiCore) {
        return ViFiRouterDeploy.resolveCore(json);
    }

    function resolveUsdcExternal(uint256 chainId) external pure returns (address) {
        return ViFiRouterDeploy.resolveUsdc(chainId);
    }

    function verifyExternal(ViFiRouter router, IViFiCore core, address usdc) external view {
        ViFiRouterDeploy.verify(router, core, usdc);
    }
}
