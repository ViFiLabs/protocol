// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "test/ForkFixture.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {Errors} from "src/utils/Errors.sol";

contract VifiUSDCIntegrationTest is ForkFixture {
    MetaVifi internal core;
    ViFiLens internal lens;
    ERC4626Adapter internal adapter;

    function setUp() public override {
        super.setUp();
        core = _deployGovernedCore(RR_MAX);
        lens = new ViFiLens(core);
        adapter = new ERC4626Adapter(address(core), Addresses.USDC, 2_000, Addresses.MORPHO_PRIME_USDC);
        core.setAdapter(address(adapter));
        ViFiFactory factory = _deployFactory(core);
        core.setFactory(address(factory));
        _deployKeeper(core, factory);
    }

    function _fillFloat() internal {
        core.setVault(lp);
        fundUSDC(lp, 1_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), type(uint256).max);
        core.putFloat(1_000e6);
        vm.stopPrank();
        core.deployIdle(500e6);
    }

    function _loss(uint256 assets) internal {
        vm.mockCall(
            address(adapter.vault()),
            abi.encodeWithSelector(IERC4626.previewRedeem.selector),
            abi.encode(core.aycValue() - assets)
        );
    }

    function test_reserveFloat_liveLossLimitsFundingBeforeMark() public {
        _fillFloat();
        _loss(300e6);
        uint256 max = core.maxDraw();
        vm.prank(lp);
        assertEq(core.reserveFloat(type(uint256).max), max);
        (uint256 reserved, uint256 backing, bool marked) = core.vaultLiquidity();
        assertEq(reserved, max);
        assertEq(backing, max);
        assertFalse(marked);
        assertEq(lens.unreservedFloat(), 0);
    }

    function test_releaseFloat_releasesOnlyTheReservation() public {
        _fillFloat();
        vm.startPrank(lp);
        core.reserveFloat(400e6);
        uint256 idle = IERC20(Addresses.USDC).balanceOf(address(core));
        uint256 floatBefore = core.aU();
        core.releaseFloat(100e6);
        vm.stopPrank();
        assertEq(core.aResU(), 300e6);
        assertEq(core.aU(), floatBefore);
        assertEq(IERC20(Addresses.USDC).balanceOf(address(core)), idle);
        assertEq(lens.unreservedFloat(), core.maxDraw() - 300e6);
    }

    function test_releaseFloat_rejectsUnboundCallerAndExcess() public {
        _fillFloat();
        vm.expectRevert(MetaVifi.NotVault.selector);
        core.releaseFloat(1);
        vm.prank(lp);
        core.reserveFloat(100e6);
        vm.prank(lp);
        vm.expectRevert(abi.encodeWithSelector(Errors.Vault__ReleaseExceedsReserve.selector, 100e6 + 1, 100e6));
        core.releaseFloat(100e6 + 1);
        assertEq(core.aResU(), 100e6);
    }

    function test_reserveFloat_lossAndRecoveryKeepNominalPromise() public {
        _fillFloat();
        vm.prank(lp);
        core.reserveFloat(900e6);
        _loss(300e6);
        keeper.markYield();
        assertGt(core.aResU(), core.aU());
        assertEq(lens.unreservedFloat(), 0);
        assertEq(core.deployableFloat(), 0);
        vm.prank(lp);
        assertEq(core.reserveFloat(1e6), 0);
        uint256 deficit = core.aResU() - core.aU();
        fundUSDC(lp, deficit);
        vm.prank(lp);
        core.putFloat(deficit);
        (uint256 reserved, uint256 backing, bool marked) = core.vaultLiquidity();
        assertEq(backing, reserved);
        assertTrue(marked);
    }

    function test_deployIdle_markedLossPreservesNominalReservations() public {
        _fillFloat();
        vm.prank(lp);
        core.reserveFloat(900e6);
        _loss(300e6);
        keeper.markYield();
        uint256 floatBefore = core.aU();
        uint256 reservedBefore = core.aResU();
        assertGt(reservedBefore, floatBefore);

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.FrictionExceedsFloat.selector, 1e6, 0));
        core.deployIdle(1e6);

        assertEq(core.aU(), floatBefore);
        assertEq(core.aResU(), reservedBefore);
    }

    function test_fulfillEpoch_realCoreRequiresLossMark() public {
        VifiUSDC vault = new VifiUSDC(address(core), Addresses.USDC, 1 days, 2 days);
        core.setVault(address(vault));
        fundUSDC(lp, 1_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
        vault.deposit(1_000e6, lp);
        vault.requestRedeem(100e18, lp, lp);
        vm.stopPrank();
        core.deployIdle(500e6);
        _loss(300e6);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vm.expectRevert(Errors.Vault__LossNotMarked.selector);
        vault.fulfillEpoch();
        keeper.markYield();
        vault.fulfillEpoch();
        (,,, uint256 price, uint256 obligation,) = vault.epochAt(1);
        assertApproxEqAbs(price, 0.7e18, 2e9);
        assertApproxEqAbs(obligation, 70e6, 1);
    }

    function test_claim_realCoreSuspendsImpairedReservations() public {
        VifiUSDC vault = new VifiUSDC(address(core), Addresses.USDC, 1 days, 2 days);
        core.setVault(address(vault));
        fundUSDC(lp, 1_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
        vault.deposit(1_000e6, lp);
        vault.requestRedeem(900e18, lp, lp);
        vm.stopPrank();
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();
        core.deployIdle(500e6);
        _loss(300e6);
        assertEq(vault.maxRedeem(lp), 0, "custody bound applies before the mark");
        keeper.markYield();
        assertGt(core.aResU(), core.aU());
        assertEq(vault.maxRedeem(lp), 0);
        assertEq(vault.fund(), 0, "no subtraction panic after a loss");
        assertEq(lens.unreservedFloat(), 0);
        assertEq(core.deployableFloat(), 0);
    }
}
