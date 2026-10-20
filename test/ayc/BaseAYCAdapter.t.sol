// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {Errors} from "src/utils/Errors.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Test} from "@forge-std/Test.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {BaseAYCAdapterHarness, AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";

contract BaseAYCAdapterTest is Test {
    uint256 internal constant MAX_GAIN_BPS = 2_000;
    AdapterAssetMock internal asset;
    BaseAYCAdapterHarness internal adapter;
    FaultyAYCAdapter internal callbackAdapter;
    bool internal callbackWithdraw;
    address internal payee = makeAddr("payee");

    function setUp() public {
        asset = new AdapterAssetMock();
        adapter = new BaseAYCAdapterHarness(address(this), address(asset));
        asset.approve(address(adapter), type(uint256).max);
    }

    function admissionParams(address) external pure returns (DataTypes.AdmissionParams memory) {
        return DataTypes.AdmissionParams(type(uint256).max, MAX_GAIN_BPS, 21 days, 7 days);
    }

    function _deposit(uint256 amount) internal {
        asset.mint(address(this), amount);
        adapter.deposit(amount);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Withdrawal Accounting                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_withdrawExact_preservesYieldAfterAlmostAllPrincipalIsWithdrawn() public {
        _deposit(100_000e6);
        asset.mint(address(adapter), 18_000e6);

        adapter.withdrawExact(99_000e6, payee);

        assertEq(asset.balanceOf(payee), 99_000e6);
        assertApproxEqAbs(adapter.valuationInUSDC(), 19_000e6, 2);
        assertGt(adapter.principal(), 1_000e6, "basis retains the cost of the remaining position");
    }

    function test_withdrawExact_preservesYieldWhenAllNominalPrincipalIsPaid() public {
        _deposit(10_000e6);
        asset.mint(address(adapter), 2_000e6);
        adapter.withdrawExact(10_000e6, payee);
        assertApproxEqAbs(adapter.valuationInUSDC(), 2_000e6, 2);
        assertGt(adapter.principal(), 0, "a position remains after the nominal deposit is paid");
    }

    function test_fuzz_withdrawExact_preservesRealRemainingYield(
        uint256 depositSeed,
        uint256 yieldSeed,
        uint256 fractionSeed
    ) public {
        uint256 deposit = bound(depositSeed, 1e6, 1_000_000e6);
        uint256 gain = deposit * bound(yieldSeed, 0, MAX_GAIN_BPS) / 10_000;
        uint256 payout = deposit * bound(fractionSeed, 0, 10_000) / 10_000;
        _deposit(deposit);
        asset.mint(address(adapter), gain);

        adapter.withdrawExact(payout, payee);

        uint256 remaining = asset.balanceOf(address(adapter));
        assertEq(asset.balanceOf(payee), payout);
        assertLe(adapter.valuationInUSDC(), remaining);
        assertApproxEqAbs(adapter.valuationInUSDC(), remaining, 2, "only basis rounding can hide real value");
        assertLe(payout + adapter.valuationInUSDC(), deposit + deposit * MAX_GAIN_BPS / 10_000);
    }

    function test_withdrawExact_clearsBasisWhenTheWholePositionIsPaid() public {
        _deposit(10_000e6);
        asset.mint(address(adapter), 1_000e6);
        adapter.withdrawExact(11_000e6, payee);
        assertEq(adapter.principal(), 0);
        assertEq(adapter.valuationInUSDC(), 0);

        _deposit(1_000e6);
        asset.mint(address(adapter), 100_000e6);
        assertEq(adapter.valuationInUSDC(), 1_200e6, "a new position has only its own gain allowance");
    }

    function test_withdrawExact_clearsBasisWhenPayoutExceedsAdmittedValue() public {
        _deposit(10_000e6);
        asset.mint(address(adapter), 90_000e6);
        adapter.withdrawExact(20_000e6, payee);
        assertEq(adapter.principal(), 0);
        assertEq(adapter.valuationInUSDC(), 0, "unadmitted donations cannot restore the exhausted allowance");
    }

    function test_withdrawExact_zeroPayoutPreservesBasisAtZeroValue() public {
        _deposit(10_000e6);
        asset.burn(address(adapter), 10_000e6);
        adapter.withdrawExact(0, payee);
        assertEq(adapter.principal(), 10_000e6);
        assertEq(adapter.valuationInUSDC(), 0);
    }

    function test_withdrawExact_failedPaymentRestoresBasis() public {
        _deposit(10_000e6);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, address(adapter), 10_000e6, 20_000e6)
        );
        adapter.withdrawExact(20_000e6, payee);
        assertEq(adapter.principal(), 10_000e6);
        assertEq(adapter.valuationInUSDC(), 10_000e6);
    }

    function test_withdrawExact_lossDoesNotBecomeYield() public {
        _deposit(10_000e6);
        asset.burn(address(adapter), 2_000e6);
        adapter.withdrawExact(4_000e6, payee);
        assertEq(adapter.principal(), 5_000e6);
        assertEq(adapter.valuationInUSDC(), 4_000e6);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Donation Ceiling                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function test_fuzz_valuationInUSDC_boundsDonationAcrossWithdrawals(uint256 depositSeed, uint256 payoutSeed) public {
        uint256 deposit = bound(depositSeed, 1e6, 1_000_000e6);
        _deposit(deposit);
        asset.mint(address(adapter), deposit * 100);
        uint256 ceiling = deposit + deposit * MAX_GAIN_BPS / 10_000;
        assertEq(adapter.valuationInUSDC(), ceiling);
        uint256 payout = bound(payoutSeed, 0, ceiling);

        adapter.withdrawExact(payout, payee);
        asset.mint(address(adapter), deposit * 100);

        assertLe(payout + adapter.valuationInUSDC(), ceiling, "payouts do not renew the donation allowance");
        uint256 basis = adapter.principal();
        assertEq(adapter.valuationInUSDC(), basis + basis * MAX_GAIN_BPS / 10_000);
    }

    function test_valuationInUSDC_smallRepeatedWithdrawalsCannotRenewAllowance() public {
        _deposit(10_000e6);
        asset.mint(address(adapter), 1_000_000e6);
        uint256 ceiling = adapter.valuationInUSDC();
        for (uint256 i = 0; i < 32; i++) {
            adapter.withdrawExact(1, payee);
            asset.mint(address(adapter), 10_000e6);
            assertLe(asset.balanceOf(payee) + adapter.valuationInUSDC(), ceiling);
        }
    }

    function test_deposit_addsOnlyTheNewDepositsAllowance() public {
        _deposit(10_000e6);
        asset.mint(address(adapter), 1_000_000e6);
        adapter.withdrawExact(9_000e6, payee);
        uint256 before = adapter.valuationInUSDC();
        _deposit(1_000e6);
        assertEq(adapter.valuationInUSDC(), before + 1_200e6);
    }

    function reenter() external {
        if (callbackWithdraw) callbackAdapter.withdrawExact(0, payee);
        else callbackAdapter.deposit(0);
    }

    function test_deposit_refusesReentryAndRestoresPrincipal() public {
        callbackAdapter = new FaultyAYCAdapter(address(this), address(asset));
        callbackAdapter.setReentry(true, false);
        asset.mint(address(this), 100e6);
        asset.approve(address(callbackAdapter), 100e6);
        vm.expectRevert(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
        callbackAdapter.deposit(100e6);
        assertEq(callbackAdapter.principal(), 0);
        assertEq(asset.balanceOf(address(this)), 100e6);
    }

    function test_withdrawExact_refusesReentryAndRestoresPrincipal() public {
        callbackAdapter = new FaultyAYCAdapter(address(this), address(asset));
        asset.mint(address(this), 100e6);
        asset.approve(address(callbackAdapter), 100e6);
        callbackAdapter.deposit(100e6);
        callbackAdapter.setReentry(false, true);
        callbackWithdraw = true;
        vm.expectRevert(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
        callbackAdapter.withdrawExact(10e6, payee);
        assertEq(callbackAdapter.principal(), 100e6);
        assertEq(asset.balanceOf(payee), 0);
    }
}
