// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {BaseAYCAdapter} from "src/ayc/BaseAYCAdapter.sol";
import {AycLib} from "src/lib/AycLib.sol";
import {WaterfallLib} from "src/lib/WaterfallLib.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {MockERC4626} from "src/mocks/MockERC4626.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {WithdrawHarvestVault} from "test/utils/WithdrawHarvestVault.sol";
import {AYC_KEEP_GAS_CAP} from "src/interfaces/core/IAYCRegistry.sol";

contract FractionalQuoteAYCAdapter is BaseAYCAdapter {
    uint256 public rate = 1e18;

    constructor(address _metaVifi, address _usdc) BaseAYCAdapter(_metaVifi, _usdc) {}

    function setRate(uint256 newRate) external {
        rate = newRate;
    }

    function isSynchronous() external pure override returns (bool) {
        return true;
    }

    function valuationRoundingBound() external pure virtual override returns (uint256) {
        return 1;
    }

    function priceUpdatedAt() external view override returns (uint256) {
        return block.timestamp;
    }

    function withdrawableNow() external view override returns (uint256) {
        return i_usdc.balanceOf(address(this));
    }

    function _deploy(uint256) internal override {}

    function _withdraw(uint256 amount, address to) internal override {
        i_usdc.transfer(to, amount);
    }

    function _withdrawAll(address to) internal override {
        i_usdc.transfer(to, i_usdc.balanceOf(address(this)));
    }

    function _grossValueUSD() internal view override returns (uint256) {
        return Math.mulDiv(i_usdc.balanceOf(address(this)), rate, 1e18);
    }
}

contract OverRoundedAYCAdapter is FractionalQuoteAYCAdapter {
    constructor(address _metaVifi, address _usdc) FractionalQuoteAYCAdapter(_metaVifi, _usdc) {}

    function valuationRoundingBound() external pure override returns (uint256) {
        return 2;
    }
}

