// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {AycLibHarness} from "test/utils/AycLibHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

contract AYCWithdrawalFrictionTest is Test {
    MockUSDC internal usdc;
    MockERC4626 internal venue;
    ERC4626Adapter internal adapter;
    address internal donor = makeAddr("donor");

    function setUp() public {
        usdc = new MockUSDC();
        venue = new MockERC4626(IERC20(address(usdc)), "venue", "venue");
        adapter = new ERC4626Adapter(address(this), address(usdc), address(venue));
        usdc.approve(address(adapter), type(uint256).max);
    }

    function admissionParams(address) external pure returns (DataTypes.AdmissionParams memory p) {
        p.maxGainBps = 10_000;
    }

    function test_coarseSharePartPullRefusesExcessConsumption() public {
        usdc.mint(donor, 1_000e6 + 1);
        vm.startPrank(donor);
        usdc.approve(address(venue), type(uint256).max);
        venue.deposit(1, donor);
        usdc.transfer(address(venue), 1_000e6);
        vm.stopPrank();

        usdc.mint(address(this), 10_000e6);
        adapter.deposit(10_000e6);
        uint256 valueBefore = adapter.valuationInUSDC();
        uint256 principalBefore = adapter.principal();
        uint256 donorBefore = venue.previewRedeem(venue.balanceOf(donor));

        vm.expectPartialRevert(bytes4(keccak256("AYCAdapter__WithdrawFrictionExceeded(uint256,uint256)")));
        adapter.withdrawExact(1, address(this));

        assertEq(adapter.valuationInUSDC(), valueBefore);
        assertEq(adapter.principal(), principalBefore);
        assertEq(venue.previewRedeem(venue.balanceOf(donor)), donorBefore);
    }

    function test_atParPartPullIsAllowed() public {
        usdc.mint(address(this), 100e6);
        adapter.deposit(100e6);

        uint256 consumed = adapter.withdrawExact(1e6, address(this));

        assertEq(consumed, 1e6);
        assertEq(adapter.principal(), 99e6);
        assertEq(adapter.valuationInUSDC(), 99e6);
    }

    function test_twoUnitWithdrawalFrictionIsAllowed() public {
        FaultyAYCAdapter exact = new FaultyAYCAdapter(address(this), address(usdc));
        usdc.mint(address(this), 100e6);
        usdc.approve(address(exact), 100e6);
        exact.deposit(100e6);
        exact.setWithdrawalLoss(2);

        assertEq(exact.withdrawExact(1e6, address(this)), 1e6 + 2);
        assertEq(exact.principal(), 99e6);
        assertEq(exact.valuationInUSDC(), 99e6 - 2);

        exact.setWithdrawalLoss(3);
        uint256 beforeValue = exact.valuationInUSDC();
        uint256 beforePrincipal = exact.principal();
        vm.expectRevert(abi.encodeWithSelector(Errors.AYCAdapter__WithdrawFrictionExceeded.selector, 1e6, 1e6 + 3));
        exact.withdrawExact(1e6, address(this));
        assertEq(exact.valuationInUSDC(), beforeValue);
        assertEq(exact.principal(), beforePrincipal);
    }
}

