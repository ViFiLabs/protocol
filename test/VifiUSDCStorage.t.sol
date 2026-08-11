// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {VifiUSDC} from "src/VifiUSDC.sol";
import {Errors} from "src/utils/Errors.sol";
import {MockToken} from "test/utils/TokenMocks.sol";
import {MockVifiUSDCCore} from "test/utils/VifiUSDCMocks.sol";

contract VifiUSDCStorageTest is Test {
    address internal constant OWNER = address(0xA11CE);
    address internal constant CURATOR = address(0xC0A7);
    address internal constant GUARDIAN = address(0x6A7D);

    MockToken internal usdc;
    MockVifiUSDCCore internal coreMock;

    function setUp() public {
        usdc = new MockToken("USD Coin", "USDC", 6);
        coreMock = new MockVifiUSDCCore(address(usdc));
    }

    function test_constructor_bindsImmutableDependenciesAndRoles() public {
        VifiUSDC vault = _deploy(IViFiCore(address(coreMock)), IERC20Metadata(address(usdc)), OWNER, CURATOR, GUARDIAN);

        assertEq(address(vault.core()), address(coreMock));
        assertEq(vault.usdc(), address(usdc));
        assertEq(vault.owner(), OWNER);
        assertEq(vault.curator(), CURATOR);
        assertEq(vault.guardian(), GUARDIAN);
    }

    function test_constructor_revertsIfCoreIsZero() public {
        vm.expectRevert(Errors.VUSDC__ZeroCore.selector);
        _deploy(IViFiCore(address(0)), IERC20Metadata(address(usdc)), OWNER, CURATOR, GUARDIAN);
    }

    function test_constructor_revertsIfUsdcIsZero() public {
        vm.expectRevert(Errors.VUSDC__ZeroUsdc.selector);
        _deploy(IViFiCore(address(coreMock)), IERC20Metadata(address(0)), OWNER, CURATOR, GUARDIAN);
    }

    function test_constructor_revertsIfOwnerIsZero() public {
        vm.expectRevert(Errors.VUSDC__ZeroOwner.selector);
        _deploy(IViFiCore(address(coreMock)), IERC20Metadata(address(usdc)), address(0), CURATOR, GUARDIAN);
    }

    function test_constructor_revertsIfCuratorIsZero() public {
        vm.expectRevert(Errors.VUSDC__ZeroCurator.selector);
        _deploy(IViFiCore(address(coreMock)), IERC20Metadata(address(usdc)), OWNER, address(0), GUARDIAN);
    }

    function test_constructor_revertsIfGuardianIsZero() public {
        vm.expectRevert(Errors.VUSDC__ZeroGuardian.selector);
        _deploy(IViFiCore(address(coreMock)), IERC20Metadata(address(usdc)), OWNER, CURATOR, address(0));
    }

    function test_constructor_revertsIfCoreAndVaultUseDifferentAssets() public {
        MockToken otherUsdc = new MockToken("Other USDC", "oUSDC", 6);

        vm.expectRevert(abi.encodeWithSelector(Errors.VUSDC__UsdcMismatch.selector, address(usdc), address(otherUsdc)));
        _deploy(IViFiCore(address(coreMock)), IERC20Metadata(address(otherUsdc)), OWNER, CURATOR, GUARDIAN);
    }

    function test_constructor_revertsIfAssetDoesNotUseSixDecimals() public {
        MockToken wrongScale = new MockToken("Wrong Scale", "WRONG", 18);
        MockVifiUSDCCore matchingCore = new MockVifiUSDCCore(address(wrongScale));

        vm.expectRevert(abi.encodeWithSelector(Errors.VUSDC__InvalidUsdcDecimals.selector, 18));
        _deploy(IViFiCore(address(matchingCore)), IERC20Metadata(address(wrongScale)), OWNER, CURATOR, GUARDIAN);
    }

    function _deploy(IViFiCore core, IERC20Metadata asset, address owner, address curator, address guardian)
        internal
        returns (VifiUSDC)
    {
        return new VifiUSDC(core, asset, owner, curator, guardian);
    }
}