contract AycMarkOrderHarness {
    uint256 internal constant LIGHT_READ_GAS = 100_000;
    uint256 internal constant LIGHT_WRITE_GAS = 150_000;
    bytes32 internal constant ID = keccak256("NGN");
    bytes32 internal constant SECOND_ID = keccak256("KES");
    bytes32 internal constant THIRD_ID = keccak256("ARS");

    DataTypes.AycRegistry internal registry;
    mapping(address => uint256) internal marked;
    mapping(bytes32 => DataTypes.Currency) internal currencies;
    bytes32[] internal currencyIds;
    IERC20 internal immutable i_usdc;
    uint256 public aU;

    constructor(IERC20 _usdc) {
        i_usdc = _usdc;
        registry.ramp = DataTypes.RampParams(10_000, 10_000, 10_000, 0);
        currencyIds.push(ID);
        currencies[ID].sU = 90e6;
        aU = 10e6;
    }

    function usdc() external view returns (IERC20) {
        return i_usdc;
    }

    function admissionParams(address venue) external view returns (DataTypes.AdmissionParams memory) {
        return registry.params[venue];
    }

    function gainCeilingBps(address venue) external view returns (uint256) {
        return registry.params[venue].maxGainBps;
    }

    function list(address venue, uint256 cap) external {
        AycLib.listAdapter(
            registry,
            marked,
            venue,
            DataTypes.AdmissionParams(cap, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS),
            7 days
        );
    }

    /// @dev A venue with light gas caps, so that a third venue fits the one-transaction gas bound
    function listLight(address venue, uint256 cap) external {
        AycLib.listAdapter(
            registry,
            marked,
            venue,
            DataTypes.AdmissionParams(cap, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, LIGHT_READ_GAS, LIGHT_WRITE_GAS),
            7 days
        );
    }

    function listWithGainBps(address venue, uint256 cap, uint256 gainBps) external {
        AycLib.listAdapter(
            registry,
            marked,
            venue,
            DataTypes.AdmissionParams(cap, gainBps, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS),
            7 days
        );
    }

    function deploy(address venue, uint256 amount) external {
        // This harness has no NAV, so it holds no idle floor.
        aU -= AycLib.deployIdle(registry, marked, i_usdc, venue, amount, 0);
    }

    function closeVenue(address venue) external {
        AycLib.stepAdapterCap(registry, marked, venue, 0, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
    }

    function delist(address venue) external {
        AycLib.delistAdapter(registry, marked, venue);
    }

    function writeDown(address venue, uint256 w) external returns (uint256 shortfall) {
        (aU, shortfall) =
            WaterfallLib.writeDown(currencies, currencyIds, marked, aU, 0, i_usdc, registry, venue, w, bytes32(0));
        require(shortfall == 0, "AycMarkOrderHarness: shortfall");
    }

    function forceDelist(address venue) external {
        AycLib.forceDelistAdapter(registry, marked, venue);
    }

    function recover(address venue) external returns (uint256 redeemed) {
        redeemed = AycLib.redeemRetired(venue);
    }

    function silentSinceOf(address venue) external view returns (uint256) {
        return registry.silentSince[venue];
    }

    function idle() external view returns (uint256) {
        return i_usdc.balanceOf(address(this));
    }

    function retiredOf(address venue) external view returns (bool) {
        return AycLib.aycStore().retired[venue];
    }

    function pay(uint256 amount) external {
        uint256 friction = AycLib.fund(registry, marked, i_usdc, amount);
        aU -= friction;
        currencies[ID].sU -= amount;
        i_usdc.transfer(msg.sender, amount);
    }

    /// @dev Test-only: a payout the venues alone fund, as if the idle balance were already spoken for
    function payFromVenues(uint256 amount) external {
        uint256 friction = AycLib.fund(registry, marked, i_usdc, i_usdc.balanceOf(address(this)) + amount);
        aU -= friction;
        currencies[ID].sU -= amount;
        i_usdc.transfer(msg.sender, amount);
    }

    function mark() external returns (uint256 y) {
        uint256 shortfall;
        (y, aU, shortfall,) = WaterfallLib.markYield(currencies, currencyIds, marked, aU, 0, i_usdc, registry);
        require(shortfall == 0, "AycMarkOrderHarness: shortfall");
    }

    function escrow() external view returns (uint256) {
        return currencies[ID].sU;
    }

    function pendingGain() external view returns (uint256) {
        return registry.pendingGain;
    }

    function roundingReserve() external view returns (uint256) {
        return registry.roundingReserve;
    }

    function roundingLiability() external view returns (uint256) {
        return registry.roundingLiability;
    }

    function markedOf(address venue) external view returns (uint256) {
        return marked[venue];
    }

    /// @dev What the venue reads above its watermark: the gain no mark has booked
    function valueGap(address venue) external view returns (uint256) {
        uint256 live = BaseAYCAdapter(venue).valuationInUSDC();
        return live > marked[venue] ? live - marked[venue] : 0;
    }

    function venueCount() external view returns (uint256) {
        return registry.venues.length;
    }

    function listedOf(address venue) external view returns (bool) {
        return registry.listed[venue];
    }

    function closedOf(address venue) external view returns (bool) {
        return registry.closed[venue];
    }

    /// @dev Test-only: sets a watermark the ledger would otherwise reach only through a long sequence of marks
    function forceMarked(address venue, uint256 value) external {
        marked[venue] = value;
    }

    /// @dev Test-only: sets the escrow a payout draws on
    function forceEscrow(uint256 value) external {
        currencies[ID].sU = value;
    }

    function closeCurrency() external {
        currencies[ID].terminated = true;
    }

    function splitEscrow(uint256 second, uint256 third) external {
        require(second + third <= currencies[ID].sU, "AycMarkOrderHarness: escrow");
        currencies[ID].sU -= second + third;
        currencyIds.push(SECOND_ID);
        currencies[SECOND_ID].sU = second;
        currencyIds.push(THIRD_ID);
        currencies[THIRD_ID].sU = third;
    }

    function residual() external view returns (uint256 unmarked) {
        uint256 booked = aU + currencies[ID].sU + currencies[SECOND_ID].sU + currencies[THIRD_ID].sU;
        uint256 backing = i_usdc.balanceOf(address(this)) + AycLib.value(registry, marked);
        return booked > backing ? booked - backing : 0;
    }
}

/// @notice The two-venue setup the unit tests and the stateful settlement campaign share, so the unit tests run once
abstract contract AYCMarkOrderFixture is Test {
    AdapterAssetMock internal asset;
    AycMarkOrderHarness internal metaVifi;
    FaultyAYCAdapter internal first;
    FaultyAYCAdapter internal second;

    function setUp() public virtual {
        asset = new AdapterAssetMock();
        metaVifi = new AycMarkOrderHarness(IERC20(address(asset)));
        first = new FaultyAYCAdapter(address(metaVifi), address(asset));
        second = new FaultyAYCAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), 100e6);
        metaVifi.list(address(first), 78e6);
        metaVifi.list(address(second), 22e6);
        metaVifi.deploy(address(first), 78e6);
        metaVifi.deploy(address(second), 22e6);
        first.setCannotPay(true);
    }
}

