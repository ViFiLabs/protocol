// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {LambdaFixture} from "./Lambda.t.sol";

import {Addresses} from "script/helpers/Addresses.sol";

import {USDC_TO_WAD} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";
import {MetaVifiHarness} from "test/MetaVifiHarness.sol";

using CoreStateLib for MetaVifi;
using CoreStateLib for MetaVifiHarness;

/// @notice The Allocator's defend cap as a bounded acceptance (Cyfrin #15). The cap is a rate limit on the one
/// door, `deployHubToHeadroom`: it is a share of the four-term escrow, which includes the hub, so a push raises
/// it, and it does not charge the other ways headroom is built. The vent at `rrMax` is the bound on what lasts
/// @dev The routes asserted below: a push raises the base; `addDepth` below par books headroom the cap does not
/// charge; an expansion bracket raises the base at its fees; a depth round trip at par moves nothing. The fuzz
/// runs them in sequence at a funding rate below, at and above par, and checks that the headroom left above
/// `rrMax` times the redemption supply after the vent is zero and that no spend moves `navL()`
contract HeadroomDefendCapTest is LambdaFixture {
    uint256 internal constant WHOLE_BPS = 10_000;

    /// @dev The launch fee, WAD: 20 bps. The bracket tests need a fee above zero to have a cost
    uint256 internal constant LAUNCH_GAMMA = 0.002e18;

    /// @dev The depth size the tests use, USDC 6 dp: the size the funding-rule suite runs below the depth NAV cap
    uint256 internal constant DEPTH_SIZE = 500e6;

    /// @dev The smallest depth call the fuzz makes, USDC 6 dp
    uint256 internal constant MIN_DEPTH = 1e6;

    /// @dev The float the tests push to the hub, USDC 6 dp
    uint256 internal constant PUSH = 20_000e6;

    /// @dev The expansion input of the bracket, USDC 6 dp: the bracket test uses the largest, the fuzz draws from
    /// the range
    uint256 internal constant BRACKET_MIN = 1_000e6;
    uint256 internal constant BRACKET = 20_000e6;

    /// @dev Rates the fuzz draws for the oracle, WAD: a weaker currency (funding rate below one) from a 5% step to
    /// the suite's devalued rate, and a stronger one (above one) from the suite's strengthened rate to a 5% step
    uint256 internal constant BELOW_PAR_MIN_RATE = 1_050e18;
    uint256 internal constant ABOVE_PAR_MAX_RATE = 950e18;

    /// @dev Raw USDC units a depth round trip at par may drift. A run with no tolerance measured a drift of 1 in
    /// the hub
    uint256 internal constant ROUND_TRIP_ROUNDING = 2;

    address internal allocator;

    /// @dev One currency's books at a moment
    struct Books {
        uint256 eU; // sU + qU + bU + hU
        uint256 sU;
        uint256 hU;
        uint256 sR; // redemption supply, USDC 6 dp
        uint256 navL;
        uint256 spent; // the Allocator's spend in the current window
    }

    function setUp() public override {
        super.setUp();
        allocator = makeAddr("defendAllocator");
        governance.grantRole(governance.ALLOCATOR_ROLE(), allocator, 0);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Fixture                           */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _admitAt(uint256 gamma) internal returns (bytes32 id) {
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        ViFiFactory.CurrencyParams memory p = _params(gamma);
        p.varqHook = address(_deployVARQHookFor());
        id = _admit(p);
    }

    /// @dev Filled field by field, so the struct builds without via-IR
    function _params(uint256 gamma) internal view returns (ViFiFactory.CurrencyParams memory p) {
        p.currencyName = "CTL";
        p.rwaFiat = Addresses.CNGN;
        p.rateSource = address(src);
        p.issuer = issuer;
        p.provision = PROVISION;
        p.premium = PREMIUM;
        p.buffer = BUFFER;
        p.gamma = gamma;
        p.thetaMin = THETA_MIN;
        p.alphaBps = ALPHA_BPS;
        p.ssammA = SSAMM_A;
        p.ssammFee = SSAMM_FEE;
        p.ssammHook = address(hook);
        p.vpammFee = VPAMM_FEE;
        p.vpammTickSpacing = VPAMM_TICK_SPACING;
    }

    /// @dev A currency whose headroom sits at the cap: genesis opens above it, and the first vent takes the
    /// excess. The vent reverts when there is none, so a currency that opened at the cap fails here
    function _atCap(uint256 gamma) internal returns (bytes32 id) {
        id = _admitAt(gamma);
        meta.convertExcessHeadroom(id);
    }

    function _books(bytes32 id) internal view returns (Books memory b) {
        DataTypes.Currency memory c = meta.currency(id);
        b = Books({
            eU: c.sU + c.qU + c.bU + c.hU,
            sU: c.sU,
            hU: c.hU,
            sR: c.rt.totalSupply() / USDC_TO_WAD,
            navL: meta.navL(),
            spent: meta.defendSpentOf(id)
        });
    }

    /// @dev The Allocator's cap now, USDC 6 dp: its share of the four-term escrow, hub included
    function _cap(bytes32 id) internal view returns (uint256) {
        return _books(id).eU * DEFEND_CAP_BPS / WHOLE_BPS;
    }

    /// @dev The redemption supply the vent keeps `rrMax` times, rounded up as the vent rounds
    function _retained(uint256 sR) internal pure returns (uint256) {
        return Math.mulDiv(RR_MAX, sR, 1e18, Math.Rounding.Ceil);
    }

    function _push(bytes32 id, uint256 amount) internal {
        vm.prank(allocator);
        meta.pushToHub(id, amount);
    }

    function _spend(bytes32 id, uint256 amount) internal {
        vm.prank(allocator);
        meta.deployHubToHeadroom(id, amount);
    }

    function _depth(bytes32 id, uint256 amount) internal returns (uint256 rPooled) {
        vm.prank(allocator);
        (rPooled,) = keeper.addDepth(id, amount, 1, type(uint160).max);
    }

    /// @dev The headroom `S_U - S_R`, USDC 6 dp
    function _headroom(Books memory b) internal pure returns (uint256) {
        return b.sU - b.sR;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                  The door: a rate limit on one path         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The cap's base includes the hub, so a push raises what the Allocator may move in one window. A
    /// spend one unit over the cap before the push reverts, and the cap after it admits more than the cap before.
    /// The vent then returns every dollar the Allocator moved, and `navL()` does not move at the spend
    function test_defendCap_aPushRaisesTheBaseAndTheVentReturnsTheSpend() public {
        bytes32 id = _atCap(0);
        _push(id, PUSH / 2);
        uint256 capBefore = _cap(id);

        vm.prank(allocator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DefendCapExceeded.selector, capBefore + 1, 0, capBefore));
        meta.deployHubToHeadroom(id, capBefore + 1);

        _push(id, PUSH);
        uint256 capAfter = _cap(id);
        assertEq(capAfter - capBefore, PUSH * DEFEND_CAP_BPS / WHOLE_BPS, "the push raised the cap by its share");
        assertGt(capAfter, capBefore, "the Allocator may now move more than before the push");

        Books memory before = _books(id);
        _spend(id, capAfter);
        Books memory spentBooks = _books(id);
        assertEq(spentBooks.spent, capAfter, "the spend is charged in full");
        assertEq(spentBooks.navL, before.navL, "navL() does not move because of the spend");
        assertEq(spentBooks.eU, before.eU, "and the spend leaves the escrow total as it was");
        assertEq(_headroom(spentBooks), _headroom(before) + capAfter, "the headroom grew by the spend");

        vm.prank(allocator);
        vm.expectPartialRevert(Errors.Core__DefendCapExceeded.selector);
        meta.deployHubToHeadroom(id, 1);

        uint256 vented = meta.convertExcessHeadroom(id);
        assertEq(vented, capAfter, "the vent returned every dollar the Allocator moved");
        assertLe(_books(id).sU, _retained(_books(id).sR), "no headroom stands above the cap");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     The routes the cap misses               */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev One `addDepth` of `DEPTH_SIZE` at the oracle rate `rate`, and the books around it
    function _depthAt(uint256 rate) internal returns (Books memory before, Books memory afterDepth, uint256 lam) {
        bytes32 id = _atCap(0);
        _push(id, PUSH);
        src.setRate(rate);
        lam = lens.lambda(id);
        before = _books(id);
        _depth(id, DEPTH_SIZE);
        afterDepth = _books(id);
    }

    /// @notice `addDepth` at a funding rate below one books headroom of `amount * (1 - lambda)`. No defend budget
    /// is charged, the cap does not move, and the escrow total is as it was
    function test_defendCap_addDepthBelowParBooksHeadroomTheCapDoesNotCharge() public {
        (Books memory before, Books memory afterDepth, uint256 lam) = _depthAt(DEVALUED_RATE);

        assertEq(lam, 0.5e18, "the funding rate is below one");
        uint256 predicted = DEPTH_SIZE - Math.mulDiv(DEPTH_SIZE, lam, 1e18);
        assertApproxEqAbs(_headroom(afterDepth) - _headroom(before), predicted, 1, "the headroom grew by amount(1-lam)");
        assertEq(afterDepth.spent, before.spent, "no defend budget was charged");
        assertEq(afterDepth.eU, before.eU, "the escrow total, which is the cap's base, did not move");
        assertEq(afterDepth.hU, before.hU - DEPTH_SIZE, "the hub paid for the depth");
    }

    /// @notice At a funding rate of one the same call books no headroom
    function test_defendCap_addDepthAtParBooksNoHeadroom() public {
        (Books memory before, Books memory afterDepth, uint256 lam) = _depthAt(INIT_RATE);

        assertEq(lam, 1e18, "the funding rate is one");
        assertEq(_headroom(afterDepth), _headroom(before), "no headroom was booked");
        assertEq(afterDepth.spent, before.spent, "and no budget was charged");
    }

    /// @notice Above one the call spends headroom, so it is no route to build any
    function test_defendCap_addDepthAboveParSpendsHeadroom() public {
        (Books memory before, Books memory afterDepth, uint256 lam) = _depthAt(STRENGTHENED_RATE);

        assertGt(lam, 1e18, "the funding rate is above one");
        assertLt(_headroom(afterDepth), _headroom(before), "the call spent headroom");
        assertEq(afterDepth.spent, before.spent, "and charged no budget");
    }

    /// @notice An expansion raises the cap's base by what it takes in. A holder that is also the Allocator can
    /// spend against that base and then contract. The bracket costs it the fees, which stay in the escrow, and the
    /// vent returns what was built
    function test_defendCap_anExpansionBracketRaisesTheBaseAtItsFees() public {
        bytes32 id = _atCap(LAUNCH_GAMMA);
        _push(id, PUSH);
        uint256 capBefore = _cap(id);
        uint256 x = BRACKET;
        Books memory start = _books(id);
        fundUSDC(address(router), x);

        router.expansion(id, x, address(router));
        uint256 capWith = _cap(id);
        assertApproxEqAbs(capWith - capBefore, x * DEFEND_CAP_BPS / WHOLE_BPS, 1, "the input raised the base");

        vm.prank(allocator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DefendCapExceeded.selector, capWith + 1, 0, capWith));
        meta.deployHubToHeadroom(id, capWith + 1);
        _spend(id, capWith);
        assertGt(capWith, capBefore, "the Allocator moved more than the cap before the expansion");

        uint256 held = meta.currency(id).ft.balanceOf(address(router));
        router.contraction(id, held, address(router));

        uint256 cost = x - IERC20(Addresses.USDC).balanceOf(address(router));
        assertGe(
            cost, Math.mulDiv(x, LAUNCH_GAMMA, 1e18, Math.Rounding.Ceil), "the bracket cost at least the entry fee"
        );
        Books memory end = _books(id);
        assertEq(end.eU - start.eU, cost, "the escrow gained what the bracket cost and nothing else");

        meta.convertExcessHeadroom(id);
        assertLe(_books(id).sU, _retained(_books(id).sR), "the vent leaves no headroom above the cap");
    }

    /// @notice A depth round trip at a funding rate of one returns the hub to where it stood, to rounding. It
    /// charges no defend budget and costs nothing
    function test_defendCap_aDepthRoundTripAtParCostsNothing() public {
        bytes32 id = _atCap(0);
        _push(id, PUSH);
        Books memory start = _books(id);

        uint256 rPooled = _depth(id, DEPTH_SIZE);
        vm.warp(block.timestamp + 7 days);
        vm.prank(allocator);
        keeper.removeDepth(id, rPooled);

        Books memory end = _books(id);
        assertEq(end.spent, start.spent, "the round trip charged no budget");
        assertApproxEqAbs(end.hU, start.hU, ROUND_TRIP_ROUNDING, "the hub is back where it was");
        assertApproxEqAbs(end.eU, start.eU, ROUND_TRIP_ROUNDING, "and so is the escrow total");
        assertApproxEqAbs(_headroom(end), _headroom(start), ROUND_TRIP_ROUNDING, "and the headroom");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                The bound: the vent at rrMax                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The oracle rate a seed picks: a third of the draws at par, the rest below and above a funding rate of one
    function _rateFor(uint256 seed) internal pure returns (uint256) {
        uint256 region = seed % 3;
        uint256 magnitude = seed / 3;
        if (region == 1) return bound(magnitude, BELOW_PAR_MIN_RATE, DEVALUED_RATE);
        if (region == 2) return bound(magnitude, STRENGTHENED_RATE, ABOVE_PAR_MAX_RATE);
        return INIT_RATE;
    }

    function _fuzzPush(bytes32 id, uint256 seed) internal {
        uint256 amount = bound(seed, 0, meta.deployableFloat());
        if (amount == 0) return;
        Books memory before = _books(id);

        _push(id, amount);

        Books memory afterPush = _books(id);
        assertEq(afterPush.hU, before.hU + amount, "the hub took the push");
        assertEq(afterPush.eU, before.eU + amount, "the push raised the cap's base by what it moved");
    }

    function _fuzzDepth(bytes32 id, uint256 seed) internal {
        uint256 lam = lens.lambda(id);
        Books memory before = _books(id);

        _depth(id, bound(seed, MIN_DEPTH, DEPTH_SIZE));

        Books memory afterDepth = _books(id);
        assertEq(afterDepth.spent, before.spent, "depth charged no defend budget");
        assertEq(afterDepth.eU, before.eU, "and left the cap's base as it was");
        if (lam < 1e18) assertGe(_headroom(afterDepth), _headroom(before), "below par it books headroom");
        else if (lam == 1e18) assertEq(_headroom(afterDepth), _headroom(before), "at par it books none");
        else assertLe(_headroom(afterDepth), _headroom(before), "above par it spends some");
    }

    /// @dev The Allocator's spend through the one door: past the cap it reverts, inside it the spend is charged
    /// and moves neither `navL()` nor the escrow total, and one unit over the remainder reverts
    function _fuzzSpend(bytes32 id, uint256 seed) internal {
        Books memory before = _books(id);
        uint256 cap = _cap(id);
        uint256 amount = bound(seed, 1, before.hU);
        if (amount > cap) {
            _spendRefused(id, amount, before.spent, cap);
            amount = cap;
        }

        _spend(id, amount);

        Books memory afterSpend = _books(id);
        _assertSpend(before, afterSpend, amount, cap);
        uint256 over = cap - afterSpend.spent + 1;
        if (over <= afterSpend.hU) _spendRefused(id, over, afterSpend.spent, cap);
    }

    function _spendRefused(bytes32 id, uint256 amount, uint256 spent, uint256 cap) internal {
        vm.prank(allocator);
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__DefendCapExceeded.selector, amount, spent, cap));
        meta.deployHubToHeadroom(id, amount);
    }

    function _assertSpend(Books memory before, Books memory afterSpend, uint256 amount, uint256 cap) internal pure {
        assertEq(afterSpend.spent, before.spent + amount, "the spend is charged in full");
        assertLe(afterSpend.spent, cap, "and the window's total stays inside the cap");
        assertEq(afterSpend.navL, before.navL, "navL() does not move because of the spend");
        assertEq(afterSpend.eU, before.eU, "nor does the escrow total");
        assertEq(_headroom(afterSpend), _headroom(before) + amount, "the headroom grew by the spend");
    }

    /// @dev An expansion raises the base by its input, the Allocator spends against the raised cap, and the
    /// holder contracts everything it received. The escrow total ends where the bracket's net USDC put it
    function _fuzzBracket(bytes32 id, uint256 seed) internal {
        uint256 x = bound(seed, BRACKET_MIN, BRACKET);
        fundUSDC(address(router), x);
        uint256 eUBefore = _books(id).eU;

        router.expansion(id, x, address(router));

        assertEq(_books(id).eU, eUBefore + x, "the input raised the cap's base");
        _spendAgainstTheRaisedCap(id);
        router.contraction(id, meta.currency(id).ft.balanceOf(address(router)), address(router));

        uint256 netDollars = IERC20(Addresses.USDC).balanceOf(address(router));
        assertEq(_books(id).eU + netDollars, eUBefore + x, "the escrow total ends where the net dollars put it");
    }

    /// @dev The Allocator spends the rest of the cap, which the expansion raised
    function _spendAgainstTheRaisedCap(bytes32 id) internal {
        Books memory b = _books(id);
        uint256 room = Math.min(_cap(id) - b.spent, b.hU);
        if (room > 0) _spend(id, room);
        assertLe(meta.defendSpentOf(id), _cap(id), "the spend against the raised base is inside the raised cap");
    }

    function _fuzzPull(bytes32 id, uint256 seed) internal {
        Books memory before = _books(id);
        uint256 amount = bound(seed, 0, before.hU);
        if (amount == 0) return;

        vm.prank(allocator);
        meta.pullFromHub(id, amount);

        Books memory afterPull = _books(id);
        assertEq(afterPull.hU, before.hU - amount, "the hub gave the pull back");
        assertEq(afterPull.eU, before.eU - amount, "and the cap's base fell by it");
    }

    /// @dev Whatever the sequence built, the vent leaves the headroom at `rrMax` times the supply at most, moves
    /// no value, and has nothing left to move
    function _fuzzVent(bytes32 id) internal {
        Books memory before = _books(id);
        if (before.sU > _retained(before.sR)) _ventAndCheck(id, before);
        else _ventRefused(id);
        assertLe(_books(id).sU, _retained(before.sR), "the headroom above rrMax times the supply is zero");
        _ventRefused(id);
    }

    function _ventAndCheck(bytes32 id, Books memory before) internal {
        uint256 retained = _retained(before.sR);
        uint256 e = meta.convertExcessHeadroom(id);
        Books memory afterVent = _books(id);
        assertEq(e, before.sU - retained, "the vent moved the whole excess");
        assertEq(afterVent.sU, retained, "and left the escrow at rrMax times the supply");
        assertEq(afterVent.eU, before.eU, "no value moved");
        assertEq(afterVent.navL, before.navL, "and navL() did not move");
    }

    function _ventRefused(bytes32 id) internal {
        vm.expectPartialRevert(Errors.Core__HeadroomWithinCap.selector);
        meta.convertExcessHeadroom(id);
    }

    /// @notice After any mix of push, depth, spend, expansion bracket and pull, at a funding rate below, at or above
    /// one, the Allocator's total through `deployHubToHeadroom` stays inside the cap, no spend moves `navL()`, and
    /// the vent leaves no headroom above `rrMax` times the redemption supply
    /// @dev Each run admits a currency on the fork, so the runs are capped
    /// @dev Unoptimized, 64 runs took 4.79 seconds, so the default profile is capped at 32.
    /// forge-config: default.fuzz.runs = 32
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 64
    /// forge-config: nightly.fuzz.runs = 256
    function test_fuzz_defendCap_theVentBoundsWhatEveryRouteBuilds(
        uint256 rateSeed,
        uint256 pushSeed,
        uint256 depthSeed,
        uint256 spendSeed,
        uint256 bracketSeed,
        uint256 pullSeed
    ) public {
        bytes32 id = _atCap(LAUNCH_GAMMA);
        src.setRate(_rateFor(rateSeed));

        _fuzzPush(id, pushSeed);
        _fuzzDepth(id, depthSeed);
        _fuzzSpend(id, spendSeed);
        _fuzzBracket(id, bracketSeed);
        _fuzzPull(id, pullSeed);
        _fuzzVent(id);
    }
}
