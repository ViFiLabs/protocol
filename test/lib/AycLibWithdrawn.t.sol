// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Test} from "@forge-std/Test.sol";
import {Vm} from "@forge-std/Vm.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AYC_KEEP_GAS_CAP, IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {AycLibHarness} from "test/utils/AycLibHarness.sol";
import {AdapterAssetMock} from "test/utils/BaseAYCAdapterHarness.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {HarvestOnWithdrawAdapter} from "test/utils/HarvestOnWithdrawAdapter.sol";

/// @notice `AycLib.fund` announces each venue it withdraws from with `AdapterWithdrawn`: once per venue that paid,
/// in payment order, carrying the USDC delivered and the value the venue consumed, and never for a venue it skipped
/// or whose withdrawal reverted.
/// @dev The shared harness: a core with a USDC mock, and the readers of the events a payout emits.
abstract contract WithdrawnBase is Test {
    AdapterAssetMock internal asset;
    AycLibHarness internal metaVifi;
    uint256 internal constant CAP = 100e6;

    struct Withdrawal {
        address adapter;
        uint256 paid;
        uint256 consumed;
    }

    function _newCore() internal {
        asset = new AdapterAssetMock();
        metaVifi = new AycLibHarness(IERC20(address(asset)), DataTypes.RampParams(10_000, 10_000, 10_000, 0));
    }

    function _list(address venue, uint256 cap) internal {
        metaVifi.listAdapter(
            venue,
            DataTypes.AdmissionParams(cap, 2_000, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS)
        );
    }

    /// @dev Runs fund and returns every AdapterWithdrawn the core emitted, in emission order.
    function _fund(uint256 amount) internal returns (Withdrawal[] memory out) {
        vm.recordLogs();
        metaVifi.fund(amount);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 count;
        for (uint256 i = 0; i < logs.length; i++) {
            if (_isWithdrawn(logs[i])) count++;
        }
        out = new Withdrawal[](count);
        uint256 k;
        for (uint256 i = 0; i < logs.length; i++) {
            if (!_isWithdrawn(logs[i])) continue;
            (uint256 paid, uint256 consumed) = abi.decode(logs[i].data, (uint256, uint256));
            out[k++] = Withdrawal(address(uint160(uint256(logs[i].topics[1]))), paid, consumed);
        }
    }

    function _isWithdrawn(Vm.Log memory log) internal view returns (bool) {
        return log.emitter == address(metaVifi) && log.topics[0] == IAYCRegistry.AdapterWithdrawn.selector;
    }

    function _expectWithdrawn(address adapter, uint256 paid, uint256 consumed) internal {
        // Only the adapter is indexed, so the two amounts are checked as data.
        vm.expectEmit(true, false, false, true, address(metaVifi));
        emit IAYCRegistry.AdapterWithdrawn(adapter, paid, consumed);
    }
}