contract AYCMarkOrderTest is AYCMarkOrderFixture {
    /// @dev The gain is within one week's allowance of the venue, so a mark first books it whole. A payout first
    /// carries the part above the watermark and leaves the rest with the venue, whose base the pull has cut, so that
    /// rest waits on its own bound. Either order, every unit of the gain is booked, carried or still unbooked, once
    function test_fuzz_payThenMarkEqualsMarkThenPay(uint64 gainSeed, uint64 pullSeed, bool silentFirst) public {
        uint256 gain = bound(gainSeed, 1, 80_000);
        uint256 pull = bound(pullSeed, 22e6 + 1, 22e6 + gain);
        asset.mint(address(second), gain);
        vm.warp(vm.getBlockTimestamp() + 7 days);
        if (silentFirst) first.setUnreadable(true);

        uint256 snapshot = vm.snapshotState();
        uint256 markedFirst = metaVifi.mark();
        // A silent first venue cannot fund a gain, so that mark books nothing and the recovery's mark books it
        if (!silentFirst) assertEq(markedFirst, gain, "a mark first books a gain inside its allowance whole");
        metaVifi.pay(pull);
        if (silentFirst) {
            first.setUnreadable(false);
            metaVifi.mark();
        }
        uint256 floatFirst = metaVifi.aU();
        assertApproxEqAbs(
            metaVifi.escrow() + pull - 90e6 + metaVifi.pendingGain() + metaVifi.valueGap(address(second)), gain, 4
        );

        vm.revertToState(snapshot);
        metaVifi.pay(pull);
        metaVifi.mark();
        if (silentFirst) {
            first.setUnreadable(false);
            metaVifi.mark();
        }
        assertEq(metaVifi.aU(), floatFirst, "payment and mark order charge equal friction");
        assertApproxEqAbs(
            metaVifi.escrow() + pull - 90e6 + metaVifi.pendingGain() + metaVifi.valueGap(address(second)),
            gain,
            4,
            "the gain is neither lost nor counted twice"
        );
        assertLe(metaVifi.pendingGain(), 4, "only distribution rounding remains pending");
    }

    function test_pendingGainSurvivesASeparateLossUntilBackingRecovers() public {
        asset.mint(address(second), 1e6);
        metaVifi.pay(22_500_000);
        first.lose(1e6);

        assertEq(metaVifi.mark(), 0, "the later loss uses the unbooked backing slack");
        assertEq(metaVifi.pendingGain(), 500_000, "the paid gain remains pending");

        asset.mint(address(first), 1e6);
        assertEq(metaVifi.mark(), 500_000, "recovery lets the mark book the paid-out part of the original gain");
        assertEq(metaVifi.pendingGain(), 0);
        assertEq(metaVifi.valueGap(address(second)), 500_000, "the part the venue still holds waits on its bound");
        assertEq(metaVifi.mark(), 0, "the same gain cannot be booked twice");
    }

    function test_pendingGainWaitsWhenNoLiveCurrencyCanReceiveIt() public {
        asset.mint(address(second), 1e6);
        metaVifi.pay(22_500_000);
        assertEq(metaVifi.pendingGain(), 500_000);

        metaVifi.closeCurrency();
        assertEq(metaVifi.mark(), 0);
        assertEq(metaVifi.pendingGain(), 500_000);
    }
}

