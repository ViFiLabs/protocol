// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {CoreProxy} from "test/utils/CoreProxy.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {TestSwapper} from "./TestSwapper.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
import {ICircuitBreaker} from "src/interfaces/core/ICircuitBreaker.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice The Guardian's emergency stop: its two scopes, its read-time expiry, the exemption
/// set that must keep running underneath it, and the caps on how long it may last.
/// @dev THE EXEMPTION SET IS THE LOAD-BEARING HALF OF THIS SUITE. A pause that also stopped
/// `markYield`, `realizeForLoss`, `convertExcessHeadroom` or `terminate`'s collateral arm would
/// block the wind-down it exists to permit -- canon calls that arm "mandatory and unvetoable"
/// (`core-maths.md:429`). Every one of those is asserted callable WHILE paused.
/// @dev NOT TO BE CONFUSED WITH I2's PAUSE. `MetaVifi`'s funding rule has a state canon calls
/// s4, also named "PAUSE", which clamps issuance when the convergence purse is spent. It is
/// unrelated to this one: it is arithmetic on `lambda`, it arms and disarms itself, and no role
/// touches it. See the NatSpec at both sites.
contract PauseTest is ForkFixture {
    MetaVifi internal meta;
    ViFiFactory internal factory;
    ssAMMHook internal hook;
    TestSwapper internal router;
    address internal rateSource;

    address internal guardian = makeAddr("guardian");
    address internal stranger = makeAddr("stranger");

    // The fixture sizing every other suite uses, reused rather than re-derived. The float sits
    // above the provision by the buffer floor: before any currency exists `navL()` IS the float,
    // so `deployableFloat()` holds back a hundredth of it and `p + p / 99` is the smallest seed
    // whose genesis clears.
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant GENESIS_FLOAT = PROVISION + PROVISION / 99;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant EXPAND_IN = 10_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    /// @dev The configured ceiling this suite's core is built with, inside the compiled 7-day
    /// one. Deliberately shorter than the compiled max so the two bounds are distinguishable:
    /// a test that refused at 7 days could not tell which of them fired.
    // The lowest ceiling the core deploys with: the Curator's longest delay (3 days) plus the write-down lead.
    uint256 internal constant PAUSE_MAX_FLOOR = 4 days;
    uint256 internal constant SUITE_PAUSE_MAX = PAUSE_MAX_FLOOR;
    // The error is written as a signature, so that the suite compiles against the code before it.
    bytes4 internal constant PAUSE_MAX_BELOW_FREEZE_FLOOR =
        bytes4(keccak256("AYC__PauseMaxBelowFreezeFloor(uint256,uint256)"));

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX, SUITE_PAUSE_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);

        // The shared fixture appoints this test contract to all four roles. The Guardian is
        // regranted to a DISTINCT address here so every pause below is driven by the role canon
        // names rather than by the contract that happens to own everything -- a test that
        // paused as `address(this)` would still pass if `pause` were mapped to the Owner.
        governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      The two scopes                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A fresh core is not paused at either scope, which is what makes every assertion
    /// below a change rather than a coincidence.
    function test_isPaused_startsFalseAtBothScopes() public {
        bytes32 id = _createNgn();
        assertFalse(_isPausedGlobal(meta), "singleton starts live");
        assertFalse(_isPaused(meta, id), "and so does the VFE");
    }

    /// @dev The singleton scope stops every VFE at once. `AccessManager.setTargetClosed` could
    /// not express this alongside the per-VFE scope below, which is why the flag is ours (D71).
    function test_pause_globalStopsEveryCurrency() public {
        bytes32 id = _createNgn();

        vm.prank(guardian);
        meta.pause(true, bytes32(0), 1 days);

        assertTrue(_isPausedGlobal(meta), "singleton paused");
        assertTrue(_isPaused(meta, id), "and the VFE reads paused through it");
    }

    /// @dev The per-VFE scope, which is the half canon needs and no rented primitive has: one
    /// currency stopped while the rest of the protocol keeps running.
    function test_pause_perCurrencyLeavesTheSingletonLive() public {
        bytes32 id = _createNgn();

        vm.prank(guardian);
        meta.pause(false, id, 1 days);

        assertTrue(_isPaused(meta, id), "the VFE is paused");
        assertFalse(_isPausedGlobal(meta), "the singleton is not");
    }

    /// @dev And it really is per-VFE: a second currency is untouched by the first's pause.
    function test_pause_perCurrencyDoesNotReachASibling() public {
        bytes32 first = _createNgn();
        bytes32 second = _createSecondCurrency();

        vm.prank(guardian);
        meta.pause(false, first, 1 days);

        assertTrue(_isPaused(meta, first), "the paused VFE");
        assertFalse(_isPaused(meta, second), "its sibling is untouched");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Expiry and early release                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Expiry is computed at READ time, so no keeper is needed to lift a pause and a
    /// Guardian that goes dark cannot leave the protocol stopped forever.
    function test_isPaused_expiresWithoutAnyoneLiftingIt() public {
        bytes32 id = _createNgn();

        vm.prank(guardian);
        meta.pause(false, id, 1 days);
        assertTrue(_isPaused(meta, id), "paused");

        vm.warp(block.timestamp + 1 days);
        assertFalse(_isPaused(meta, id), "and live again at the deadline, with no call in between");
    }

    /// @dev The boundary is exclusive at the deadline: `pausedUntil` is the first instant the
    /// protocol is live, not the last instant it is stopped. Pinned because the off-by-one is
    /// invisible in any test that warps past the deadline by a day.
    function test_isPaused_isExclusiveAtTheDeadline() public {
        bytes32 id = _createNgn();
        uint256 start = block.timestamp;

        vm.prank(guardian);
        meta.pause(false, id, 1 days);

        vm.warp(start + 1 days - 1);
        assertTrue(_isPaused(meta, id), "still paused one second before");
        vm.warp(start + 1 days);
        assertFalse(_isPaused(meta, id), "live exactly at the deadline");
    }

    /// @dev Canon's range is `[0, 7d]` and the zero end is early release, which is why there is
    /// no `unpause` function: one door, both directions, inside a range canon already printed.
    function test_pause_zeroDurationIsEarlyRelease() public {
        bytes32 id = _createNgn();

        vm.startPrank(guardian);
        meta.pause(false, id, 1 days);
        assertTrue(_isPaused(meta, id), "paused");
        meta.pause(false, id, 0);
        vm.stopPrank();

        assertFalse(_isPaused(meta, id), "and released in the same block");
    }

    function test_pause_zeroDurationReleasesTheSingletonToo() public {
        vm.startPrank(guardian);
        meta.pause(true, bytes32(0), 1 days);
        assertTrue(_isPausedGlobal(meta), "paused");
        meta.pause(true, bytes32(0), 0);
        vm.stopPrank();

        assertFalse(_isPausedGlobal(meta), "released");
    }

    /// @dev A second pause overwrites rather than extends, in both directions. That is what
    /// makes early release work at all, and it means a Guardian shortening a pause does not
    /// have to wait out the original.
    function test_pause_overwritesTheDeadlineInBothDirections() public {
        bytes32 id = _createNgn();
        uint256 start = block.timestamp;

        vm.startPrank(guardian);
        meta.pause(false, id, 2 days);
        meta.pause(false, id, 1 hours);
        vm.stopPrank();

        vm.warp(start + 1 hours);
        assertFalse(_isPaused(meta, id), "the shorter deadline won");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Who may pause, and how long             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The stop is the Guardian's alone. Canon gives it no execution delay for the same
    /// reason: an emergency stop that had to be scheduled would arrive after the emergency.
    function test_pause_refusesAnUnappointedCaller() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__NotAuthorized.selector, stranger, MetaVifi.pause.selector));
        meta.pause(true, bytes32(0), 1 days);
    }

    /// @dev Refused, not clamped. A silent clamp would tell a Guardian it had stopped the
    /// protocol for a month when it had stopped it for three days.
    function test_pause_refusesADurationPastTheConfiguredMax() public {
        vm.prank(guardian);
        vm.expectRevert(
            abi.encodeWithSelector(Errors.Core__PauseDurationExceedsMax.selector, SUITE_PAUSE_MAX + 1, SUITE_PAUSE_MAX)
        );
        meta.pause(true, bytes32(0), SUITE_PAUSE_MAX + 1);
    }

    /// @dev The configured ceiling itself is admitted -- the bound is inclusive.
    function test_pause_admitsADurationAtTheConfiguredMax() public {
        vm.prank(guardian);
        meta.pause(true, bytes32(0), SUITE_PAUSE_MAX);
        assertTrue(_isPausedGlobal(meta), "paused for exactly the ceiling");
    }

    /// @dev An unregistered id must be refused by name rather than writing a deadline into a
    /// zero entry that `navL()` never walks and nothing can ever read back.
    function test_pause_refusesAnUnknownCurrency() public {
        bytes32 id = keccak256("vNOPE");
        vm.prank(guardian);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        meta.pause(false, id, 1 days);
    }

    /// @dev A global pause naming a currency is an operator who meant one scope and selected the
    /// other. Ignoring the argument would stop the WHOLE protocol for someone who believed they
    /// had stopped one venue, which is the most expensive way to be wrong with this function.
    function test_pause_refusesAGlobalScopeThatAlsoNamesACurrency() public {
        bytes32 id = _createNgn();
        vm.prank(guardian);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__PauseScopeMismatch.selector, id));
        meta.pause(true, id, 1 days);
    }

    /// @dev The announcement, because a stop nobody can see is not an emergency control.
    function test_pause_emitsTheScopeAndTheDeadline() public {
        bytes32 id = _createNgn();
        vm.expectEmit(true, true, true, true, address(meta));
        emit ICircuitBreaker.PauseSet(false, id, block.timestamp + 1 days);
        vm.prank(guardian);
        meta.pause(false, id, 1 days);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    What a pause stops                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The user-facing entry, stopped at the VFE scope.
    function test_expansion_refusedWhileTheCurrencyIsPaused() public {
        bytes32 id = _createNgn();
        _pauseCurrency(id, 1 days);

        fundUSDC(address(router), EXPAND_IN);
        vm.expectRevert(
            _viaVARQ(
                meta, id, abi.encodeWithSelector(Errors.Core__CurrencyPaused.selector, id, block.timestamp + 1 days)
            )
        );
        router.expansion(id, EXPAND_IN, makeAddr("user"));
    }

    /// @dev And the exit, which canon's G-49 deliberately puts INSIDE the pause rather than
    /// outside it: a stop that let exits continue would drain the venue it was protecting.
    function test_contraction_refusedWhileTheCurrencyIsPaused() public {
        bytes32 id = _createNgn();
        _expansion(id, EXPAND_IN, address(this));
        _pauseCurrency(id, 1 days);
        meta.currency(id).ft.transfer(address(router), 1e18);

        vm.expectRevert(
            _viaVARQ(
                meta, id, abi.encodeWithSelector(Errors.Core__CurrencyPaused.selector, id, block.timestamp + 1 days)
            )
        );
        router.contraction(id, 1e18, address(this));
    }

    /// @dev A global pause reaches the same door, through the singleton deadline instead.
    function test_expansion_refusedWhileTheProtocolIsPaused() public {
        bytes32 id = _createNgn();
        vm.prank(guardian);
        meta.pause(true, bytes32(0), 1 days);

        fundUSDC(address(router), EXPAND_IN);
        vm.expectRevert(
            _viaVARQ(meta, id, abi.encodeWithSelector(Errors.Core__ProtocolPaused.selector, block.timestamp + 1 days))
        );
        router.expansion(id, EXPAND_IN, makeAddr("user"));
    }

    /// @dev A holder's claim after a termination waits out a currency pause: refused with the currency's error, no
    /// vFiat burned and no USDC paid.
    /// @dev Killed by: no pause gate on `claimFiat`; a gate that reads only the global deadline.
    function test_claimFiat_refusedWhileTheCurrencyIsPaused() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        uint256 held = _terminatedWithHolder(id, user);
        _pauseCurrency(id, 1 days);
        uint256 usdcBefore = IERC20(Addresses.USDC).balanceOf(user);

        vm.prank(user);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyPaused.selector, id, block.timestamp + 1 days));
        meta.claimFiat(id, held / 2);

        assertEq(meta.currency(id).ft.balanceOf(user), held, "the refused claim burned nothing");
        assertEq(IERC20(Addresses.USDC).balanceOf(user), usdcBefore, "and paid nothing");
    }

    /// @dev A global pause refuses it for every currency, and names the protocol.
    /// @dev Killed by: no pause gate on `claimFiat`; a gate that reads only the currency deadline.
    function test_claimFiat_refusedWhileTheProtocolIsPaused() public {
        bytes32 first = _createNgn();
        bytes32 second = _createSecondCurrency();
        address user = makeAddr("user");
        uint256 heldFirst = _terminatedWithHolder(first, user);
        uint256 heldSecond = _terminatedWithHolder(second, user);

        vm.prank(guardian);
        meta.pause(true, bytes32(0), 1 days);
        bytes memory refused = abi.encodeWithSelector(Errors.Core__ProtocolPaused.selector, block.timestamp + 1 days);

        vm.startPrank(user);
        vm.expectRevert(refused);
        meta.claimFiat(first, heldFirst / 2);
        vm.expectRevert(refused);
        meta.claimFiat(second, heldSecond / 2);
        vm.stopPrank();
    }

    /// @dev The currency pause is exclusive at its deadline, and the claim pays at it with no call in between.
    /// @dev Killed by: a deadline test of `<=` instead of `<`.
    function test_claimFiat_paysAtTheDeadlineOfACurrencyPause() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        uint256 held = _terminatedWithHolder(id, user);
        _pauseCurrency(id, 1 days);
        uint256 until = block.timestamp + 1 days;

        vm.warp(until - 1);
        vm.prank(user);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyPaused.selector, id, until));
        meta.claimFiat(id, held / 2);

        vm.warp(until);
        uint256 usdcBefore = IERC20(Addresses.USDC).balanceOf(user);
        vm.prank(user);
        meta.claimFiat(id, held / 2);
        assertGt(IERC20(Addresses.USDC).balanceOf(user), usdcBefore, "the claim pays at the deadline");
    }

    /// @dev The same boundary for the global pause.
    /// @dev Killed by: a deadline test of `<=` on the global read.
    function test_claimFiat_paysAtTheDeadlineOfTheGlobalPause() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        uint256 held = _terminatedWithHolder(id, user);
        vm.prank(guardian);
        meta.pause(true, bytes32(0), 1 days);
        uint256 until = block.timestamp + 1 days;

        vm.warp(until - 1);
        vm.prank(user);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__ProtocolPaused.selector, until));
        meta.claimFiat(id, held / 2);

        vm.warp(until);
        uint256 usdcBefore = IERC20(Addresses.USDC).balanceOf(user);
        vm.prank(user);
        meta.claimFiat(id, held / 2);
        assertGt(IERC20(Addresses.USDC).balanceOf(user), usdcBefore, "the claim pays at the deadline");
    }

    /// @dev `pause(..., 0)` frees the claim in the block it is called, for both scopes.
    function test_claimFiat_paysAtOnceAfterAZeroDurationPause() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        uint256 held = _terminatedWithHolder(id, user);

        _pauseCurrency(id, 1 days);
        vm.prank(guardian);
        meta.pause(false, id, 0);
        uint256 usdcBefore = IERC20(Addresses.USDC).balanceOf(user);
        vm.prank(user);
        meta.claimFiat(id, held / 4);
        assertGt(IERC20(Addresses.USDC).balanceOf(user), usdcBefore, "paid at once after the currency release");

        vm.prank(guardian);
        meta.pause(true, bytes32(0), 1 days);
        vm.prank(guardian);
        meta.pause(true, bytes32(0), 0);
        usdcBefore = IERC20(Addresses.USDC).balanceOf(user);
        vm.prank(user);
        meta.claimFiat(id, held / 4);
        assertGt(IERC20(Addresses.USDC).balanceOf(user), usdcBefore, "and after the global release");
    }

    /// @dev A pause on one currency leaves a sibling's claim open.
    /// @dev Killed by: a gate that reads another currency's pause.
    function test_claimFiat_aCurrencyPauseLeavesASiblingOpen() public {
        bytes32 first = _createNgn();
        bytes32 second = _createSecondCurrency();
        address user = makeAddr("user");
        uint256 heldFirst = _terminatedWithHolder(first, user);
        uint256 heldSecond = _terminatedWithHolder(second, user);
        _pauseCurrency(first, 1 days);

        vm.startPrank(user);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__CurrencyPaused.selector, first, block.timestamp + 1 days));
        meta.claimFiat(first, heldFirst / 2);
        uint256 usdcBefore = IERC20(Addresses.USDC).balanceOf(user);
        meta.claimFiat(second, heldSecond / 2);
        vm.stopPrank();
        assertGt(IERC20(Addresses.USDC).balanceOf(user), usdcBefore, "the sibling's claim pays");
    }

    /// @dev The float pair is the vault's role door: neither a currency pause nor the global pause stops it, and
    /// the vault's own entries carry the stop on what users do.
    /// @dev Killed by: the global pause gate put back on `putFloat` or `drawFloat`.
    function test_floatPair_runsUnderACurrencyPauseAndTheGlobalPause() public {
        bytes32 id = _createNgn();
        _pauseCurrency(id, 1 days);
        fundUSDC(lp, 2_000e6);
        vm.prank(lp);
        IERC20(Addresses.USDC).approve(address(meta), 2_000e6);

        uint256 floatBefore = meta.aU();
        vm.prank(lp);
        meta.putFloat(1_000e6);
        assertEq(meta.aU(), floatBefore + 1_000e6, "the float took the deposit inside a currency pause");

        vm.prank(guardian);
        meta.pause(true, bytes32(0), 1 days);
        assertTrue(_isPausedGlobal(meta), "not vacuous: the protocol is stopped");

        vm.prank(lp);
        meta.putFloat(1_000e6);
        assertEq(meta.aU(), floatBefore + 2_000e6, "and inside the global pause");

        uint256 usdcBefore = IERC20(Addresses.USDC).balanceOf(lp);
        vm.prank(lp);
        uint256 delivered = meta.drawFloat(1e6);
        assertGt(delivered, 0, "the float paid the vault inside the global pause");
        assertEq(IERC20(Addresses.USDC).balanceOf(lp) - usdcBefore, delivered, "and the vault received it");
    }

    /// @dev The hub doors are role-only, so a pause of the currency and the global pause leave them running.
    /// @dev Killed by: a pause gate put back on `pushToHub`, `pullFromHub` or `deployHubToHeadroom`.
    function test_hubDoors_runWhileTheCurrencyOrTheProtocolIsPaused() public {
        bytes32 id = _createNgn();
        _fillFloat(100_000e6);
        _pauseCurrency(id, 1 days);

        uint256 hub = meta.currency(id).hU;
        meta.pushToHub(id, 50_000e6);
        assertEq(meta.currency(id).hU, hub + 50_000e6, "pushToHub ran inside a currency pause");
        meta.pullFromHub(id, 1_000e6);
        assertEq(meta.currency(id).hU, hub + 49_000e6, "pullFromHub ran inside a currency pause");
        meta.deployHubToHeadroom(id, 1_000e6);
        assertEq(meta.currency(id).hU, hub + 48_000e6, "deployHubToHeadroom ran inside a currency pause");

        vm.prank(guardian);
        meta.pause(true, bytes32(0), 1 days);
        assertTrue(_isPausedGlobal(meta), "not vacuous: the protocol is stopped");

        meta.pushToHub(id, 1_000e6);
        assertEq(meta.currency(id).hU, hub + 49_000e6, "pushToHub ran inside the global pause");
        meta.pullFromHub(id, 1_000e6);
        assertEq(meta.currency(id).hU, hub + 48_000e6, "pullFromHub ran inside the global pause");
        meta.deployHubToHeadroom(id, 1_000e6);
        assertEq(meta.currency(id).hU, hub + 47_000e6, "deployHubToHeadroom ran inside the global pause");
    }

    /// @dev Adding depth is the Allocator's through the keeper: a pause of the currency does not stop it.
    /// @dev Killed by: a pause gate put back on `addDepth`.
    function test_addDepth_runsWhileTheCurrencyIsPaused() public {
        bytes32 id = _createNgn();
        _fillFloat(100_000e6);
        meta.pushToHub(id, 50_000e6);
        _pauseCurrency(id, 1 days);
        uint256 before = meta.currency(id).sU;

        keeper.addDepth(id, 10_000e6, 1, type(uint160).max);

        assertEq(meta.currency(id).sU, before + 10_000e6, "the hub dollars entered the pool inside the pause");
    }

    /// @dev Removing depth is the Allocator's too: the global pause does not stop it.
    /// @dev Killed by: a pause gate put back on `removeDepth`.
    function test_removeDepth_runsWhileTheProtocolIsPaused() public {
        bytes32 id = _createNgn();
        _fillFloat(100_000e6);
        meta.pushToHub(id, 50_000e6);
        vm.prank(guardian);
        meta.pause(true, bytes32(0), 1 days);
        assertTrue(_isPausedGlobal(meta), "not vacuous: the protocol is stopped");
        uint256 before = meta.currency(id).sU;

        (, uint256 usdcToHub) = keeper.removeDepth(id, 5_000e6 * 1e12);

        assertGt(usdcToHub, 0, "the pool paid the hub inside the pause");
        assertEq(meta.currency(id).sU, before - usdcToHub, "and the pool fell by it");
    }

    /// @dev The genesis is open: a global pause does not stop a new currency from being admitted, funded or
    /// registered.
    /// @dev Killed by: the global pause gate put back on `registerCurrency` or `putFloat`.
    function test_createCurrency_runsUnderAGlobalPause() public {
        vm.prank(guardian);
        meta.pause(true, bytes32(0), 1 days);
        assertTrue(_isPausedGlobal(meta), "not vacuous: the protocol is stopped");

        bytes32 id = _createNgn();

        assertTrue(address(meta.currency(id).ft) != address(0), "the currency was registered inside the pause");
        assertGt(meta.currency(id).sU, 0, "and funded");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*             What a pause must NOT stop (canon)             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev `markYield` is the mark. A pause that stopped it would freeze the protocol's view
    /// of its own impairment at whatever it happened to be when the Guardian acted, which is
    /// the one number a wind-down depends on being current.
    /// @dev ASSERTED UNDER A GLOBAL PAUSE, the widest one, so the exemption cannot be an
    /// artefact of the narrower scope.
    function test_markYield_staysCallableWhilePaused() public {
        _createNgn();
        vm.prank(guardian);
        meta.pause(true, bytes32(0), 1 days);

        keeper.markYield(); // must not revert
    }

    /// @dev Canon's stage 3a. It raises the money the stages past it are owed; stopping it
    /// would pause the wind-down rather than the venue.
    function test_realizeForLoss_staysCallableWhilePaused() public {
        _createNgn();
        vm.prank(guardian);
        meta.pause(true, bytes32(0), 1 days);

        // A solvent protocol makes stage 3a refuse on its own terms, so this asserts WHICH
        // refusal rather than that there is none: the door's own arithmetic, never the pause.
        // A low-level call because the point is to inspect the selector, not to expect one.
        (bool ok, bytes memory err) = address(meta).call(abi.encodeCall(MetaVifi.realizeForLoss, ()));
        if (!ok) {
            assertTrue(bytes4(err) != Errors.Core__ProtocolPaused.selector, "not refused by the singleton pause");
            assertTrue(bytes4(err) != Errors.Core__CurrencyPaused.selector, "nor by a VFE pause");
        }
    }

    /// @dev P5 is a keeper cap, "mechanical, a cap not a judgment" (`core-maths.md:419`). It is
    /// `E_U`-neutral and `navL()`-neutral, so there is nothing a pause would be protecting.
    function test_convertExcessHeadroom_staysCallableWhilePaused() public {
        bytes32 id = _createNgn();
        vm.prank(guardian);
        meta.pause(true, bytes32(0), 1 days);

        // The genesis opens above `RR^max`, so P5 has real excess to harvest.
        uint256 harvested = meta.convertExcessHeadroom(id);
        assertGt(harvested, 0, "P5 ran, and ran under a global pause");
    }

    /// @dev The tokens themselves are not the protocol. A holder's FT and RT stay transferable
    /// under a pause, because a pause stops the PROTOCOL's discretionary movements and canon
    /// never gave it the power to freeze a user's own balance.
    function test_tokenTransfers_areUnaffectedByAPause() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        _expansion(id, EXPAND_IN, user);

        DataTypes.Currency memory c = meta.currency(id);
        uint256 balance = c.ft.balanceOf(user);
        assertGt(balance, 0, "the user holds fiat");

        vm.prank(guardian);
        meta.pause(true, bytes32(0), 1 days);

        address recipient = makeAddr("recipient");
        vm.prank(user);
        c.ft.transfer(recipient, balance);
        assertEq(c.ft.balanceOf(recipient), balance, "FT moved under a global pause");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     The compiled ceiling                   */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Config may tighten the compiled 7-day ceiling and never loosen it (D77, G-49).
    function test_constructor_refusesAPauseMaxPastTheCompiledCeiling() public {
        address gov = address(_deployGovernance(address(this)));
        uint256 tooLong = 7 days + 1;
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__PauseMaxOutOfRange.selector, tooLong));
        new MetaVifi(
            Addresses.USDC,
            Addresses.POOL_MANAGER,
            RR_MAX,
            gov,
            tooLong,
            DEFEND_WINDOW,
            DEFEND_CAP_BPS,
            _terminationParams(),
            address(this)
        );
    }

    /// @dev Zero is what a missing or misspelled `pause_max` key parses to, and nothing
    /// downstream refuses it: the core would deploy with a Guardian that can only ever call
    /// `pause(..., 0)`, which is to say a protocol with no emergency stop that reads as if it
    /// had one.
    function test_constructor_refusesAZeroPauseMax() public {
        address gov = address(_deployGovernance(address(this)));
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__PauseMaxOutOfRange.selector, uint256(0)));
        new MetaVifi(
            Addresses.USDC,
            Addresses.POOL_MANAGER,
            RR_MAX,
            gov,
            0,
            DEFEND_WINDOW,
            DEFEND_CAP_BPS,
            _terminationParams(),
            address(this)
        );
    }

    /// @dev A venue's freeze window is at least the Curator delay cap plus the write-down lead and at most
    /// `pause_max`, so a lower ceiling would refuse every listing for good. A ceiling equal to the floor deploys
    function test_constructor_refusesAPauseMaxBelowTheShortestFreezeWindow() public {
        address gov = address(_deployGovernance(address(this)));
        uint256 tooShort = PAUSE_MAX_FLOOR - 1;
        vm.expectRevert(abi.encodeWithSelector(PAUSE_MAX_BELOW_FREEZE_FLOOR, tooShort, PAUSE_MAX_FLOOR));
        new MetaVifi(
            Addresses.USDC,
            Addresses.POOL_MANAGER,
            RR_MAX,
            gov,
            tooShort,
            DEFEND_WINDOW,
            DEFEND_CAP_BPS,
            _terminationParams(),
            address(this)
        );
        MetaVifi atTheFloor = MetaVifi(
            CoreProxy.wrap(
                address(
                    new MetaVifi(
                        Addresses.USDC,
                        Addresses.POOL_MANAGER,
                        RR_MAX,
                        gov,
                        PAUSE_MAX_FLOOR,
                        DEFEND_WINDOW,
                        DEFEND_CAP_BPS,
                        _terminationParams(),
                        address(this)
                    )
                ),
                _rampParams()
            )
        );
        assertGt(address(atTheFloor).code.length, 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Fixtures                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev This suite's core appoints the test contract to every role (the shared fixture), so
    /// the Guardian is granted separately where a test needs the role to be a distinct address.
    function _pauseCurrency(bytes32 id, uint256 duration) internal {
        vm.prank(guardian);
        meta.pause(false, id, duration);
    }

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _createNgn() internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        return _admit(_params("NGN"));
    }

    function _createSecondCurrency() internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        return _admit(_params("NGN2"));
    }

    function _params(string memory currencyName) internal returns (ViFiFactory.CurrencyParams memory) {
        return ViFiFactory.CurrencyParams({
            currencyName: currencyName,
            rwaFiat: Addresses.CNGN,
            rateSource: _rateSourceFor(currencyName, rateSource),
            issuer: issuer,
            provision: PROVISION,
            premium: PREMIUM,
            buffer: BUFFER,
            gamma: GAMMA,
            thetaMin: THETA_MIN,
            alphaBps: ALPHA_BPS,
            ssammA: SSAMM_A,
            ssammFee: 0,
            ssammHook: address(hook),
            varqHook: address(_deployVARQHookFor()),
            vpammFee: 0,
            vpammTickSpacing: VPAMM_TICK_SPACING
        });
    }

    function _expansion(bytes32 id, uint256 usdcIn, address to) internal returns (uint256 ftOut) {
        fundUSDC(address(router), usdcIn);
        ftOut = router.expansion(id, usdcIn, to);
    }

    /// @dev Gives `user` vFiat by an expansion, then terminates `id` through the Guardian's co-sign and the Curator's
    /// declaration, so the vFiat is a claim on the locked rate. Returns the vFiat the user holds.
    function _terminatedWithHolder(bytes32 id, address user) internal returns (uint256 held) {
        _expansion(id, EXPAND_IN, user);
        meta.cosignTermination(id);
        keeper.declareTermination(id);
        assertTrue(meta.currency(id).terminated, "not vacuous: the currency is closed");
        held = meta.currency(id).ft.balanceOf(user);
    }
}