/// @dev Both venues hold 100 USDC and nothing is idle, so every payout comes from the venues. A venue's value is
/// its USDC balance, so its value drop is the consumption the adapter reports.
contract AycLibWithdrawnTest is WithdrawnBase {
    FaultyAYCAdapter internal first;
    FaultyAYCAdapter internal second;
    // The most USDC a venue loses to friction in one pull that the adapter accepts.
    uint256 internal constant MAX_LOSS = 2;

    function setUp() public {
        _newCore();
        first = new FaultyAYCAdapter(address(metaVifi), address(asset));
        second = new FaultyAYCAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), 2 * CAP);
        _list(address(first), CAP);
        _list(address(second), CAP);
        metaVifi.deployIdle(address(first), CAP);
        metaVifi.deployIdle(address(second), CAP);
        assertEq(asset.balanceOf(address(metaVifi)), 0, "nothing idle");
    }

    // ==== One venue ==== //

    function test_fund_emitsOnceForTheVenueThatPays() public {
        _expectWithdrawn(address(first), 40e6, 40e6);
        Withdrawal[] memory w = _fund(40e6);

        assertEq(w.length, 1, "one venue paid, one event");
        assertEq(w[0].adapter, address(first));
        assertEq(asset.balanceOf(address(metaVifi)), 40e6);
    }

    /// @dev The event carries what withdrawExact returned, so friction shows as consumed above paid.
    function test_fund_carriesTheConsumptionTheAdapterReturned() public {
        first.setWithdrawalLoss(2);

        _expectWithdrawn(address(first), 40e6, 40e6 + 2);
        Withdrawal[] memory w = _fund(40e6);

        assertEq(w.length, 1);
        assertEq(first.principal(), CAP - 40e6);
    }

    function test_fund_emitsNothingWhenIdleAlreadyCoversTheAmount() public {
        asset.mint(address(metaVifi), 50e6);
        Withdrawal[] memory w = _fund(50e6);
        assertEq(w.length, 0, "no venue asked");
    }

    // ==== Two venues ==== //

    /// @dev The first venue can pay only 60 and reports it, so the shortfall of 100 spans both venues.
    function test_fund_emitsForEachVenueInPaymentOrder() public {
        first.setLiquidityCap(60e6);

        _expectWithdrawn(address(first), 60e6, 60e6);
        _expectWithdrawn(address(second), 40e6, 40e6);
        Withdrawal[] memory w = _fund(CAP);

        assertEq(w.length, 2);
        assertEq(w[0].adapter, address(first), "the first venue in the list is paid first");
        assertEq(w[1].adapter, address(second));
        assertEq(asset.balanceOf(address(metaVifi)), CAP);
    }

    /// @dev The first venue reports zero and can pay 60, so the first ask for 100 is refused and the second
    /// venue, holding only 50, pays all of it. The first venue is then asked for the 50 that are left and pays:
    /// the events follow the order of payment, not the order of the list.
    function test_fund_emitsForTheRetryAfterTheLaterVenuePaid() public {
        second.lose(CAP / 2);
        metaVifi.setMarked(address(second), CAP / 2);
        first.setLiquidityCap(60e6);
        first.setLiquidityReport(0);

        _expectWithdrawn(address(second), 50e6, 50e6);
        _expectWithdrawn(address(first), 50e6, 50e6);
        Withdrawal[] memory w = _fund(CAP);

        assertEq(w.length, 2);
        assertEq(w[0].adapter, address(second));
        assertEq(w[1].adapter, address(first));
    }

    // ==== A part pull the venue cannot pay inside the friction bound ==== //

    /// @dev The part pull reverts on friction and pays nothing, so it emits nothing. The whole counted value is
    /// then pulled and emitted once, as one withdrawal.
    function test_fund_emitsOnceForTheFullPullThatFollowsAFrictionRefusal() public {
        first.setWithdrawalLoss(5);
        first.setLossSparesFullPull(true);

        _expectWithdrawn(address(first), CAP, CAP);
        Withdrawal[] memory w = _fund(40e6);

        assertEq(w.length, 1, "the refused part pull left no event");
        assertEq(asset.balanceOf(address(metaVifi)), CAP, "the whole position came to the core");
        assertEq(first.principal(), 0);
    }

    // ==== Skipped or reverting venues ==== //

    function test_fund_emitsNothingForASkippedVenue() public {
        first.setUnreadable(true);

        vm.recordLogs();
        metaVifi.fund(40e6);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        uint256 unreadable;
        uint256 withdrawn;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics[0] == IAYCRegistry.AdapterUnreadable.selector) {
                unreadable++;
                assertEq(address(uint160(uint256(logs[i].topics[1]))), address(first));
            }
            if (_isWithdrawn(logs[i])) {
                withdrawn++;
                assertEq(address(uint160(uint256(logs[i].topics[1]))), address(second), "only the reader paid");
            }
        }
        assertEq(unreadable, 1, "the skipped venue is announced as unreadable");
        assertEq(withdrawn, 1, "and not as withdrawn");
        assertEq(second.principal(), CAP - 40e6);
        assertEq(first.principal(), CAP);
    }

    /// @dev A venue whose withdrawal reverts is asked again after the later venue paid, and reverts again:
    /// neither ask emits.
    function test_fund_emitsNothingForAVenueWhoseWithdrawalReverts() public {
        first.setCannotPay(true);

        _expectWithdrawn(address(second), 40e6, 40e6);
        Withdrawal[] memory w = _fund(40e6);

        assertEq(w.length, 1, "the reverting venue left no event");
        assertEq(w[0].adapter, address(second));
        assertEq(first.principal(), CAP, "the reverting venue kept its position");
    }

    /// @dev A pull that reverts after the venue moved its own funds leaves no event with it, and the funds come back.
    function test_fund_emitsNothingForAWithdrawalThatRevertsAfterPaying() public {
        first.setShortPay(true);

        _expectWithdrawn(address(second), 40e6, 40e6);
        Withdrawal[] memory w = _fund(40e6);

        assertEq(w.length, 1, "the short payment reverted inside the adapter");
        assertEq(w[0].adapter, address(second));
        assertEq(asset.balanceOf(address(first)), CAP, "the short payment was undone");
    }

    // ==== Fuzz ==== //

    /// @dev The shortfall splits over the two venues at the first venue's liquidity. The emitted paid amounts sum
    /// to what the core received, the emitted consumption equals the drop in each venue's value, and the
    /// venue's principal falls by what it paid, so consumption is the principal change plus the friction.
    function test_fuzz_fund_emissionsMatchWhatTheCoreAndTheVenuesMoved(
        uint256 shortfall,
        uint256 firstLiquid,
        uint256 firstLoss,
        uint256 secondLoss
    ) public {
        firstLiquid = bound(firstLiquid, 1, CAP - MAX_LOSS);
        firstLoss = bound(firstLoss, 0, MAX_LOSS);
        secondLoss = bound(secondLoss, 0, MAX_LOSS);
        shortfall = bound(shortfall, 1, firstLiquid + CAP - MAX_LOSS);
        first.setLiquidityCap(firstLiquid);
        first.setWithdrawalLoss(firstLoss);
        second.setWithdrawalLoss(secondLoss);
        uint256 firstValueBefore = asset.balanceOf(address(first));
        uint256 secondValueBefore = asset.balanceOf(address(second));
        uint256 firstPrincipalBefore = first.principal();
        uint256 secondPrincipalBefore = second.principal();

        Withdrawal[] memory w = _fund(shortfall);

        uint256 paidSum;
        for (uint256 i = 0; i < w.length; i++) {
            paidSum += w[i].paid;
        }
        assertEq(paidSum, asset.balanceOf(address(metaVifi)), "emitted payments sum to what the core received");
        assertEq(paidSum, shortfall, "and to the shortfall");
        assertEq(w.length, shortfall <= firstLiquid ? 1 : 2, "one event per venue that paid");
        assertEq(w[0].adapter, address(first), "payment order");

        assertEq(w[0].consumed, firstValueBefore - asset.balanceOf(address(first)), "first consumption");
        assertEq(w[0].paid, firstPrincipalBefore - first.principal(), "first principal change");
        assertEq(
            w[0].consumed, firstPrincipalBefore - first.principal() + firstLoss, "consumption is principal + friction"
        );
        if (w.length == 2) {
            assertEq(w[1].adapter, address(second));
            assertEq(w[1].consumed, secondValueBefore - asset.balanceOf(address(second)), "second consumption");
            assertEq(w[1].paid, secondPrincipalBefore - second.principal(), "second principal change");
            assertEq(w[1].consumed, w[1].paid + secondLoss);
        } else {
            assertEq(asset.balanceOf(address(second)), secondValueBefore, "the second venue was not touched");
        }
    }
}