contract AYCMultiVenueMarkTest is Test {
    AdapterAssetMock internal asset;
    AycMarkOrderHarness internal metaVifi;
    FaultyAYCAdapter internal first;
    FaultyAYCAdapter internal second;

    function setUp() public {
        asset = new AdapterAssetMock();
        metaVifi = new AycMarkOrderHarness(IERC20(address(asset)));
        first = new FaultyAYCAdapter(address(metaVifi), address(asset));
        second = new FaultyAYCAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), 100e6);
        metaVifi.splitEscrow(30e6, 20e6);
        metaVifi.listWithGainBps(address(first), 40e6, 2_000);
        metaVifi.listWithGainBps(address(second), 30e6, 100);
        metaVifi.deploy(address(first), 40e6);
        metaVifi.deploy(address(second), 30e6);
    }

    function test_fuzz_twoVenuesThreeCurrenciesSettleAffordableLoss(
        uint64 firstGainSeed,
        uint64 secondGainSeed,
        uint64 firstLossSeed,
        uint64 secondLossSeed,
        uint64 paymentSeed,
        bool payFirst,
        bool skipFirst,
        bool silentSecond
    ) public {
        uint256 firstGain = bound(firstGainSeed, 0, 3e6);
        uint256 secondGain = bound(secondGainSeed, 0, 3e6);
        if (firstGain != 0) asset.mint(address(first), firstGain);
        if (secondGain != 0) asset.mint(address(second), secondGain);
        first.lose(bound(firstLossSeed, 0, 3e6));
        second.lose(bound(secondLossSeed, 0, 3e6));
        first.setCannotPay(skipFirst);

        uint256 payment = bound(paymentSeed, 1, 25e6);
        if (payFirst) metaVifi.pay(payment);
        if (silentSecond) second.setUnreadable(true);
        metaVifi.mark();
        if (silentSecond) second.setUnreadable(false);
        if (!payFirst) metaVifi.pay(payment);
        metaVifi.mark();

        assertLe(metaVifi.residual(), 1, "a mark leaves no multi-venue rounding residue above one unit");
    }
}

