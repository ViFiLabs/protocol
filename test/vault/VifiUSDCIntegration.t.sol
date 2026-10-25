// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "test/ForkFixture.sol";
import {aycValueOf} from "test/utils/AycViews.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {Errors} from "src/utils/Errors.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Deploy} from "script/helpers/Deploy.sol";

contract VifiUSDCIntegrationTest is ForkFixture {
    MetaVifi internal core;
    ViFiLens internal lens;
    ERC4626Adapter internal adapter;

    function setUp() public override {
        super.setUp();
        core = _deployGovernedCore(RR_MAX);
        lens = new ViFiLens(core);
        adapter = new ERC4626Adapter(address(core), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        core.listAdapter(address(adapter), DataTypes.AdmissionParams(type(uint256).max, 2_000, 21 days, 7 days));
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
        core.deployIdle(address(adapter), 500e6);
    }

    function _loss(uint256 assets) internal {
        vm.mockCall(
            address(adapter.vault()),
            abi.encodeWithSelector(IERC4626.previewRedeem.selector),
            abi.encode(aycValueOf(core) - assets)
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

    /// @dev Ruled 2026-10-06: the reservation is the Vault's last stage. Stage 1 takes only the
    /// 100 of unreserved float; with no currency registered that is the whole Vault claim, so the
    /// other 200 is past it, stays unbooked (#184), and holds the reservation's draw back until
    /// custody returns. A top-up restores the backing; the impairment stays on the books as
    /// unbooked, so fulfilment stays shut until stages 4 and 5 exist.
    function test_reserveFloat_lossAndRecoveryKeepNominalPromise() public {
        _fillFloat();
        vm.prank(lp);
        core.reserveFloat(900e6);
        _loss(300e6);
        keeper.markYield();
        assertEq(core.aResU(), 900e6, "the loss took none of the reservation");
        assertEq(core.aU(), core.aResU(), "stage 1 took only the unreserved float");
        (, uint256 heldBack,) = core.vaultLiquidity();
        assertApproxEqAbs(heldBack, 700e6, 1, "the 200 past the Vault claim holds the reservation's draw back");
        assertEq(lens.unreservedFloat(), 0);
        assertEq(core.deployableFloat(), 0);
        vm.prank(lp);
        assertEq(core.reserveFloat(1e6), 0);
        (uint256 reserved, uint256 short,) = core.vaultLiquidity();
        uint256 deficit = reserved - short;
        fundUSDC(lp, deficit);
        vm.prank(lp);
        core.putFloat(deficit);
        (uint256 reservedAfter, uint256 backing, bool marked) = core.vaultLiquidity();
        assertEq(backing, reservedAfter, "custody backs the whole reservation again");
        assertFalse(marked, "the shortfall past the Vault claim is still unbooked");
    }

    function test_deployIdle_markedLossPreservesNominalReservations() public {
        _fillFloat();
        vm.prank(lp);
        core.reserveFloat(900e6);
        _loss(300e6);
        keeper.markYield();
        uint256 floatBefore = core.aU();
        uint256 reservedBefore = core.aResU();
        assertEq(reservedBefore, floatBefore, "the loss spared the reservation and took the free float");

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.FrictionExceedsFloat.selector, 1e6, 0));
        core.deployIdle(address(adapter), 1e6);

        assertEq(core.aU(), floatBefore);
        assertEq(core.aResU(), reservedBefore);
    }

    function test_fulfillEpoch_realCoreRequiresLossMark() public {
        VifiUSDC vault = new VifiUSDC(address(core), Addresses.USDC, core.governance(), 1 days, 2 days);
        core.setVault(address(vault));
        fundUSDC(lp, 1_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
        vault.deposit(1_000e6, lp);
        vault.requestRedeem(100e18, lp, lp);
        vm.stopPrank();
        core.deployIdle(address(adapter), 500e6);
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
        VifiUSDC vault = new VifiUSDC(address(core), Addresses.USDC, core.governance(), 1 days, 2 days);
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
        core.deployIdle(address(adapter), 500e6);
        _loss(300e6);
        assertEq(vault.maxRedeem(lp), 0, "custody bound applies before the mark");
        keeper.markYield();
        assertEq(core.aResU(), core.aU(), "the loss spared the reservation and took the free float");
        assertEq(vault.maxRedeem(lp), 0, "custody past the Vault claim still holds the claim back");
        assertEq(vault.fund(), 0, "no subtraction panic after a loss");
        assertEq(lens.unreservedFloat(), 0);
        assertEq(core.deployableFloat(), 0);
    }

    /// @dev The last claim, with the float wholly reserved and the dollars in the PSM3 venue, used to
    /// revert with `FrictionExceedsFloat` (issue #333). It now pays the claim less the venue's
    /// rounding, and the books stay square. 5,000e6 is a measured 1-unit PSM3 rounding on this fixture.
    function test_redeem_theLastClaimPaysLessTheVenueFrictionInsteadOfReverting() public {
        SusdsAdapter susds = new SusdsAdapter(address(core), 2_000);
        _listAboveTheRamp(core, address(susds), DataTypes.AdmissionParams(1_000_000e6, 2_000, 21 days, 7 days));
        VifiUSDC vault = new VifiUSDC(address(core), Addresses.USDC, core.governance(), 1 days, 2 days);
        core.setVault(address(vault));
        fundUSDC(lp, 5_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
        uint256 shares = vault.deposit(5_000e6, lp);
        vm.stopPrank();
        core.deployIdle(address(susds), core.deployableFloat());

        vm.prank(lp);
        vault.requestRedeem(shares, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();
        assertEq(core.aResU(), core.aU(), "the claim reserves the whole float");

        uint256 owed = vault.maxWithdraw(lp);
        uint256 before = IERC20(Addresses.USDC).balanceOf(lp);
        vm.prank(lp);
        vault.redeem(shares, lp, lp);

        uint256 received = IERC20(Addresses.USDC).balanceOf(lp) - before;
        assertLt(received, owed, "not vacuous: the venue's rounding was withheld");
        assertGe(received, owed - 10, "and it stays within the cap");
        assertEq(core.aU(), 0, "the float is empty");
    }

    /// @dev A venue that costs more than `MAX_CLAIM_FRICTION` is misreporting. The claim reverts
    /// instead of charging the claimant, and a loss at the cap is withheld.
    function test_redeem_refusesAClaimThatLosesMoreThanTheFrictionCap() public {
        FaultyAYCAdapter lossy = new FaultyAYCAdapter(address(core), Addresses.USDC);
        _listAboveTheRamp(core, address(lossy), DataTypes.AdmissionParams(1_000_000e6, 2_000, 21 days, 7 days));
        VifiUSDC vault = new VifiUSDC(address(core), Addresses.USDC, core.governance(), 1 days, 2 days);
        core.setVault(address(vault));
        fundUSDC(lp, 5_000e6);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
        uint256 shares = vault.deposit(5_000e6, lp);
        vm.stopPrank();
        core.deployIdle(address(lossy), core.deployableFloat());

        vm.prank(lp);
        vault.requestRedeem(shares, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();

        // A donation to the core makes it pull less, which leaves the venue dollars to burn the loss from.
        deal(Addresses.USDC, address(core), IERC20(Addresses.USDC).balanceOf(address(core)) + 100);
        lossy.setWithdrawalLoss(11);
        vm.prank(lp);
        vm.expectRevert(abi.encodeWithSelector(VifiUSDC.ClaimFrictionTooHigh.selector, 11));
        vault.redeem(shares, lp, lp);

        lossy.setWithdrawalLoss(10);
        uint256 owed = vault.maxWithdraw(lp);
        uint256 before = IERC20(Addresses.USDC).balanceOf(lp);
        vm.prank(lp);
        vault.redeem(shares, lp, lp);
        assertEq(owed - (IERC20(Addresses.USDC).balanceOf(lp) - before), 10, "a loss at the cap is withheld");
    }

    /// @dev #231 review, point 4: a whole lifecycle at the COMMITTED `[vault_fees]` row, on the real
    /// core. Both fees land in the purse at exactly their rate of what they were charged on, the
    /// claimant receives the net, and the singleton backing bound holds at every step.
    function test_committedFeeRow_lifecycleBooksBothFeesAndPaysTheNet() public {
        (uint16 entry, uint16 exit_, uint16 mgmt, uint16 perf) = Deploy.vaultFees(vm.readFile("config.toml"));
        assertEq(entry, 25, "fixture: the committed entry fee");
        assertEq(exit_, 25, "fixture: the committed exit fee");

        VifiUSDC vault = new VifiUSDC(address(core), Addresses.USDC, core.governance(), 1 days, 2 days);
        core.setVault(address(vault));
        VifiGovernance(core.governance()).bindVault(address(vault));
        vault.setFees(entry, exit_, mgmt, perf);

        uint256 deposit = 10_000e6;
        fundUSDC(lp, deposit);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), type(uint256).max);
        uint256 shares = vault.deposit(deposit, lp);
        vm.stopPrank();
        uint256 entryFee = (deposit * entry) / 10_000;
        assertEq(core.tU(), entryFee, "the entry fee is 25 bps of the gross deposit");
        _assertBacked("after the deposit");

        vm.prank(lp);
        vault.requestRedeem(shares, lp, lp);
        (, uint64 eligible,,,,) = vault.epochAt(1);
        vm.warp(eligible);
        vault.fulfillEpoch();

        (,,,, uint256 obligation, uint256 paid) = vault.epochAt(1);
        uint256 exitFee = core.tU() - entryFee;
        assertEq(paid, obligation, "the epoch is funded");
        assertEq(vault.pendingManagerFees(), 0, "and every fee is booked");
        assertApproxEqAbs(exitFee, ((obligation + exitFee) * exit_) / 10_000, 1, "the exit fee is 25 bps of the gross");
        _assertBacked("after the strike");

        uint256 before = IERC20(Addresses.USDC).balanceOf(lp);
        uint256 claim = vault.maxRedeem(lp);
        vm.prank(lp);
        vault.redeem(claim, lp, lp);
        assertEq(IERC20(Addresses.USDC).balanceOf(lp) - before, obligation, "the claimant receives the net");
        _assertBacked("after the claim");
    }

    /// @dev Canon's singleton bound with the purse live, `A_U + T_U <= value(USDC) + value(AYC)`;
    /// no currency is registered here, so there is no escrow term.
    function _assertBacked(string memory when) internal view {
        uint256 booked = core.aU() + core.tU();
        uint256 backing = IERC20(Addresses.USDC).balanceOf(address(core)) + aycValueOf(core);
        assertLe(booked, backing, string.concat("M_U <= value(AUM) ", when));
    }
}