/// @notice The event carries the amount the venue delivered and the value it reported consumed, in every state
/// where the two differ or where the venue no longer counts toward exposure.
/// @dev One venue holds 100 USDC and nothing is idle, so a payout pulls from it alone.
contract AycLibWithdrawnStatesTest is WithdrawnBase {
    uint256 internal constant PULL = 40e6;
    // The venue's gain ceiling is 20% over its remaining principal, so a gain as large as the pull shows in its
    // valuation only while 1.2 times what is left is at least the starting 100 USDC: a pull of at most 16 USDC.
    uint256 internal constant SMALL_PULL = 10e6;
    HarvestOnWithdrawAdapter internal venue;

    function setUp() public {
        _newCore();
        venue = new HarvestOnWithdrawAdapter(address(metaVifi), address(asset));
        asset.mint(address(metaVifi), CAP);
        _list(address(venue), CAP);
        metaVifi.deployIdle(address(venue), CAP);
        assertEq(asset.balanceOf(address(metaVifi)), 0, "nothing idle");
    }

    /// @dev The venue recognises a gain inside the withdrawal, so the value it reports consumed falls below what it
    /// paid. The event carries both as they are.
    function test_fund_carriesConsumptionBelowPaidWhenTheVenueGainsInsideTheWithdrawal() public {
        uint256 gain = 10e6;
        venue.setHiddenGain(gain);

        _expectWithdrawn(address(venue), PULL, PULL - gain);
        Withdrawal[] memory w = _fund(PULL);

        assertEq(w.length, 1);
        assertEq(asset.balanceOf(address(metaVifi)), PULL);
    }

    /// @dev A gain at least as large as the pull leaves the venue's valuation no lower than before, so it reports
    /// zero consumed, and the withdrawal is still announced.
    function test_fund_emitsWhenTheVenueConsumesNothing() public {
        venue.setHiddenGain(SMALL_PULL + 5e6);

        _expectWithdrawn(address(venue), SMALL_PULL, 0);
        Withdrawal[] memory w = _fund(SMALL_PULL);

        assertEq(w.length, 1, "a withdrawal that consumed nothing is still announced");
        assertEq(asset.balanceOf(address(metaVifi)), SMALL_PULL);
    }

    /// @dev A gain equal to the pull is the boundary: valuation after equals valuation before.
    function test_fund_emitsWhenTheGainEqualsThePull() public {
        venue.setHiddenGain(SMALL_PULL);

        _expectWithdrawn(address(venue), SMALL_PULL, 0);
        Withdrawal[] memory w = _fund(SMALL_PULL);

        assertEq(w.length, 1);
    }

    /// @dev A venue the Curator stepped to a zero cap is still listed, and a payout still draws from it.
    function test_fund_emitsForAVenueSteppedToAZeroCap() public {
        metaVifi.stepAdapterCap(address(venue), 0, AYC_KEEP_GAS_CAP, AYC_KEEP_GAS_CAP);
        assertEq(metaVifi.admissionParams(address(venue)).exposureCap, 0);

        _expectWithdrawn(address(venue), PULL, PULL);
        Withdrawal[] memory w = _fund(PULL);

        assertEq(w.length, 1, "a zero-cap venue is announced like any other");
        assertEq(asset.balanceOf(address(metaVifi)), PULL);
    }
}