contract AYCMixedAdapterMarkTest is Test {
    MockUSDC internal asset;
    AycMarkOrderHarness internal metaVifi;
    MockERC4626 internal firstVault;
    MockERC4626 internal secondVault;
    ERC4626Adapter internal first;
    ERC4626Adapter internal second;

    function setUp() public {
        asset = new MockUSDC();
        metaVifi = new AycMarkOrderHarness(IERC20(address(asset)));
        firstVault = new MockERC4626(IERC20(address(asset)), "First", "FIRST");
        secondVault = new MockERC4626(IERC20(address(asset)), "Second", "SECOND");
        asset.mint(address(this), 20e6 + 2);
        asset.approve(address(firstVault), type(uint256).max);
        asset.approve(address(secondVault), type(uint256).max);
        firstVault.deposit(10e6, address(this));
        secondVault.deposit(10e6, address(this));
        asset.transfer(address(firstVault), 1);
        asset.transfer(address(secondVault), 1);

        first = new ERC4626Adapter(address(metaVifi), address(asset), address(firstVault));
        second = new ERC4626Adapter(address(metaVifi), address(asset), address(secondVault));
        asset.mint(address(metaVifi), 100e6);
        metaVifi.splitEscrow(30e6, 20e6);
        metaVifi.listWithGainBps(address(first), 40e6, 2_000);
        metaVifi.listWithGainBps(address(second), 30e6, 100);
        metaVifi.deploy(address(first), 40e6);
        metaVifi.deploy(address(second), 30e6);
    }

    function test_fuzz_twoERC4626VenuesSettleAcrossThreeCurrencies(
        uint64 firstGainSeed,
        uint64 secondGainSeed,
        uint64 firstLossSeed,
        uint64 secondLossSeed,
        uint64 paymentSeed,
        bool payFirst,
        bool skipFirst,
        bool skipSecond,
        bool closedSecond
    ) public {
        asset.mint(address(firstVault), bound(firstGainSeed, 0, 1e6));
        asset.mint(address(secondVault), bound(secondGainSeed, 0, 1e6));

        vm.prank(address(firstVault));
        asset.transfer(address(0xdead), bound(firstLossSeed, 0, 1e6));
        vm.prank(address(secondVault));
        asset.transfer(address(0xdead), bound(secondLossSeed, 0, 1e6));
        if (closedSecond) metaVifi.closeVenue(address(second));

        if (skipFirst) {
            vm.mockCallRevert(
                address(firstVault), abi.encodeWithSelector(IERC4626.withdraw.selector), "first unavailable"
            );
        }
        if (skipSecond) {
            vm.mockCallRevert(
                address(secondVault), abi.encodeWithSelector(IERC4626.withdraw.selector), "second unavailable"
            );
        }

        uint256 payment = bound(paymentSeed, 1, 10e6);
        if (payFirst) metaVifi.pay(payment);
        metaVifi.mark();
        if (!payFirst) metaVifi.pay(payment);
        vm.clearMockedCalls();
        metaVifi.mark();

        assertLe(metaVifi.residual(), 1, "mixed adapters leave at most one unit after marking");
    }

    function test_fuzz_roundingOnlyPaymentsAcrossMixedVenuesLeaveAtMostOneUnit(
        uint64 firstGainSeed,
        uint64 secondGainSeed,
        uint64 paymentSeed,
        bool skipFirst,
        bool skipSecond,
        bool closedSecond
    ) public {
        asset.mint(address(firstVault), bound(firstGainSeed, 0, 1e6));
        asset.mint(address(secondVault), bound(secondGainSeed, 0, 1e6));
        if (closedSecond) metaVifi.closeVenue(address(second));
        if (skipFirst) {
            vm.mockCallRevert(
                address(firstVault), abi.encodeWithSelector(IERC4626.withdraw.selector), "first unavailable"
            );
        }
        if (skipSecond) {
            vm.mockCallRevert(
                address(secondVault), abi.encodeWithSelector(IERC4626.withdraw.selector), "second unavailable"
            );
        }

        metaVifi.pay(bound(paymentSeed, 1, 10e6));
        assertLe(metaVifi.residual(), 1, "rounding alone exceeds the one-unit bound");
    }
}

