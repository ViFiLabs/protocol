// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {AYC_WITHDRAW_FRICTION_MAX} from "src/interfaces/IBaseAYCAdapter.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {AycLibHarness} from "test/utils/AycLibHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {SeededERC4626Adapter} from "test/utils/SeededERC4626Adapter.sol";

/// @dev A coarse position cannot be built through `deposit`, which refuses a venue that credits too little, so these
/// tests seed one straight into the venue: the position of a share price that coarsened after the deposit.
contract AYCWithdrawalFrictionTest is Test {
    MockUSDC internal usdc;
    MockERC4626 internal venue;
    SeededERC4626Adapter internal adapter;
    address internal donor = makeAddr("donor");

    function setUp() public {
        usdc = new MockUSDC();
        venue = new MockERC4626(IERC20(address(usdc)), "venue", "venue");
        adapter = new SeededERC4626Adapter(address(this), address(usdc), address(venue));
        usdc.approve(address(adapter), type(uint256).max);
    }

    function admissionParams(address) external pure returns (DataTypes.AdmissionParams memory p) {
        p.maxGainBps = 10_000;
    }

    function gainCeilingBps(address) external pure returns (uint256) {
        return 10_000;
    }

    function test_coarseSharePartPullRefusesExcessConsumption() public {
        usdc.mint(donor, 1_000e6 + 1);
        vm.startPrank(donor);
        usdc.approve(address(venue), type(uint256).max);
        venue.deposit(1, donor);
        usdc.transfer(address(venue), 1_000e6);
        vm.stopPrank();

        usdc.mint(address(this), 10_000e6);
        adapter.seedPosition(10_000e6);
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
    AycLibHarness internal metaVifi;
    MockERC4626 internal venue;
    SeededERC4626Adapter internal adapter;
    address internal donor = makeAddr("donor");

    function setUp() public {
        usdc = new MockUSDC();
        metaVifi = new AycLibHarness(IERC20(address(usdc)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
        venue = new MockERC4626(IERC20(address(usdc)), "coarse", "coarse");
        adapter = new SeededERC4626Adapter(address(metaVifi), address(usdc), address(venue));
        usdc.mint(donor, 1_000e6 + 1);
        vm.startPrank(donor);
        usdc.approve(address(venue), type(uint256).max);
        venue.deposit(1, donor);
        usdc.transfer(address(venue), 1_000e6);
        vm.stopPrank();

        usdc.mint(address(this), 10_000e6);
        usdc.approve(address(adapter), type(uint256).max);
        metaVifi.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                10_000e6, 10_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        adapter.seedPosition(10_000e6);
        metaVifi.setMarked(address(adapter), Math.min(adapter.valuationInUSDC(), 10_000e6));
    }

    function test_fundEmptiesCoarseVenueWithoutFrictionOrDonorProfit() public {
        uint256 live = adapter.valuationInUSDC();
        uint256 donorBefore = venue.previewRedeem(venue.balanceOf(donor));
        uint256 markedBefore = metaVifi.aycMarked(address(adapter));
        assertEq(usdc.balanceOf(address(metaVifi)), 0);

        assertEq(metaVifi.fund(1), 0);

        assertEq(usdc.balanceOf(address(metaVifi)), live);
        assertEq(adapter.principal(), 0);
        assertEq(adapter.valuationInUSDC(), 0);
        assertEq(venue.balanceOf(address(adapter)), 0);
        uint256 donorAfter = venue.previewRedeem(venue.balanceOf(donor));
        assertLe(donorAfter, donorBefore + 1);
        assertLt(donorAfter, 1_000e6 + 1);
        assertEq(metaVifi.aycMarked(address(adapter)), 0);
        assertEq(metaVifi.pendingGain(), live > markedBefore ? live - markedBefore : 0);
    }

    /// @dev Value above the gain ceiling is never counted, so a part pull above it spends that surplus.
    /// The counted value and the watermark hold within the two-unit bound; the donor's gain comes only
    /// from the uncounted surplus.
    function test_partPullAboveTheGainCeilingLeavesTheCountedValueInPlace() public {
        usdc.mint(address(venue), 15_000e6);
        uint256 live = adapter.valuationInUSDC();
        uint256 surplus = venue.previewRedeem(venue.balanceOf(address(adapter))) - live;
        uint256 markedBefore = metaVifi.aycMarked(address(adapter));
        uint256 donorBefore = venue.previewRedeem(venue.balanceOf(donor));

        assertEq(live, 20_000e6);
        assertLe(metaVifi.fund(1), 2);

        assertApproxEqAbs(adapter.valuationInUSDC(), live, 2);
        assertApproxEqAbs(metaVifi.aycMarked(address(adapter)), markedBefore, 2);
        uint256 donorAfter = venue.previewRedeem(venue.balanceOf(donor));
        assertGt(donorAfter, donorBefore);
        assertLe(donorAfter - donorBefore, surplus);
    }

    function test_fundRetriesFullValueEvenWhenLiquidityReportCapsThePartialPull() public {
        uint256 live = adapter.valuationInUSDC();
        vm.mockCall(
            address(venue), abi.encodeWithSelector(IERC4626.maxWithdraw.selector, address(adapter)), abi.encode(1)
        );

        assertEq(metaVifi.fund(1), 0);
        assertEq(usdc.balanceOf(address(metaVifi)), live);
        assertEq(adapter.principal(), 0);
    }

    function test_fullPullKeepsAnUnmarkedLossForTheNextMark() public {
        uint256 marked = metaVifi.aycMarked(address(adapter));
        vm.prank(address(venue));
        usdc.transfer(address(0xdead), 100e6);
        uint256 live = adapter.valuationInUSDC();
        assertLt(live, marked);

        assertEq(metaVifi.fund(1), 0);

        assertEq(adapter.principal(), 0);
        assertEq(metaVifi.aycMarked(address(adapter)), marked - live);
        assertEq(metaVifi.aycValue(), 0);
        assertEq(metaVifi.pendingGain(), 0);
    }

    function test_fullPullCarriesUnmarkedGainWithoutChargingFriction() public {
        uint256 marked = metaVifi.aycMarked(address(adapter));
        usdc.mint(address(venue), 10e6);
        uint256 live = adapter.valuationInUSDC();
        assertGt(live, marked);

        assertEq(metaVifi.fund(1), 0);

        assertEq(adapter.principal(), 0);
        assertEq(metaVifi.aycMarked(address(adapter)), 0);
        assertEq(metaVifi.pendingGain(), live - marked);
        assertEq(usdc.balanceOf(address(metaVifi)), live);
    }

    function test_fundSkipsCoarseVenueWhenFullPullIsRefused() public {
        uint256 live = adapter.valuationInUSDC();
        bytes memory fullReason = abi.encodeWithSignature("Error(string)", "full refused");
        vm.mockCallRevert(
            address(venue),
            abi.encodeWithSelector(IERC4626.withdraw.selector, live, address(metaVifi), address(adapter)),
            fullReason
        );
        MockERC4626 secondVenue = new MockERC4626(IERC20(address(usdc)), "second", "second");
        ERC4626Adapter second = new ERC4626Adapter(address(metaVifi), address(usdc), address(secondVenue));
        usdc.mint(address(metaVifi), 100e6);
        metaVifi.listAdapter(
            address(second),
            DataTypes.AdmissionParams(100e6, 0, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
        metaVifi.deployIdle(address(second), 100e6);

        assertEq(metaVifi.fund(1e6), 0);
        assertEq(adapter.principal(), 10_000e6);
        assertEq(adapter.valuationInUSDC(), live);
        assertEq(second.principal(), 99e6);
        assertEq(usdc.balanceOf(address(metaVifi)), 1e6);
    }

    function test_fundReportsTheFullPullFailureWhenNoVenueCanPay() public {
        uint256 live = adapter.valuationInUSDC();
        bytes memory fullReason = abi.encodeWithSignature("Error(string)", "full refused");
        vm.mockCallRevert(
            address(venue),
            abi.encodeWithSelector(IERC4626.withdraw.selector, live, address(metaVifi), address(adapter)),
            fullReason
        );

        vm.expectRevert(
            abi.encodeWithSelector(MetaVifi.VenueCannotPay.selector, 0, 1, abi.encodePacked(bytes4(fullReason)))
        );
        metaVifi.fund(1);
        assertEq(adapter.principal(), 10_000e6);
    }

    function test_fundDoesNotRetryAnOrdinaryPartialPullFailure() public {
        bytes memory reason = abi.encodeWithSignature("Error(string)", "ordinary refusal");
        vm.mockCallRevert(
            address(adapter), abi.encodeWithSelector(adapter.withdrawExact.selector, 1, address(metaVifi)), reason
        );

        vm.expectRevert(
            abi.encodeWithSelector(MetaVifi.VenueCannotPay.selector, 0, 1, abi.encodePacked(bytes4(reason)))
        );
        metaVifi.fund(1);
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
    AycLibHarness internal metaVifi;
    address internal donor = makeAddr("donor");

    function setUp() public {
        usdc = new MockUSDC();
        metaVifi = new AycLibHarness(IERC20(address(usdc)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
    }

    /// @dev The donor holds the seed shares and donates, then the core lists the venue and holds a position seeded
    /// straight into it.
    function _fund(IERC4626 venue, uint256 donation, uint256 deposit) internal returns (SeededERC4626Adapter adapter) {
        adapter = new SeededERC4626Adapter(address(metaVifi), address(usdc), address(venue));
        usdc.mint(donor, 1 + donation);
        vm.startPrank(donor);
        usdc.approve(address(venue), type(uint256).max);
        venue.deposit(1, donor);
        usdc.transfer(address(venue), donation);
        vm.stopPrank();

        usdc.mint(address(this), deposit);
        usdc.approve(address(adapter), type(uint256).max);
        metaVifi.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                deposit, 10_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        adapter.seedPosition(deposit);
        metaVifi.setMarked(address(adapter), Math.min(adapter.valuationInUSDC(), deposit));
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
        SeededERC4626Adapter adapter =
            _fund(new MockERC4626(IERC20(address(usdc)), "coarse", "coarse"), donation, deposit);
        uint256 valueBefore = adapter.valuationInUSDC();
        amount = bound(amount, 1, valueBefore);

        uint256 friction = metaVifi.fund(amount);

        uint256 idle = usdc.balanceOf(address(metaVifi));
        assertLe(friction, FRICTION_BOUND);
        assertGe(idle, amount);
        assertGe(idle + adapter.valuationInUSDC() + FRICTION_BOUND, valueBefore);
    }

    /// @dev A venue with 18-decimal shares pays a part pull within the bound at any donation, so the
    /// full-pull fallback never fires and the position stays open.
    function test_fuzz_wideSharesNeverNeedTheFullPull(uint256 donation, uint256 deposit, uint256 amount) public {
        donation = bound(donation, 0, 1_000e6);
        deposit = bound(deposit, 1_000e6, 10_000e6);
        SeededERC4626Adapter adapter = _fund(new WideShareERC4626(IERC20(address(usdc))), donation, deposit);
        uint256 valueBefore = adapter.valuationInUSDC();
        amount = bound(amount, 1, valueBefore / 2);

        uint256 friction = metaVifi.fund(amount);

        assertLe(friction, FRICTION_BOUND);
        assertEq(usdc.balanceOf(address(metaVifi)), amount);
        assertGt(adapter.principal(), 0);
        assertApproxEqAbs(adapter.valuationInUSDC(), valueBefore - amount, FRICTION_BOUND);
    }
}

/// @dev The test contract stands in for the core, so the adapter reads its admission row from here.
contract AYCWithdrawalRoundingTest is Test {
    MockUSDC internal usdc;
    uint256 internal gainBps = 10_000;

    function admissionParams(address) external view returns (DataTypes.AdmissionParams memory p) {
        p.maxGainBps = gainBps;
    }

    function gainCeilingBps(address) external view returns (uint256) {
        return gainBps;
    }

    function setUp() public {
        usdc = new MockUSDC();
    }

    /// @dev A venue with 18-decimal shares: one share quote is within one raw unit of the exact floor, and a
    /// pull consumes at most the USDC it pays plus the withdrawal tolerance, at any gain ceiling, donation
    /// and pull size.
    function test_fuzz_wideShareVaultConsumptionStaysWithinTheBound(
        uint256 principalSeed,
        uint256 donationSeed,
        uint256 gainSeed,
        uint256 pullSeed,
        uint256 countSeed
    ) public {
        WideShareERC4626 vault = new WideShareERC4626(IERC20(address(usdc)));
        ERC4626Adapter adapter = new ERC4626Adapter(address(this), address(usdc), address(vault));
        usdc.approve(address(adapter), type(uint256).max);
        gainBps = bound(gainSeed, 0, 10_000);
        uint256 principal = bound(principalSeed, 1_000, 1e13);
        usdc.mint(address(this), principal);
        adapter.deposit(principal);
        uint256 donation = bound(donationSeed, 0, 3 * principal);
        if (donation != 0) usdc.mint(address(vault), donation);

        uint256 pulls = bound(countSeed, 1, 6);
        for (uint256 i = 0; i < pulls; i++) {
            uint256 value = adapter.valuationInUSDC();
            if (value < 2) break;
            uint256 amount = bound(uint256(keccak256(abi.encode(pullSeed, i))), 1, value - 1);
            if (i % 2 == 0) amount = bound(amount, 1, 50);

            _assertQuoteIsTheExactFloor(vault, adapter);
            uint256 consumed = adapter.withdrawExact(amount, address(this));

            assertLe(consumed > amount ? consumed - amount : 0, AYC_WITHDRAW_FRICTION_MAX, "consumption above bound");
        }
    }

    /// @dev A venue with 6-decimal shares, where one share is worth the share price in raw units. Donations
    /// lift the price over par. Every part pull of 1 to 60 raw units is paid within the tolerance up to a
    /// share price of 3, and at a price of 5 the adapter refuses the pulls that would consume more.
    function test_sixDecimalShareVaultRefusesPartPullsOnlyAtHighSharePrices() public {
        uint256[7] memory gains = [uint256(0), 5_000, 9_900, 10_000, 15_000, 20_000, 40_000];
        uint256 highGain = gains[gains.length - 1];
        for (uint256 k = 0; k < gains.length; k++) {
            MockERC4626 vault = new MockERC4626(IERC20(address(usdc)), "s", "s");
            ERC4626Adapter adapter = new ERC4626Adapter(address(this), address(usdc), address(vault));
            usdc.approve(address(adapter), type(uint256).max);
            gainBps = 100_000;
            address outsider = makeAddr("outsider");
            usdc.mint(outsider, 10_000e6);
            vm.startPrank(outsider);
            usdc.approve(address(vault), type(uint256).max);
            vault.deposit(10_000e6, outsider);
            vm.stopPrank();
            usdc.mint(address(this), 1_000e6);
            adapter.deposit(1_000e6);
            usdc.mint(address(vault), (11_000e6 * gains[k]) / 10_000);

            uint256 refused;
            for (uint256 amount = 1; amount <= 60; amount++) {
                uint256 snapshot = vm.snapshotState();
                try adapter.withdrawExact(amount, address(this)) returns (uint256 consumed) {
                    assertLe(consumed > amount ? consumed - amount : 0, AYC_WITHDRAW_FRICTION_MAX, "accepted excess");
                } catch (bytes memory reason) {
                    assertEq(bytes4(reason), Errors.AYCAdapter__WithdrawFrictionExceeded.selector, "only the bound");
                    refused++;
                }
                vm.revertToState(snapshot);
            }
            if (gains[k] < highGain) assertEq(refused, 0, "no refusal below the high share price");
            else assertGt(refused, 0, "the high share price refuses part pulls");
        }
    }

    function _assertQuoteIsTheExactFloor(ERC4626 vault, ERC4626Adapter adapter) internal view {
        uint256 shares = vault.balanceOf(address(adapter));
        uint256 shareScale = 10 ** (uint256(vault.decimals()) - uint256(usdc.decimals()));
        uint256 numerator = shares * (vault.totalAssets() + 1);
        uint256 denominator = vault.totalSupply() + shareScale;
        uint256 floored = numerator / denominator;
        assertEq(floored, vault.previewRedeem(shares), "previewRedeem is the exact floor");
        assertLt(numerator - floored * denominator, denominator, "deviation below one unit");
    }
}