contract AYCWithdrawalFrictionFundingTest is Test {
    MockUSDC internal usdc;
    AycLibHarness internal core;
    MockERC4626 internal venue;
    ERC4626Adapter internal adapter;
    address internal donor = makeAddr("donor");

    function setUp() public {
        usdc = new MockUSDC();
        core = new AycLibHarness(IERC20(address(usdc)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
        venue = new MockERC4626(IERC20(address(usdc)), "coarse", "coarse");
        adapter = new ERC4626Adapter(address(core), address(usdc), address(venue));
        usdc.mint(donor, 1_000e6 + 1);
        vm.startPrank(donor);
        usdc.approve(address(venue), type(uint256).max);
        venue.deposit(1, donor);
        usdc.transfer(address(venue), 1_000e6);
        vm.stopPrank();

        usdc.mint(address(core), 10_000e6);
        core.listAdapter(address(adapter), DataTypes.AdmissionParams(10_000e6, 10_000, 21 days, 7 days));
        core.deployIdle(address(adapter), 10_000e6);
    }

    function test_fundEmptiesCoarseVenueWithoutFrictionOrDonorProfit() public {
        uint256 live = adapter.valuationInUSDC();
        uint256 donorBefore = venue.previewRedeem(venue.balanceOf(donor));
        uint256 markedBefore = core.aycMarked(address(adapter));
        assertEq(usdc.balanceOf(address(core)), 0);

        assertEq(core.fund(1), 0);

        assertEq(usdc.balanceOf(address(core)), live);
        assertEq(adapter.principal(), 0);
        assertEq(adapter.valuationInUSDC(), 0);
        assertEq(venue.balanceOf(address(adapter)), 0);
        uint256 donorAfter = venue.previewRedeem(venue.balanceOf(donor));
        assertLe(donorAfter, donorBefore + 1);
        assertLt(donorAfter, 1_000e6 + 1);
        assertEq(core.aycMarked(address(adapter)), 0);
        assertEq(core.pendingGain(), live > markedBefore ? live - markedBefore : 0);
    }

    /// @dev Value above the gain ceiling is never counted, so a part pull above it spends that surplus.
    /// The counted value and the watermark hold within the two-unit bound; the donor's gain comes only
    /// from the uncounted surplus.
    function test_partPullAboveTheGainCeilingLeavesTheCountedValueInPlace() public {
        usdc.mint(address(venue), 15_000e6);
        uint256 live = adapter.valuationInUSDC();
        uint256 surplus = venue.previewRedeem(venue.balanceOf(address(adapter))) - live;
        uint256 markedBefore = core.aycMarked(address(adapter));
        uint256 donorBefore = venue.previewRedeem(venue.balanceOf(donor));

        assertEq(live, 20_000e6);
        assertLe(core.fund(1), 2);

        assertApproxEqAbs(adapter.valuationInUSDC(), live, 2);
        assertApproxEqAbs(core.aycMarked(address(adapter)), markedBefore, 2);
        uint256 donorAfter = venue.previewRedeem(venue.balanceOf(donor));
        assertGt(donorAfter, donorBefore);
        assertLe(donorAfter - donorBefore, surplus);
    }

    function test_fundRetriesFullValueEvenWhenLiquidityReportCapsThePartialPull() public {
        uint256 live = adapter.valuationInUSDC();
        vm.mockCall(
            address(venue), abi.encodeWithSelector(IERC4626.maxWithdraw.selector, address(adapter)), abi.encode(1)
        );

        assertEq(core.fund(1), 0);
        assertEq(usdc.balanceOf(address(core)), live);
        assertEq(adapter.principal(), 0);
    }

    function test_fullPullKeepsAnUnmarkedLossForTheNextMark() public {
        uint256 marked = core.aycMarked(address(adapter));
        vm.prank(address(venue));
        usdc.transfer(address(0xdead), 100e6);
        uint256 live = adapter.valuationInUSDC();
        assertLt(live, marked);

        assertEq(core.fund(1), 0);

        assertEq(adapter.principal(), 0);
        assertEq(core.aycMarked(address(adapter)), marked - live);
        assertEq(core.aycValue(), 0);
        assertEq(core.pendingGain(), 0);
    }

    function test_fullPullCarriesUnmarkedGainWithoutChargingFriction() public {
        uint256 marked = core.aycMarked(address(adapter));
        usdc.mint(address(venue), 10e6);
        uint256 live = adapter.valuationInUSDC();
        assertGt(live, marked);

        assertEq(core.fund(1), 0);

        assertEq(adapter.principal(), 0);
        assertEq(core.aycMarked(address(adapter)), 0);
        assertEq(core.pendingGain(), live - marked);
        assertEq(usdc.balanceOf(address(core)), live);
    }

    function test_fundSkipsCoarseVenueWhenFullPullIsRefused() public {
        uint256 live = adapter.valuationInUSDC();
        bytes memory fullReason = abi.encodeWithSignature("Error(string)", "full refused");
        vm.mockCallRevert(
            address(venue),
            abi.encodeWithSelector(IERC4626.withdraw.selector, live, address(core), address(adapter)),
            fullReason
        );
        MockERC4626 secondVenue = new MockERC4626(IERC20(address(usdc)), "second", "second");
        ERC4626Adapter second = new ERC4626Adapter(address(core), address(usdc), address(secondVenue));
        usdc.mint(address(core), 100e6);
        core.listAdapter(address(second), DataTypes.AdmissionParams(100e6, 0, 21 days, 7 days));
        core.deployIdle(address(second), 100e6);

        assertEq(core.fund(1e6), 0);
        assertEq(adapter.principal(), 10_000e6);
        assertEq(adapter.valuationInUSDC(), live);
        assertEq(second.principal(), 99e6);
        assertEq(usdc.balanceOf(address(core)), 1e6);
    }

    function test_fundReportsTheFullPullFailureWhenNoVenueCanPay() public {
        uint256 live = adapter.valuationInUSDC();
        bytes memory fullReason = abi.encodeWithSignature("Error(string)", "full refused");
        vm.mockCallRevert(
            address(venue),
            abi.encodeWithSelector(IERC4626.withdraw.selector, live, address(core), address(adapter)),
            fullReason
        );

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.VenueCannotPay.selector, 0, 1, fullReason));
        core.fund(1);
        assertEq(adapter.principal(), 10_000e6);
    }

    function test_fundDoesNotRetryAnOrdinaryPartialPullFailure() public {
        bytes memory reason = abi.encodeWithSignature("Error(string)", "ordinary refusal");
        vm.mockCallRevert(
            address(adapter), abi.encodeWithSelector(adapter.withdrawExact.selector, 1, address(core)), reason
        );

        vm.expectRevert(abi.encodeWithSelector(MetaVifi.VenueCannotPay.selector, 0, 1, reason));
        core.fund(1);
    }
}