contract AYCFractionalQuoteBoundTest is Test {
    function test_admissionRejectsAnAdapterWhoseRoundingExceedsOneUnit() public {
        MockUSDC asset = new MockUSDC();
        AycMarkOrderHarness metaVifi = new AycMarkOrderHarness(IERC20(address(asset)));
        OverRoundedAYCAdapter venue = new OverRoundedAYCAdapter(address(metaVifi), address(asset));
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__RoundingBoundTooHigh.selector, address(venue), 2));
        metaVifi.list(address(venue), 40e6);
    }

    function test_twoIndependentFractionalQuotesStayWithinOneRawUnitBeforeAMark() public {
        MockUSDC asset = new MockUSDC();
        AycMarkOrderHarness metaVifi = new AycMarkOrderHarness(IERC20(address(asset)));
        FractionalQuoteAYCAdapter first = new FractionalQuoteAYCAdapter(address(metaVifi), address(asset));
        FractionalQuoteAYCAdapter second = new FractionalQuoteAYCAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), 100e6);
        metaVifi.splitEscrow(30e6, 20e6);
        metaVifi.list(address(first), 40e6);
        metaVifi.list(address(second), 30e6);
        metaVifi.deploy(address(first), 40e6);
        metaVifi.deploy(address(second), 30e6);
        assertEq(metaVifi.residual(), 0);
        assertEq(metaVifi.aU(), 10e6 - 1, "the float prefunds one unit of quote rounding");
        assertEq(metaVifi.roundingReserve(), 1);

        first.setRate(1e18 - 1);
        second.setRate(1e18 - 1);
        assertEq(first.valuationInUSDC(), 40e6 - 1);
        assertEq(second.valuationInUSDC(), 30e6 - 1);
        // The exact aggregate value fell by only 70e6 / 1e18 raw units. Each
        // independently floored quote fell by one whole raw unit.
        assertEq(metaVifi.residual(), 1);
        metaVifi.mark();
        assertEq(metaVifi.residual(), 0);
    }

    function test_pendingGainCannotSpendTheRoundingBuffer() public {
        MockUSDC asset = new MockUSDC();
        AycMarkOrderHarness metaVifi = new AycMarkOrderHarness(IERC20(address(asset)));
        FractionalQuoteAYCAdapter first = new FractionalQuoteAYCAdapter(address(metaVifi), address(asset));
        FractionalQuoteAYCAdapter second = new FractionalQuoteAYCAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), 70e6);
        metaVifi.list(address(first), 40e6);
        metaVifi.list(address(second), 30e6);
        metaVifi.deploy(address(first), 40e6);
        metaVifi.deploy(address(second), 30e6);
        assertEq(metaVifi.aU(), 10e6 - 1);

        asset.mint(address(first), 1e6);
        metaVifi.pay(40_500_000);
        assertEq(metaVifi.pendingGain(), 500_000);

        vm.prank(address(second));
        asset.transfer(address(0xdead), 1e6);
        assertEq(metaVifi.mark(), 0);
        assertEq(metaVifi.pendingGain(), 500_000, "the buffer cannot fund a pending gain");
    }

    function test_replacingAnEmptyVenueReusesTheRoundingBuffer() public {
        MockUSDC asset = new MockUSDC();
        AycMarkOrderHarness metaVifi = new AycMarkOrderHarness(IERC20(address(asset)));
        FractionalQuoteAYCAdapter first = new FractionalQuoteAYCAdapter(address(metaVifi), address(asset));
        FractionalQuoteAYCAdapter second = new FractionalQuoteAYCAdapter(address(metaVifi), address(asset));
        FractionalQuoteAYCAdapter replacement = new FractionalQuoteAYCAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), 100e6);
        metaVifi.list(address(first), 30e6);
        metaVifi.list(address(second), 70e6);
        metaVifi.deploy(address(first), 30e6);
        metaVifi.deploy(address(second), 70e6);
        assertEq(metaVifi.roundingReserve(), 1);

        metaVifi.pay(30e6);
        metaVifi.delist(address(first));
        uint256 floatBefore = metaVifi.aU();
        asset.mint(address(metaVifi), 30e6);
        metaVifi.list(address(replacement), 30e6);
        metaVifi.deploy(address(replacement), 30e6);

        assertEq(metaVifi.roundingReserve(), 1, "the high-water buffer is reused");
        assertEq(metaVifi.aU(), floatBefore, "replacing a venue does not charge the float again");
    }
}

