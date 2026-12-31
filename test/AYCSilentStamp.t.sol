// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {Test} from "@forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiUSDC} from "src/vault/VifiUSDC.sol";
import {newVault} from "test/utils/VaultProxy.sol";
import {MockUSDC} from "src/mocks/MockUSDC.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {PoolUnlocker} from "test/utils/PoolUnlocker.sol";
import {aycFrozenHeldOf} from "test/utils/AycViews.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {ISignatureTransfer} from "v4-periphery/lib/permit2/src/interfaces/ISignatureTransfer.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice Local core, vault, keeper and one venue over a mock USDC, with no fork
abstract contract AYCSilentStampBase is Test {
    uint256 internal constant START = 1_700_000_000;
    uint256 internal constant DEPOSIT = 20_000e6;
    uint256 internal constant IN_VENUE = 10_000e6;
    uint256 internal constant FREEZE_WINDOW = 7 days;
    uint256 internal constant MAX_PRICE_AGE = 21 days;
    uint64 internal constant COOLDOWN = 1 days;
    uint64 internal constant EPOCH_LENGTH = 10 days;

    /// @dev The venue answers again one hour after its first freeze window ends
    uint256 internal constant FIRST_SILENCE_AT = 1 hours;
    uint256 internal constant ANSWERS_AGAIN_AT = FIRST_SILENCE_AT + FREEZE_WINDOW + 1 hours;
    uint256 internal constant SECOND_SILENCE_AT = 9 days;

    MockUSDC internal usdc;
    MetaVifi internal metaVifi;
    VifiUSDC internal vault;
    VifiKeeper internal keeper;
    VifiGovernance internal governance;
    FaultyAYCAdapter internal venue;
    address internal lp = makeAddr("lp");

    /// @dev The freeze window the suite's venue is listed with
    function _freezeWindow() internal view virtual returns (uint256) {
        return FREEZE_WINDOW;
    }

    function setUp() public {
        vm.warp(START);
        usdc = new MockUSDC();
        governance = new VifiGovernance(
            VifiGovernance.Appointment({
                admin: address(this),
                owner: address(this),
                curator: address(this),
                allocator: address(this),
                guardian: address(this)
            }),
            VifiGovernance.Delays({curator: 0, grant: 0}),
            1 days
        );
        PoolUnlocker pool = new PoolUnlocker();
        // No currency is registered, so the keeper only opens the mark callback.
        metaVifi = MetaVifi(
            CoreProxy.wrap(
                address(
                    new MetaVifi(
                        address(usdc),
                        address(pool),
                        1.5e18,
                        address(governance),
                        7 days,
                        1 days,
                        2_500,
                        MetaVifi.TerminationParams({
                            thetaMinFloor: 0.01e18,
                            thetaMinCeiling: 0.5e18,
                            graceWindow: 7 days,
                            graceWindowFloor: 1 days,
                            graceWindowCeiling: 30 days,
                            pendingLossWindow: 7 days
                        }),
                        address(this)
                    )
                ),
                DataTypes.RampParams({initialBps: 500, stepBps: 500, ceilingBps: 4_000, window: 7 days})
            )
        );
        governance.bindMetaVifi(address(metaVifi));
        keeper = new VifiKeeper(
            address(governance),
            IPoolManager(address(pool)),
            metaVifi,
            ViFiFactory(address(0)),
            ISignatureTransfer(address(0))
        );
        governance.bindKeeper(address(keeper));
        metaVifi.setKeeper(address(keeper));
        vault = newVault(address(metaVifi), address(usdc), address(governance), COOLDOWN, EPOCH_LENGTH);
        metaVifi.setVault(address(vault));
        governance.bindVault(address(vault));

        venue = new FaultyAYCAdapter(address(metaVifi), address(usdc));
        metaVifi.listAdapter(
            address(venue),
            DataTypes.AdmissionParams(
                IN_VENUE, 2_000, TEST_GAIN_RATE_BPS, MAX_PRICE_AGE, _freezeWindow(), TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
    }
}

/// @notice Pins an acknowledged edge of the freeze clock. A venue's silence clock starts at the first mark
/// that sees it silent, and only a mark or a deposit that reads the venue answering clears it. A venue that
/// answers again and goes silent again with no such read in between keeps its first stamp. If that stamp
/// is older than the freeze window, the second silence gets no freeze, and the vault's `fulfillEpoch` goes
/// through. One mark while the venue answers gives the second silence a full freeze. These tests pass on
/// purpose
/// @dev The venue holds half the vault's USDC and a redemption is queued for the epoch that falls due while
/// the venue is silent the second time
contract AYCSilentStampTest is AYCSilentStampBase {
    /// @notice With no mark between the venue answering again and the second silence, the second silence
    /// reuses the first stamp, which is older than the window. The venue is silent and counted at its
    /// watermark, nothing is frozen, and `fulfillEpoch` prices the queued epoch
    function test_fulfillEpoch_secondSilenceWithNoMarkInBetweenGetsNoFreeze() public {
        (uint256 held, uint64 eligible) = _firstSilenceThenRecovery();
        _secondSilence();

        (, address[] memory unreadable,) = metaVifi.aycStatus();
        assertEq(unreadable.length, 1, "the venue is silent the second time");
        assertEq(aycFrozenHeldOf(metaVifi), 0, "the stale stamp leaves the second silence unfrozen");

        vm.warp(eligible);
        vault.fulfillEpoch();

        (,,, uint256 price,,) = vault.epochAt(1);
        assertGt(price, 0, "fulfillEpoch priced the epoch while the venue was silent");
        assertEq(metaVifi.aycMarked(address(venue)), held, "the silent venue still counts at its watermark");
    }

    /// @notice Control: one `markYield` while the venue answers clears the stamp, so the second silence is
    /// frozen from its first second at the venue's watermark and `fulfillEpoch` reverts with it
    function test_fulfillEpoch_markWhileTheVenueAnswersGivesTheSecondSilenceAFullFreeze() public {
        (uint256 held, uint64 eligible) = _firstSilenceThenRecovery();
        keeper.markYield();
        _secondSilence();

        assertEq(aycFrozenHeldOf(metaVifi), held, "the second silence is frozen at the venue's watermark");

        vm.warp(eligible);
        vm.expectRevert(abi.encodeWithSelector(Errors.AYC__VenueFrozen.selector, held));
        vault.fulfillEpoch();
    }

    /// @notice The stamp an operator reads to time a write-down: zero before any mark found a silence, the time of
    /// the first mark that found it, kept by a later mark that still finds it, and zero once a mark reads the
    /// venue trusted
    function test_silentSince_isZeroThenTheStampThenZeroAgain() public {
        usdc.mint(lp, DEPOSIT);
        vm.startPrank(lp);
        IERC20(address(usdc)).approve(address(vault), DEPOSIT);
        vault.deposit(DEPOSIT, lp);
        vm.stopPrank();
        metaVifi.deployIdle(address(venue), IN_VENUE);
        assertEq(metaVifi.silentSince(address(venue)), 0, "no mark has found a silence");

        uint256 stamp = START + FIRST_SILENCE_AT;
        vm.warp(stamp);
        venue.setUnreadable(true);
        (, address[] memory unreadable,) = metaVifi.aycStatus();
        assertEq(unreadable.length, 1, "a read finds the venue unreadable");
        assertEq(metaVifi.silentSince(address(venue)), 0, "a read alone stamps nothing");
        keeper.markYield();
        assertEq(metaVifi.silentSince(address(venue)), stamp, "the mark that found the silence stamps it");

        vm.warp(stamp + 1 hours);
        keeper.markYield();
        assertEq(metaVifi.silentSince(address(venue)), stamp, "a later mark keeps the first stamp");

        venue.setUnreadable(false);
        keeper.markYield();
        assertEq(metaVifi.silentSince(address(venue)), 0, "a mark that reads the venue trusted clears it");
    }

    /*  helpers  */

    /// @dev A queued redemption, a first silence that a mark sees and that freezes, and the venue
    /// answering again after the freeze window. Returns the venue's watermark and the epoch's eligible time
    function _firstSilenceThenRecovery() internal returns (uint256 held, uint64 eligible) {
        usdc.mint(lp, DEPOSIT);
        vm.startPrank(lp);
        IERC20(address(usdc)).approve(address(vault), DEPOSIT);
        uint256 shares = vault.deposit(DEPOSIT, lp);
        vault.requestRedeem(shares / 2, lp, lp);
        vm.stopPrank();
        metaVifi.deployIdle(address(venue), IN_VENUE);
        held = metaVifi.aycMarked(address(venue));
        (, eligible,,,,) = vault.epochAt(1);
        assertGt(eligible, START + SECOND_SILENCE_AT, "setup: the epoch falls due after the second silence starts");

        vm.warp(START + FIRST_SILENCE_AT);
        venue.setUnreadable(true);
        keeper.markYield();
        assertEq(aycFrozenHeldOf(metaVifi), held, "the first silence freezes");

        vm.warp(START + ANSWERS_AGAIN_AT);
        venue.setUnreadable(false);
        (, address[] memory unreadable,) = metaVifi.aycStatus();
        assertEq(unreadable.length, 0, "the venue is trusted again");
        assertEq(aycFrozenHeldOf(metaVifi), 0, "nothing is frozen once the venue answers");
    }

    /// @dev The venue goes silent again, more than one freeze window after the first stamp
    function _secondSilence() internal {
        vm.warp(START + SECOND_SILENCE_AT);
        venue.setUnreadable(true);
    }
}