/// @dev An ERC-4626 vault over USDC with 18-decimal shares, the granularity of the listed venues. One share
/// wei is worth far less than one raw USDC unit, even after a donation.
contract WideShareERC4626 is ERC4626 {
    constructor(IERC20 asset_) ERC20("wide", "wide") ERC4626(asset_) {}

    function _decimalsOffset() internal pure override returns (uint8) {
        return 12;
    }
}

contract AYCWithdrawalFrictionFuzzTest is Test {
    uint256 internal constant FRICTION_BOUND = 2;

    MockUSDC internal usdc;
    AycLibHarness internal core;
    address internal donor = makeAddr("donor");

    function setUp() public {
        usdc = new MockUSDC();
        core = new AycLibHarness(IERC20(address(usdc)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
    }

    /// @dev The donor holds the seed shares and donates, then the core lists the venue and deploys into it.
    function _fund(IERC4626 venue, uint256 donation, uint256 deposit) internal returns (ERC4626Adapter adapter) {
        adapter = new ERC4626Adapter(address(core), address(usdc), address(venue));
        usdc.mint(donor, 1 + donation);
        vm.startPrank(donor);
        usdc.approve(address(venue), type(uint256).max);
        venue.deposit(1, donor);
        usdc.transfer(address(venue), donation);
        vm.stopPrank();

        usdc.mint(address(core), deposit);
        core.listAdapter(address(adapter), DataTypes.AdmissionParams(deposit, 10_000, 21 days, 7 days));
        core.deployIdle(address(adapter), deposit);
    }

    /// @dev Whatever the venue's share price, one claim costs the float at most two raw units, and the
    /// float plus the venue still holds the value the venue had before the claim. A coarse venue is
    /// emptied instead, which charges nothing.
    function test_fuzz_coarseVenueNeverCostsTheFloatMoreThanTwoUnitsPerClaim(
        uint256 donation,
        uint256 deposit,
        uint256 amount
    ) public {
        donation = bound(donation, 0, 1_000e6);
        deposit = bound(deposit, 1_000e6, 10_000e6);
        ERC4626Adapter adapter = _fund(new MockERC4626(IERC20(address(usdc)), "coarse", "coarse"), donation, deposit);
        uint256 valueBefore = adapter.valuationInUSDC();
        amount = bound(amount, 1, valueBefore);

        uint256 friction = core.fund(amount);

        uint256 idle = usdc.balanceOf(address(core));
        assertLe(friction, FRICTION_BOUND);
        assertGe(idle, amount);
        assertGe(idle + adapter.valuationInUSDC() + FRICTION_BOUND, valueBefore);
    }

    /// @dev A venue with 18-decimal shares pays a part pull within the bound at any donation, so the
    /// full-pull fallback never fires and the position stays open.
    function test_fuzz_wideSharesNeverNeedTheFullPull(uint256 donation, uint256 deposit, uint256 amount) public {
        donation = bound(donation, 0, 1_000e6);
        deposit = bound(deposit, 1_000e6, 10_000e6);
        ERC4626Adapter adapter = _fund(new WideShareERC4626(IERC20(address(usdc))), donation, deposit);
        uint256 valueBefore = adapter.valuationInUSDC();
        amount = bound(amount, 1, valueBefore / 2);

        uint256 friction = core.fund(amount);

        assertLe(friction, FRICTION_BOUND);
        assertEq(usdc.balanceOf(address(core)), amount);
        assertGt(adapter.principal(), 0);
        assertApproxEqAbs(adapter.valuationInUSDC(), valueBefore - amount, FRICTION_BOUND);
    }
}
