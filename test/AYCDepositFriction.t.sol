// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {AycLibHarness} from "test/utils/AycLibHarness.sol";
import {ClassicERC4626, FeeOnDepositERC4626, WideShareVault} from "test/utils/AdversarialVaults.sol";
import {DonatingVenue} from "test/utils/DonatingVenue.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";

/// @notice The adapter's deposit refuses a deployment that the venue does not take at par, by more than the
/// stated tolerance, whatever the venue is and whoever moved its price.
contract AYCDepositFrictionTest is Test {
    uint256 internal constant TOLERANCE = 2;
    bytes4 internal constant REFUSED = bytes4(keccak256("AYCAdapter__DepositFrictionExceeded(uint256,uint256)"));

    MockUSDC internal usdc;
    uint256 internal gainBps = 2_000;
    address internal donor = makeAddr("donor");

    /// @dev The test contract stands in for the core, so the adapter reads its admission row from here.
    function admissionParams(address) external view returns (DataTypes.AdmissionParams memory p) {
        p.maxGainBps = gainBps;
    }

    function gainCeilingBps(address) external view returns (uint256) {
        return gainBps;
    }

    function setUp() public {
        usdc = new MockUSDC();
    }

    function _adapter(address venue) internal returns (ERC4626Adapter adapter) {
        adapter = new ERC4626Adapter(address(this), address(usdc), venue);
        usdc.approve(address(adapter), type(uint256).max);
    }

    /// @dev The donor holds `seed` raw shares and then sends `donation` USDC straight to the venue.
    function _prePosition(address venue, uint256 seed, uint256 donation) internal {
        usdc.mint(donor, seed + donation);
        vm.startPrank(donor);
        usdc.approve(venue, type(uint256).max);
        if (seed != 0) ERC4626(venue).deposit(seed, donor);
        usdc.transfer(venue, donation);
        vm.stopPrank();
    }

    function _expectRefusal(uint256 amount, uint256 friction) internal {
        vm.expectRevert(abi.encodeWithSelector(REFUSED, amount, friction));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Share-inflation venues                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev An empty OpenZeppelin vault with 500 USDC donated mints no shares for a 100 USDC deposit.
    function test_deposit_refusesAZeroShareMintOnAnOffsetZeroVault() public {
        MockERC4626 venue = new MockERC4626(IERC20(address(usdc)), "m", "m");
        ERC4626Adapter adapter = _adapter(address(venue));
        _prePosition(address(venue), 0, 500e6);
        usdc.mint(address(this), 100e6);

        _expectRefusal(100e6, 100e6);
        adapter.deposit(100e6);

        assertEq(adapter.principal(), 0, "no principal is booked for a refused deposit");
        assertEq(usdc.balanceOf(address(this)), 100e6, "the USDC stays with the caller");
        assertEq(venue.balanceOf(address(adapter)), 0);
    }

    /// @dev One raw share seeded and 30,000 USDC donated: a 50,000 USDC deposit mints 3 shares worth 48,000.000001
    /// USDC, a shortfall of 1,999.999999 USDC.
    function test_deposit_refusesANonzeroShareShortfall() public {
        MockERC4626 venue = new MockERC4626(IERC20(address(usdc)), "m", "m");
        ERC4626Adapter adapter = _adapter(address(venue));
        _prePosition(address(venue), 1, 30_000e6);
        usdc.mint(address(this), 50_000e6);

        _expectRefusal(50_000e6, 1_999_999_999);
        adapter.deposit(50_000e6);

        assertEq(adapter.principal(), 0);
        assertEq(usdc.balanceOf(address(this)), 50_000e6);
    }

    /// @dev A vault without virtual shares and without a zero-share check: the seed share owns the vault, so the
    /// deposit would mint nothing and the seed holder would redeem it.
    function test_deposit_refusesAClassicVaultThatMintsNoShares() public {
        ClassicERC4626 venue = new ClassicERC4626(IERC20(address(usdc)));
        ERC4626Adapter adapter = _adapter(address(venue));
        _prePosition(address(venue), 1, 50_000e6);
        usdc.mint(address(this), 50_000e6);

        _expectRefusal(50_000e6, 50_000e6);
        adapter.deposit(50_000e6);

        assertEq(venue.balanceOf(address(adapter)), 0);
        assertEq(usdc.balanceOf(address(this)), 50_000e6);
        assertEq(venue.previewRedeem(1), 50_000e6 + 1, "the seed share still owns only what was put in");
    }

    /// @dev Without a donation the same empty vault takes the deposit at par.
    function test_deposit_takesAnUndonatedEmptyVaultAtPar() public {
        MockERC4626 venue = new MockERC4626(IERC20(address(usdc)), "m", "m");
        ERC4626Adapter adapter = _adapter(address(venue));
        usdc.mint(address(this), 100e6);

        adapter.deposit(100e6);

        assertEq(adapter.principal(), 100e6);
        assertEq(venue.balanceOf(address(adapter)), 100e6);
        assertEq(adapter.valuationInUSDC(), 100e6);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Fee-on-deposit                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A 1% deposit fee puts the shortfall at 1,000 raw units on a 100,000 raw deposit.
    function test_deposit_refusesAVenueThatChargesADepositFee() public {
        FeeOnDepositERC4626 venue = new FeeOnDepositERC4626(IERC20(address(usdc)), 100, makeAddr("sink"));
        ERC4626Adapter adapter = _adapter(address(venue));
        usdc.mint(address(this), 100_000);

        _expectRefusal(100_000, 1_000);
        adapter.deposit(100_000);
        assertEq(adapter.principal(), 0);
    }

    /// @dev A fee that rounds to two raw units is inside the tolerance, and one that rounds to three is refused.
    function test_deposit_toleratesAFeeOfTwoRawUnitsAndRefusesThree() public {
        FeeOnDepositERC4626 venue = new FeeOnDepositERC4626(IERC20(address(usdc)), 100, makeAddr("sink"));
        ERC4626Adapter adapter = _adapter(address(venue));
        usdc.mint(address(this), 1_000);

        adapter.deposit(299); // fee floor(2.99) = 2
        assertEq(adapter.principal(), 299);
        assertEq(adapter.valuationInUSDC(), 297);

        _expectRefusal(300, 3);
        adapter.deposit(300); // fee 3
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The tolerance, exactly                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _faulty() internal returns (FaultyAYCAdapter venue) {
        venue = new FaultyAYCAdapter(address(this), address(usdc));
        usdc.mint(address(this), 1_000e6);
        usdc.approve(address(venue), type(uint256).max);
    }

    function test_deposit_toleratesTwoRawUnitsAndRefusesThree() public {
        FaultyAYCAdapter venue = _faulty();
        venue.deposit(100e6);

        venue.setDepositLoss(TOLERANCE);
        venue.deposit(100e6);
        assertEq(venue.principal(), 200e6);
        assertEq(venue.valuationInUSDC(), 200e6 - TOLERANCE);

        venue.setDepositLoss(TOLERANCE + 1);
        _expectRefusal(100e6, TOLERANCE + 1);
        venue.deposit(100e6);
        assertEq(venue.principal(), 200e6, "a refusal leaves the basis alone");
    }

    /// @dev A venue whose value falls during the deposit by more than the amount: the shortfall is the amount plus
    /// the fall.
    function test_deposit_refusesAValueThatFallsBelowItsLevelBeforeTheDeposit() public {
        FaultyAYCAdapter venue = _faulty();
        venue.deposit(100e6);
        venue.setDepositLoss(120e6);

        _expectRefusal(100e6, 120e6);
        venue.deposit(100e6);
        assertEq(venue.principal(), 100e6);
    }

    /// @dev A venue already above its gain ceiling counts the whole deposit when it is made, so an honest deposit is
    /// not refused for the surplus.
    function test_deposit_isNotRefusedWhileTheVenueSitsAboveItsCeiling() public {
        FaultyAYCAdapter venue = _faulty();
        venue.deposit(100e6);
        usdc.mint(address(venue), 100e6); // 100% over a 20% ceiling

        venue.deposit(100e6);

        assertEq(venue.principal(), 200e6);
        assertEq(venue.valuationInUSDC(), 240e6, "the ceiling rises by the deposit and its allowance");
    }

    /// @dev A venue far above its gain ceiling that credits nothing for a deposit is still refused: the surplus
    /// does not hide the shortfall.
    function test_deposit_refusesAZeroCreditWhileTheVenueSitsAboveItsCeiling() public {
        FaultyAYCAdapter venue = _faulty();
        venue.deposit(100e6);
        usdc.mint(address(venue), 200e6); // 200% over a 20% ceiling
        venue.setDepositLoss(100e6);

        _expectRefusal(100e6, 100e6);
        venue.deposit(100e6);
        assertEq(venue.principal(), 100e6);
    }

    /// @dev Zero is a valid amount and carries no friction.
    function test_deposit_acceptsZero() public {
        FaultyAYCAdapter venue = _faulty();
        venue.deposit(0);
        assertEq(venue.principal(), 0);
    }

    function test_deposit_isStillCoreOnly() public {
        FaultyAYCAdapter venue = _faulty();
        vm.prank(donor);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYCAdapter__NotMetaVifi.selector));
        venue.deposit(1);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Honest friction                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Share unit worth at most one raw USDC at listing, as the admission rule requires. Another holder owns
    /// the supply; later donations lift the price over par up to the gain ceiling. The adapter never refuses and
    /// the value it records is within the tolerance of the deposit.
    function test_fuzz_deposit_anHonestSixDecimalVaultIsNeverRefused(
        uint256 ceilingSeed,
        uint256 outsiderSeed,
        uint256 donationSeed,
        uint256 depositSeed
    ) public {
        gainBps = ceilingSeed % 2 == 0 ? 2_000 : 10_000;
        MockERC4626 venue = new MockERC4626(IERC20(address(usdc)), "m", "m");
        ERC4626Adapter adapter = _adapter(address(venue));
        uint256 outsider = bound(outsiderSeed, 1e6, 1_000_000e6);
        _prePosition(address(venue), outsider, 0);
        usdc.mint(address(venue), (outsider * bound(donationSeed, 0, gainBps)) / 10_000);

        for (uint256 i = 0; i < 3; i++) {
            uint256 amount = bound(uint256(keccak256(abi.encode(depositSeed, i))), 1e6, 500_000e6);
            usdc.mint(address(this), amount);
            uint256 valueBefore = adapter.valuationInUSDC();
            adapter.deposit(amount);
            uint256 rise = adapter.valuationInUSDC() - valueBefore;
            assertGe(rise + TOLERANCE, amount, "recorded value within the tolerance of the deposit");
        }
    }

    /// @dev A venue with 18-decimal shares, as the launch venue has, is never off by more than one raw unit at any
    /// donation.
    function test_fuzz_deposit_aWideShareVaultLosesAtMostOneRawUnit(
        uint256 outsiderSeed,
        uint256 donationSeed,
        uint256 depositSeed
    ) public {
        WideShareVault venue = new WideShareVault(IERC20(address(usdc)));
        ERC4626Adapter adapter = _adapter(address(venue));
        gainBps = 10_000;
        uint256 outsider = bound(outsiderSeed, 1e6, 1_000_000e6);
        _prePosition(address(venue), outsider, 0);
        usdc.mint(address(venue), (outsider * bound(donationSeed, 0, 10_000)) / 10_000);

        for (uint256 i = 0; i < 3; i++) {
            uint256 amount = bound(uint256(keccak256(abi.encode(depositSeed, i))), 1, 500_000e6);
            usdc.mint(address(this), amount);
            uint256 valueBefore = adapter.valuationInUSDC();
            adapter.deposit(amount);
            assertGe(adapter.valuationInUSDC() - valueBefore + 1, amount, "at most one raw unit lost");
        }
    }
}

/// @notice The core's deployIdle through the real library: a refused deposit leaves every ledger as it was and the
/// Allocator deploys elsewhere.
contract AYCDepositFrictionCoreTest is Test {
    MockUSDC internal usdc;
    AycLibHarness internal metaVifi;
    address internal donor = makeAddr("donor");

    function setUp() public {
        usdc = new MockUSDC();
        metaVifi = new AycLibHarness(IERC20(address(usdc)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
    }

    function _list(address venue, uint256 cap) internal returns (ERC4626Adapter adapter) {
        adapter = new ERC4626Adapter(address(metaVifi), address(usdc), venue);
        metaVifi.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(cap, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
    }

    function test_deployIdle_refusesADonatedVenueAndLeavesTheLedgerAlone() public {
        usdc.mint(address(metaVifi), 1_000e6);
        MockERC4626 venue = new MockERC4626(IERC20(address(usdc)), "m", "m");
        ERC4626Adapter adapter = _list(address(venue), 1_000e6);
        usdc.mint(donor, 500e6);
        vm.prank(donor);
        usdc.transfer(address(venue), 500e6);

        vm.expectRevert(
            abi.encodeWithSelector(
                bytes4(keccak256("AYCAdapter__DepositFrictionExceeded(uint256,uint256)")), 100e6, 100e6
            )
        );
        metaVifi.deployIdle(address(adapter), 100e6);

        assertEq(usdc.balanceOf(address(metaVifi)), 1_000e6, "the float is intact");
        assertEq(metaVifi.aycMarked(address(adapter)), 0);
        assertEq(adapter.principal(), 0);
        metaVifi.delistAdapter(address(adapter)); // no stranded principal keeps the venue listed
    }

    /// @dev A donation to one venue blocks deployments into it only: the next venue takes the deployment at par.
    function test_deployIdle_aRefusedVenueDoesNotBlockTheNextOne() public {
        usdc.mint(address(metaVifi), 1_000e6);
        MockERC4626 donated = new MockERC4626(IERC20(address(usdc)), "donated", "donated");
        MockERC4626 clean = new MockERC4626(IERC20(address(usdc)), "clean", "clean");
        ERC4626Adapter first = _list(address(donated), 1_000e6);
        ERC4626Adapter second = _list(address(clean), 1_000e6);
        usdc.mint(donor, 500e6);
        vm.prank(donor);
        usdc.transfer(address(donated), 500e6);

        vm.expectPartialRevert(bytes4(keccak256("AYCAdapter__DepositFrictionExceeded(uint256,uint256)")));
        metaVifi.deployIdle(address(first), 100e6);

        assertEq(metaVifi.deployIdle(address(second), 100e6), 0);
        assertEq(second.principal(), 100e6);
        assertEq(metaVifi.aycMarked(address(second)), 100e6);
    }

    function test_deployIdle_booksTheToleratedFrictionAndRefusesTheRest() public {
        usdc.mint(address(metaVifi), 1_000e6);
        FaultyAYCAdapter venue = new FaultyAYCAdapter(address(metaVifi), address(usdc));
        metaVifi.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(
                1_000e6, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );

        venue.setDepositLoss(2);
        assertEq(metaVifi.deployIdle(address(venue), 100e6), 2, "friction at the tolerance is booked");
        assertEq(metaVifi.aycMarked(address(venue)), 100e6 - 2);

        venue.setDepositLoss(3);
        vm.expectRevert(
            abi.encodeWithSelector(bytes4(keccak256("AYCAdapter__DepositFrictionExceeded(uint256,uint256)")), 100e6, 3)
        );
        metaVifi.deployIdle(address(venue), 100e6);
        assertEq(venue.principal(), 100e6);
        assertEq(metaVifi.aycMarked(address(venue)), 100e6 - 2);
    }

    /// @dev The venue holds 100 USDC donated before the core's first deployment, so its principal is zero, and it
    /// credits nothing for the 100 USDC deployed. The donated balance does not hide the shortfall.
    function test_deployIdle_refusesAZeroCreditIntoADonatedEmptyPosition() public {
        usdc.mint(address(metaVifi), 1_000e6);
        FaultyAYCAdapter venue = new FaultyAYCAdapter(address(metaVifi), address(usdc));
        metaVifi.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(
                1_000e6, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        usdc.mint(address(venue), 100e6);
        venue.setDepositLoss(100e6);

        vm.expectRevert(
            abi.encodeWithSelector(
                bytes4(keccak256("AYCAdapter__DepositFrictionExceeded(uint256,uint256)")), 100e6, 100e6
            )
        );
        metaVifi.deployIdle(address(venue), 100e6);

        assertEq(usdc.balanceOf(address(metaVifi)), 1_000e6, "the float is whole");
        assertEq(venue.principal(), 0, "no principal is booked");
        assertEq(metaVifi.aycMarked(address(venue)), 0);
    }

    /// @dev A deposit that also lifts the venue's value by 500 USDC (60 USDC lost, 500 USDC donated in the same
    /// call) is credited at most the 100 USDC sent. The core books no friction, and its idle USDC plus the venue's
    /// value is conserved up to the tolerance.
    function test_deployIdle_creditsNoMoreThanTheAmountWhenADonationExceedsTheLoss() public {
        usdc.mint(address(metaVifi), 1_000e6);
        DonatingVenue venue = new DonatingVenue(address(metaVifi), address(usdc));
        metaVifi.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(
                1_000e6, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        venue.set(60e6, 500e6);
        uint256 wealthBefore = usdc.balanceOf(address(metaVifi)) + usdc.balanceOf(address(venue));

        assertEq(metaVifi.deployIdle(address(venue), 100e6), 0, "the credit is capped at the amount sent");

        assertEq(metaVifi.aycMarked(address(venue)), 100e6);
        assertGe(
            usdc.balanceOf(address(metaVifi)) + usdc.balanceOf(address(venue)) + 2, wealthBefore, "wealth conserved"
        );
    }
}