contract AYCFractionalQuoteFuzzTest is Test {
    AycMarkOrderHarness internal metaVifi;
    FractionalQuoteAYCAdapter internal first;
    FractionalQuoteAYCAdapter internal second;

    function setUp() public {
        MockUSDC asset = new MockUSDC();
        metaVifi = new AycMarkOrderHarness(IERC20(address(asset)));
        first = new FractionalQuoteAYCAdapter(address(metaVifi), address(asset));
        second = new FractionalQuoteAYCAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), 100e6);
        metaVifi.splitEscrow(30e6, 20e6);
        metaVifi.list(address(first), 40e6);
        metaVifi.list(address(second), 30e6);
        metaVifi.deploy(address(first), 40e6);
        metaVifi.deploy(address(second), 30e6);
    }

    function test_fuzz_twoIndependentSubunitQuotesLeaveAtMostOneRawUnit(uint64 firstSeed, uint64 secondSeed) public {
        uint256 firstDrop = bound(firstSeed, 0, 1e9);
        uint256 secondDrop = bound(secondSeed, 0, 1e9);
        first.setRate(1e18 - firstDrop);
        second.setRate(1e18 - secondDrop);

        assertLt(40e6 * firstDrop + 30e6 * secondDrop, 1e18);
        assertLe(metaVifi.residual(), 1, "aggregate subunit quote rounding exceeded one raw unit");
    }
}

