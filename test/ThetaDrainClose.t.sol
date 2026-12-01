// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "test/ForkFixture.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "src/utils/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @notice Pins an accepted state: anyone can make a theta close due through an ssAMM drain, and the
/// Guardian pause is the control. Theta reads the ssAMM's rwaFiat reserve over the circulating vFiat, and
/// vFiat sold into the ssAMM still counts as circulating. So a VARQ expansion followed by an ssAMM sale of
/// the vFiat takes theta under its floor, and the attacker holds nothing afterwards. One grace window
/// later the permissionless door closes the currency. These tests pass on purpose
/// @dev Runs on a Base fork at a fee rate of 20 bps and the 5% floor, with one currency. The drain is
/// sized by the loop, not by a constant: it stops at the first step that leaves theta under the floor
contract ThetaDrainCloseTest is ForkFixture {
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant GAMMA_20BPS = 0.002e18;

    /// @dev One drain step spends a 200th of the provision, so theta ends within one step of the floor
    uint256 internal constant DRAIN_STEPS = 200;
    uint256 internal constant MAX_STEPS = 400;

    /// @dev The test's own clock. Under via-IR a read of `block.timestamp` inside one test call can be
    /// folded to its first value, so every warp goes through `_warpBy` and every time read uses `clock`
    uint256 internal clock;
    uint256 internal blk;

    MetaVifi internal meta;
    TestSwapper internal router;
    bytes32 internal id;
    address internal attacker = makeAddr("drainAttacker");
    address internal curer = makeAddr("drainCurer");

    function setUp() public override {
        super.setUp();
        address rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        ViFiFactory factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);

        uint256 float_ = 2 * PROVISION;
        fundUSDC(lp, float_);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), float_);
        meta.putFloat(float_);
        vm.stopPrank();

        ssAMMHook hook = _deployHookFor(SSAMM_A);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA_20BPS,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60,
                thetaMin: THETA_MIN
            })
        );
        clock = block.timestamp;
        blk = block.number;
        assertGe(meta.theta(id), THETA_MIN, "setup: theta starts above the floor");
        assertEq(meta.thetaBreachedAtOf(id), 0, "setup: no breach is on record");
    }

    /// @notice A VARQ expansion followed by an ssAMM sale of the vFiat takes theta under the floor and
    /// opens the breach record at that swap. The attacker ends up holding rwaFiat only
    function test_drain_expansionThenSsammSaleTakesThetaUnderTheFloor() public {
        (uint256 spent, uint256 fiat) = _drain();

        assertLt(meta.theta(id), THETA_MIN, "the drain left theta under the floor");
        assertEq(meta.thetaBreachedAtOf(id), clock, "the swap itself opened the breach record");
        assertGt(spent, 0, "the drain spent something");
        assertEq(IERC20(Addresses.CNGN).balanceOf(attacker), fiat, "the attacker holds the rwaFiat the ssAMM paid");
        assertEq(IERC20(address(meta.currency(id).ft)).balanceOf(attacker), 0, "the attacker holds no vFiat");
    }

    /// @notice The expansion alone does not do it. The same USDC expanded and held as vFiat leaves theta
    /// over the floor, so the ssAMM sale is what removes the rwaFiat from the book
    function test_expansion_heldAsVFiatKeepsThetaOverTheFloor() public {
        uint256 snapshot = vm.snapshotState();
        (uint256 spent,) = _drain();
        vm.revertToState(snapshot);

        _expand(spent);

        assertGe(meta.theta(id), THETA_MIN, "the held expansion kept theta over the floor");
        assertEq(meta.thetaBreachedAtOf(id), 0, "no breach record opened");
    }

    /// @notice The attacker gives the rwaFiat away at once and holds neither token. The breach still
    /// stands: the door checkpoints in the same block, answers Curing one second short of the grace
    /// window, and closes the currency at the window
    function test_enforceTermination_closesOneGraceWindowAfterADrainWithNothingHeld() public {
        (, uint256 fiat) = _drain();
        vm.prank(attacker);
        IERC20(Addresses.CNGN).transfer(address(0xdead), fiat);
        assertEq(IERC20(Addresses.CNGN).balanceOf(attacker), 0, "the attacker holds no rwaFiat");
        assertEq(IERC20(address(meta.currency(id).ft)).balanceOf(attacker), 0, "the attacker holds no vFiat");

        (DataTypes.ThetaOutcome sameBlock,) = keeper.enforceTermination(id);
        assertTrue(sameBlock != DataTypes.ThetaOutcome.Closed, "no close in the block of the drain");

        _warpBy(GRACE_WINDOW - 1);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one second short of the window");
        assertFalse(meta.currency(id).terminated, "not closed one second short");

        _warpBy(1);
        (DataTypes.ThetaOutcome due,) = keeper.enforceTermination(id);
        assertEq(uint256(due), uint256(DataTypes.ThetaOutcome.Closed), "closed at the window");
        assertTrue(meta.currency(id).terminated, "an outsider's drain closed the currency");
    }

    /// @notice The Guardian pause tolls the breach clock. Five of the seven days run, a seven-day pause
    /// stops the door and the clock, and the close comes two days after the pause ends and not before
    function test_enforceTermination_guardianPauseTollsTheClockOfADrain() public {
        _drain();
        uint256 breachedAt = meta.thetaBreachedAtOf(id);
        assertEq(breachedAt, clock, "the drain opened the record");

        _warpBy(5 days);
        meta.pause(false, id, 7 days);
        uint256 pausedUntil = clock + 7 days;

        _warpBy(1 days);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.CurrencyPaused.selector, id, pausedUntil));
        keeper.enforceTermination(id);

        // Past a plain grace window from the breach, and still no close: the paused days do not count
        _warpBy(pausedUntil - clock);
        assertGt(clock, breachedAt + GRACE_WINDOW, "the grace window from the breach has passed");
        (DataTypes.ThetaOutcome atPauseEnd,) = keeper.enforceTermination(id);
        assertEq(uint256(atPauseEnd), uint256(DataTypes.ThetaOutcome.Curing), "the pause end does not close it");

        _warpBy(2 days - 1);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one second short of the remaining time");
        assertFalse(meta.currency(id).terminated, "not closed one second short");

        _warpBy(1);
        (DataTypes.ThetaOutcome due,) = keeper.enforceTermination(id);
        assertEq(uint256(due), uint256(DataTypes.ThetaOutcome.Closed), "closed after the pause and the remaining time");
        assertTrue(meta.currency(id).terminated);
    }

    /// @notice A cure moves the close out. Five days in, rwaFiat sold into the ssAMM lifts theta over the
    /// floor. A drain an hour later starts a new stretch below on the saved record, which the hour above
    /// ran down by thirty minutes. The close lands two days and thirty minutes after that second drain,
    /// which is after the first deadline
    function test_enforceTermination_aCureMovesTheCloseOut() public {
        _drain();
        uint256 firstDue = clock + GRACE_WINDOW;

        _warpBy(5 days);
        _cure(_fiatToReach(THETA_MIN * 3 / 2));
        assertGe(meta.theta(id), THETA_MIN, "the cure lifted theta over the floor");

        _warpBy(1 hours);
        _redrain();
        assertLt(meta.theta(id), THETA_MIN, "the second drain put theta under the floor again");
        uint256 secondDrainAt = clock;
        uint256 closeAt = secondDrainAt + 2 days + 30 minutes;
        assertGt(closeAt, firstDue, "the close is later than the first deadline");

        _warpBy(firstDue - clock);
        (DataTypes.ThetaOutcome atFirstDue,) = keeper.enforceTermination(id);
        assertEq(uint256(atFirstDue), uint256(DataTypes.ThetaOutcome.Curing), "the first deadline closes nothing");
        assertFalse(meta.currency(id).terminated, "the cured currency stands at the first deadline");

        _warpBy(closeAt - 1 - clock);
        (DataTypes.ThetaOutcome early,) = keeper.enforceTermination(id);
        assertEq(uint256(early), uint256(DataTypes.ThetaOutcome.Curing), "one second short of the moved close");
        assertFalse(meta.currency(id).terminated, "not closed one second short");

        _warpBy(1);
        (DataTypes.ThetaOutcome due,) = keeper.enforceTermination(id);
        assertEq(uint256(due), uint256(DataTypes.ThetaOutcome.Closed), "closed when the saved record runs out");
        assertTrue(meta.currency(id).terminated);
    }

    /*  helpers  */

    function _warpBy(uint256 dt) internal {
        clock += dt;
        vm.warp(clock);
        blk += 1;
        vm.roll(blk);
    }

    function _expand(uint256 usd) internal returns (uint256 ft) {
        fundUSDC(address(router), usd);
        ft = router.expansion(id, usd, attacker);
    }

    /// @dev One drain step: USDC in, vFiat bought by the VARQ expansion and sold into the ssAMM in one
    /// lock, rwaFiat out to the attacker
    function _drainStep(uint256 usd) internal returns (uint256 fiat) {
        fundUSDC(attacker, usd);
        vm.startPrank(attacker);
        IERC20(Addresses.USDC).approve(address(router), usd);
        fiat = router.usdcToFiat(id, usd, 0, attacker);
        vm.stopPrank();
    }

    /// @dev Steps of a 200th of the provision until theta is under the floor
    function _drain() internal returns (uint256 spent, uint256 fiat) {
        uint256 chunk = PROVISION / DRAIN_STEPS;
        for (uint256 i = 0; i < MAX_STEPS && meta.theta(id) >= THETA_MIN; i++) {
            fiat += _drainStep(chunk);
            spent += chunk;
        }
    }

    /// @dev The same loop in steps a fifth as large, so a re-drain stops close to the floor
    function _redrain() internal {
        uint256 chunk = PROVISION / (5 * DRAIN_STEPS);
        for (uint256 i = 0; i < MAX_STEPS && meta.theta(id) >= THETA_MIN; i++) {
            _drainStep(chunk);
        }
    }

    /// @dev rwaFiat, 6 dp, that an ssAMM swap must add to lift theta to `target`, ignoring the lift that
    /// the vFiat the swap buys back gives. The rwaFiat reserve over the circulating vFiat is theta, so
    /// the reserve has to grow by the same ratio as the target over theta
    function _fiatToReach(uint256 target) internal view returns (uint256) {
        ssAMMHook hook = ssAMMHook(address(meta.currency(id).ssammKey.hooks));
        (uint256 r0, uint256 r1) = hook.reserves();
        bool ftIsCurrency0 = address(meta.currency(id).ft) < Addresses.CNGN;
        uint256 rwaReserve = ftIsCurrency0 ? r1 : r0;
        uint256 theta = meta.theta(id);
        return rwaReserve * (target - theta) / theta + 1;
    }

    /// @dev rwaFiat sold into the ssAMM and routed on to USDC for the curer
    function _cure(uint256 fiat) internal {
        fundCNGN(curer, fiat);
        vm.startPrank(curer);
        IERC20(Addresses.CNGN).approve(address(router), fiat);
        router.fiatToUsdc(id, fiat, 0, curer);
        vm.stopPrank();
    }
}