contract AYCSettlementHandler is Test {
    AycMarkOrderHarness internal immutable i_metaVifi;
    AdapterAssetMock internal immutable i_asset;
    FaultyAYCAdapter internal immutable i_second;

    constructor(AycMarkOrderHarness _metaVifi, AdapterAssetMock _asset, FaultyAYCAdapter _second) {
        i_metaVifi = _metaVifi;
        i_asset = _asset;
        i_second = _second;
    }

    function gain(uint64 seed) external {
        if (i_second.principal() == 0) return;
        i_asset.mint(address(i_second), bound(seed, 1, 1e6));
    }

    function lose(uint64 seed) external {
        uint256 float = i_metaVifi.aU();
        uint256 residual = i_metaVifi.residual();
        uint256 live = i_second.valuationInUSDC();
        if (float <= residual + 1 || live <= 1) return;
        uint256 limit = (float - residual) / 2;
        if (limit >= live) limit = live - 1;
        if (limit == 0) return;
        i_second.lose(bound(seed, 1, limit));
    }

    function pay(uint64 seed) external {
        uint256 float = i_metaVifi.aU();
        uint256 residual = i_metaVifi.residual();
        uint256 live = i_second.valuationInUSDC();
        uint256 escrow = i_metaVifi.escrow();
        if (float <= residual + 2 || live == 0 || escrow == 0) return;
        uint256 limit = live < escrow ? live : escrow;
        i_metaVifi.pay(bound(seed, 1, limit));
    }

    function mark() external {
        i_metaVifi.mark();
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract AYCSettlementInvariantTest is AYCMarkOrderFixture {
    function setUp() public override {
        super.setUp();
        targetContract(address(new AYCSettlementHandler(metaVifi, asset, second)));
    }

    function invariant_oneMarkSettlesEveryAffordableVenueLoss() public {
        metaVifi.mark();
        assertLe(metaVifi.residual(), 1, "an affordable venue loss stays unmarked");
    }
}

/// @notice A fee-free ERC-4626 venue that harvests inside its withdrawal: the yield is outside the vault until the pull
/// that pays the core brings it in, so the valuation read before the pull does not show it
contract AYCWithdrawHarvestTest is Test {
    uint256 internal constant SEED = 1_000_000e6;
    uint256 internal constant PRINCIPAL = 100e6;
    uint256 internal constant YIELD = 50_005e6; // 5% of SEED + PRINCIPAL, of which the adapter holds 5e6
    uint256 internal constant MAX_YIELD = 150_000e6;
    // The most queued yield whose harvested share of the venue stays inside one week's allowance of its 100 USDC
    uint256 internal constant MAX_BOUNDED_YIELD = 3_000e6;
    uint256 internal constant PULL = 10e6;
    uint256 internal constant ESCROW = 90e6;

    MockUSDC internal usdc;
    WithdrawHarvestVault internal vault;
    ERC4626Adapter internal adapter;
    AycMarkOrderHarness internal metaVifi;

    function setUp() public {
        vm.warp(1_700_000_000);
        usdc = new MockUSDC();
        metaVifi = new AycMarkOrderHarness(IERC20(address(usdc)));

        address strategyReserve = makeAddr("strategyReserve");
        vault = new WithdrawHarvestVault(IERC20(address(usdc)), strategyReserve);

        usdc.mint(address(this), SEED);
        IERC20(address(usdc)).approve(address(vault), SEED);
        vault.deposit(SEED, address(this));

        usdc.mint(strategyReserve, MAX_YIELD);
        vm.prank(strategyReserve);
        IERC20(address(usdc)).approve(address(vault), MAX_YIELD);

        adapter = new ERC4626Adapter(address(metaVifi), address(usdc), address(vault));
        metaVifi.listWithGainBps(address(adapter), PRINCIPAL, 10_000);
        usdc.mint(address(metaVifi), PRINCIPAL);
        metaVifi.deploy(address(adapter), PRINCIPAL);
        assertEq(metaVifi.markedOf(address(adapter)), PRINCIPAL);
        assertEq(usdc.balanceOf(address(metaVifi)), 0, "a payout must pull the venue");
    }

    /// @dev Gain credited to the escrow so far, given that pulled USDC has already left it
    function _booked(uint256 paid) internal view returns (uint256) {
        return metaVifi.escrow() + paid - ESCROW;
    }

    function test_pull_theGainTheVaultHarvestsInsideTheWithdrawalReachesPendingGain() public {
        vault.queueYield(YIELD);
        metaVifi.pay(PULL);
        assertApproxEqAbs(adapter.valuationInUSDC(), 95e6, 2, "the remaining position includes the yield");
        assertApproxEqAbs(metaVifi.markedOf(address(adapter)), 95e6, 2, "the watermark follows net consumption");
        assertApproxEqAbs(metaVifi.pendingGain(), 5e6, 2, "the yield recognised inside the withdrawal is carried");
        assertApproxEqAbs(metaVifi.mark(), 5e6, 2, "and the next mark books it");
        assertLe(metaVifi.pendingGain(), 2);
        assertEq(metaVifi.mark(), 0, "once");
        assertApproxEqAbs(_booked(PULL), 5e6, 2);
    }

    /// @dev Recognising the yield before the pull, with a mark in between, books the same
    function test_fuzz_payThenMarkEqualsMarkThenPayWithAHarvestingVault(uint256 yieldSeed, uint256 pullSeed) public {
        // The harvested share of the yield is within one week's allowance of the venue, so the mark first books it
        // whole, as the carry of the pull-first order does
        uint256 queued = bound(yieldSeed, 0, MAX_BOUNDED_YIELD);
        uint256 pull = bound(pullSeed, 1e6, 80e6);
        vm.warp(vm.getBlockTimestamp() + 7 days);

        uint256 snapshot = vm.snapshotState();
        vault.queueYield(queued);
        metaVifi.pay(pull);
        metaVifi.mark();
        assertEq(metaVifi.mark(), 0, "the gain is booked once");
        uint256 payFirst = _booked(pull);
        uint256 floatPayFirst = metaVifi.aU();

        vm.revertToState(snapshot);
        vault.queueYield(queued);
        vault.harvest();
        metaVifi.mark();
        metaVifi.pay(pull);
        metaVifi.mark();
        assertEq(metaVifi.mark(), 0, "the gain is booked once");
        assertApproxEqAbs(_booked(pull), payFirst, 4, "the order of the pull and the mark does not change the escrow");
        assertApproxEqAbs(metaVifi.aU(), floatPayFirst, 2, "or the friction the float pays");
    }
}
