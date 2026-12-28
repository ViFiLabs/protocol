// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {Test} from "@forge-std/Test.sol";
import {console} from "@forge-std/console.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {ForkFixture} from "test/ForkFixture.sol";
import {SsammSwapper} from "test/SsammSwapper.sol";
import {EdgeFiat} from "test/EdgeFiat.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiKeeper} from "src/VifiKeeper.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {ssAMMMath} from "src/math/ssAMMMath.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice Drives one currency's ssAMM and theta clock through swaps, deposits, withdrawals, floor changes, time and
/// the rule door, in any order, and keeps the time theta spent under the floor. A close may only fall due after a
/// full grace window of that time, whatever the mix
/// @dev Every handler call is sized from the pool's own reserves and gated on its preconditions, so none reverts:
/// swaps are at most 5% of the in-reserve and turn back toward parity once the legs are 3 to 1 apart, a withdrawal
/// is skipped when it would leave the book under 0.1% of genesis, and an actor asks to withdraw only with no request
/// pending. An inner call that reverts is counted and the invariants require the count to stay zero
contract ThetaHandler is Test {
    using SafeERC20 for IERC20;

    uint256 internal constant MIN_THETA_AFTER = 1e15; // 0.1% of genesis
    uint256 internal constant MAX_SWAP_BPS = 500;
    uint256 internal constant MAX_WARP = 4 days;
    /// @dev An edge swap leaves at most 10^-7 of the out leg
    uint256 internal constant MAX_LEFT_DECADES = 7;
    uint256 internal constant MAX_EDGE_INPUT_MULTIPLE = 300;
    /// @dev What the swapper is funded with for an exact-output swap, as a multiple of the larger leg
    uint256 internal constant EDGE_FUNDING_MULTIPLE = 10_000;
    /// @dev The larger leg, WAD, above which the campaign stops its edge swaps: 10^12 tokens
    uint256 internal constant EDGE_MAX_LEG_WAD = 1e30;
    /// @dev 4 * N * N for the two-token curve: with the amplification, the divisor of the first Newton step of the
    /// solve for the other reserve, which is about D squared over this much times the known reserve
    uint256 internal constant Y_STEP_FACTOR = 16;
    /// @dev The seed fields that make an exact-output edge swap leave 9 parts in 10^7 of the out leg
    uint256 internal constant EDGE_SEED_MANTISSA = 9;
    uint256 internal constant EDGE_SEED_DECADES = 7;

    MetaVifi internal immutable meta;
    VifiKeeper internal immutable keeper;
    ssAMMHook internal immutable hook;
    SsammSwapper internal immutable swapper;
    bytes32 internal immutable id;
    address[2] internal actors;
    uint256 internal immutable grace;
    uint256 internal immutable floorMin;
    uint256 internal immutable floorMax;
    bool internal immutable ftIs0;

    uint256 public genesis0;
    /// @dev Seconds theta has spent under the floor, counted between calls: it and the floor change only inside a call
    uint256 public secondsBelow;
    uint256 internal lastTs;
    bool internal lastBelow;

    bool public nonSwapOp;
    bool public closedEarly;
    uint256 public reverts;
    /// @dev Swaps the hook refused with ssAMMMath__DidNotConverge, which is its answer to a swap that would leave a state its
    /// invariant cannot be solved on. Counted apart from reverts, and any other failure is a revert
    uint256 public refusals;
    /// @dev Accepted swaps after which theta read zero
    uint256 public zeroReads;
    uint256 public swaps;
    uint256 public edgeSwaps;
    uint256 public deposits;
    uint256 public withdrawals;
    uint256 public floorChanges;
    uint256 public closes;
    uint256 public breaches;

    constructor(
        MetaVifi meta_,
        VifiKeeper keeper_,
        bytes32 id_,
        address[2] memory actors_,
        uint256 grace_,
        uint256 floorMin_,
        uint256 floorMax_
    ) {
        meta = meta_;
        keeper = keeper_;
        id = id_;
        actors = actors_;
        grace = grace_;
        floorMin = floorMin_;
        floorMax = floorMax_;
        DataTypes.Currency memory c = meta_.currency(id_);
        hook = ssAMMHook(address(c.ssammKey.hooks));
        ftIs0 = V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft);
        swapper = new SsammSwapper(meta_);
        genesis0 = meta_.genesisDOf(id_);
        lastTs = vm.getBlockTimestamp();
    }

    /*  the calls the campaign draws  */

    function swap(uint256 seed) public {
        if (_done()) return;
        _tick();
        (uint256 ftWad, uint256 fiatWad) = _legsWad();
        bool rwaIn;
        if (fiatWad * 3 < ftWad) rwaIn = true;
        else if (ftWad * 3 < fiatWad) rwaIn = false;
        else rwaIn = seed % 2 == 0;
        (uint256 r0, uint256 r1) = hook.reserves();
        uint256 inReserve = rwaIn ? (ftIs0 ? r1 : r0) : (ftIs0 ? r0 : r1);
        uint256 amountIn = inReserve * bound(seed >> 8, 1, MAX_SWAP_BPS) / 10_000;
        if (amountIn != 0 && _inCurveDomain(rwaIn, false, amountIn)) {
            DataTypes.Currency memory c = meta.currency(id);
            if (rwaIn) deal(c.rwaFiat, address(swapper), amountIn, true);
            else deal(address(c.ft), address(swapper), amountIn);
            try swapper.swap(id, rwaIn, amountIn) {
                swaps++;
                _checkSwapLanded();
            } catch (bytes memory err) {
                _countFailedSwap(err);
            }
        }
        _mark();
    }

    /// @dev A swap sized to the edge of what the solver can settle, in either leg and either kind: an exact-output
    /// swap that leaves between a ten-millionth and nine tenths of the out leg, or an exact-input swap of one to
    /// three hundred times the in leg. The hook refuses the ones that would leave a state theta cannot solve, and
    /// that refusal is counted apart from a revert
    function edgeSwap(uint256 seed) public {
        if (_done()) return;
        _tick();
        bool rwaIn = seed % 2 == 0;
        bool exactOut = (seed >> 1) % 2 == 0;
        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 rwaLeg, uint256 ftLeg) = ftIs0 ? (r1, r0) : (r0, r1);
        (uint256 rIn, uint256 rOut) = rwaIn ? (rwaLeg, ftLeg) : (ftLeg, rwaLeg);
        uint256 amount;
        if (exactOut) {
            uint256 left =
                rOut * bound((seed >> 8) & 0xff, 1, 9) / 10 ** bound((seed >> 16) & 0xff, 1, MAX_LEFT_DECADES);
            amount = rOut - (left == 0 ? 1 : left);
        } else {
            amount = rIn * bound((seed >> 8) & 0xffff, 1, MAX_EDGE_INPUT_MULTIPLE);
        }
        _edge(rwaIn, exactOut, amount);
        _mark();
    }

    function deposit(uint256 seed) public {
        if (_done() || meta.theta(id) < MIN_THETA_AFTER) return;
        _tick();
        address actor = actors[seed % 2];
        uint256 bps = bound(seed >> 8, 100, 10_000);
        (uint256 r0, uint256 r1) = hook.reserves();
        uint256 ftAmount = (ftIs0 ? r0 : r1) * bps / 10_000;
        uint256 fiatAmount = (ftIs0 ? r1 : r0) * bps / 10_000;
        DataTypes.Currency memory c = meta.currency(id);
        deal(address(c.ft), actor, ftAmount);
        deal(c.rwaFiat, actor, fiatAmount, true);
        vm.startPrank(actor);
        IERC20(address(c.ft)).approve(address(keeper), ftAmount);
        IERC20(c.rwaFiat).approve(address(keeper), fiatAmount);
        try keeper.addLiquidity(id, ftAmount, fiatAmount, 0) {
            deposits++;
            nonSwapOp = true;
        } catch {
            reverts++;
        }
        vm.stopPrank();
        _mark();
    }

    function request(uint256 seed) public {
        if (_done()) return;
        _tick();
        address actor = actors[seed % 2];
        uint256 active = hook.shares(actor);
        if (active != 0 && hook.pendingShares(actor) == 0) {
            uint256 shares = active * bound(seed >> 8, 1_000, 9_500) / 10_000;
            uint256 supply = hook.totalShares() + hook.totalPending();
            // The book left after the withdrawal pays out stays over 0.1% of genesis.
            if (meta.theta(id) * (supply - shares) / supply >= MIN_THETA_AFTER && shares != 0) {
                vm.prank(actor);
                try keeper.requestRemoveLiquidity(id, shares) {}
                catch {
                    reverts++;
                }
            }
        }
        _mark();
    }

    function withdraw(uint256 seed) public {
        if (_done()) return;
        _tick();
        address actor = actors[seed % 2];
        uint256 pending = hook.pendingShares(actor);
        if (pending != 0 && vm.getBlockTimestamp() >= hook.unlockAt(actor)) {
            uint256 supply = hook.totalShares() + hook.totalPending();
            if (meta.theta(id) * (supply - pending) / supply >= MIN_THETA_AFTER) {
                vm.prank(actor);
                try keeper.removeLiquidity(id, 0, 0) {
                    withdrawals++;
                    nonSwapOp = true;
                } catch {
                    reverts++;
                }
            }
        }
        _mark();
    }

    /// @dev A whole dip in one call: an actor asks to withdraw 90% to 95% of its book, waits out the cooldown and takes
    /// it, which is what takes theta under the floor often enough for a close to fall due inside a campaign
    function dip(uint256 seed) public {
        if (_done()) return;
        address actor = actors[seed % 2];
        if (hook.pendingShares(actor) != 0 || hook.shares(actor) == 0) return;
        _tick();
        uint256 shares = hook.shares(actor) * bound(seed >> 8, 9_000, 9_500) / 10_000;
        uint256 supply = hook.totalShares() + hook.totalPending();
        if (shares == 0 || meta.theta(id) * (supply - shares) / supply < MIN_THETA_AFTER) {
            _mark();
            return;
        }
        vm.prank(actor);
        try keeper.requestRemoveLiquidity(id, shares) {
            _warpTo(hook.unlockAt(actor));
            withdraw(seed);
        } catch {
            reverts++;
            _mark();
        }
    }

    function setFloor(uint256 seed) public {
        if (_done()) return;
        _tick();
        try meta.setThetaMin(id, bound(seed, floorMin, floorMax)) {
            floorChanges++;
            nonSwapOp = true;
        } catch {
            reverts++;
        }
        _mark();
    }

    function warp(uint256 dt) public {
        if (_done()) return;
        _tick();
        vm.warp(vm.getBlockTimestamp() + bound(dt, 1, MAX_WARP));
        vm.roll(vm.getBlockNumber() + 1);
        _tick();
    }

    /// @dev The rule door. A close it makes is checked against the time theta has spent under the floor
    function door() public {
        if (_done()) return;
        _tick();
        try keeper.enforceTermination(id) returns (DataTypes.ThetaOutcome outcome, uint256) {
            if (outcome == DataTypes.ThetaOutcome.Closed) {
                closes++;
                if (secondsBelow < grace) closedEarly = true;
            }
        } catch {
            reverts++;
        }
        _mark();
    }

    /*  a scripted opening, so the campaign never runs without each move  */

    /// @dev One swap each way, a deposit, a withdrawal that takes theta under the floor, the floor raised and
    /// then lowered over it, and the door
    function prelude() external {
        swap(0);
        swap(1);
        deposit(1_000 << 8);
        request(9_500 << 8);
        warp(1 days);
        withdraw(0);
        setFloor(floorMax);
        warp(1 days);
        door();
        setFloor(floorMin);
        warp(1 days);
        door();
    }

    /// @dev Swaps and time only, for the campaign that holds the pool to them
    function preludeSwapsOnly() external {
        swap(0);
        swap(1);
        warp(1 days);
        door();
    }

    /// @dev The edge, scripted. On the fresh seed `refused` is an exact-output swap the hook prices and whose stored
    /// state theta cannot solve, so it is refused, and `landed` is a deeper one that settles. Then one swap of each
    /// shape sized near the edge, whatever the pool answers, and a balancing swap
    function preludeEdge(bool rwaIn, uint256 refused, uint256 landed) external {
        _edge(rwaIn, true, refused);
        _edge(rwaIn, true, landed);
        for (uint256 shape = 0; shape < 4; shape++) {
            edgeSwap(shape | (EDGE_SEED_MANTISSA << 8) | (EDGE_SEED_DECADES << 16));
        }
        swap(0);
        warp(1 days);
        door();
    }

    /// @dev A close, driven to its end: the Issuer's withdrawal takes theta under the floor, a full grace window
    /// passes, and the door closes the currency
    function scriptedClose() external {
        request(0 | (9_500 << 8));
        warp(1 days);
        _warpTo(hook.unlockAt(actors[0]));
        withdraw(0);
        _warpTo(vm.getBlockTimestamp() + grace);
        door();
        door();
    }

    /*  the reading the invariants check against  */

    function terminated() external view returns (bool) {
        return meta.currency(id).terminated;
    }

    function expectedTheta() external view returns (uint256) {
        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 s0, uint256 s1) = hook.wadScales();
        (bool ok, uint256 d) = ssAMMMath.tryD(r0 * s0, r1 * s1, hook.amplification());
        return ok ? Math.mulDiv(d, 1e18, genesis0) : 0;
    }

    /*  internals  */

    /// @dev One edge swap from the swapper's own balance, counted as landed, refused or reverted. A pool whose
    /// larger leg is over EDGE_MAX_LEG_WAD takes no edge swap, so no reserve nears the width of its storage slot
    function _edge(bool rwaIn, bool exactOut, uint256 amount) internal {
        (uint256 ftWad, uint256 fiatWad) = _legsWad();
        uint256 largestWad = Math.max(ftWad, fiatWad);
        if (largestWad > EDGE_MAX_LEG_WAD || !_inCurveDomain(rwaIn, exactOut, amount)) return;
        DataTypes.Currency memory c = meta.currency(id);
        (uint256 s0, uint256 s1) = hook.wadScales();
        uint256 scaleIn = rwaIn == ftIs0 ? s1 : s0;
        uint256 funding = exactOut ? largestWad * EDGE_FUNDING_MULTIPLE / scaleIn : amount;
        if (rwaIn) deal(c.rwaFiat, address(swapper), funding, true);
        else deal(address(c.ft), address(swapper), funding);
        try swapper.swapExact(id, rwaIn, exactOut, amount) {
            swaps++;
            edgeSwaps++;
            _checkSwapLanded();
        } catch (bytes memory err) {
            _countFailedSwap(err);
        }
    }

    /// @dev False when the curve cannot price the swap at all: the reserve the swap solves the other leg from is so
    /// small against D that the first Newton step of the solve leaves uint128, and the hook answers ssAMMMath__OutOfDomain
    /// before it moves anything. Those swaps are skipped, so the only refusal left to count is ssAMMMath__DidNotConverge
    function _inCurveDomain(bool rwaIn, bool exactOut, uint256 amount) internal view returns (bool) {
        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 s0, uint256 s1) = hook.wadScales();
        (bool ok, uint256 dInvariant) = ssAMMMath.tryD(r0 * s0, r1 * s1, hook.amplification());
        if (!ok) return true;
        (uint256 inWad, uint256 outWad, uint256 inScale, uint256 outScale) =
            rwaIn == ftIs0 ? (r1 * s1, r0 * s0, s1, s0) : (r0 * s0, r1 * s1, s0, s1);
        uint256 knownWad = exactOut ? outWad - amount * outScale : inWad + amount * inScale;
        return knownWad * Y_STEP_FACTOR * hook.amplification() * type(uint128).max >= dInvariant * dInvariant;
    }

    /// @dev After an accepted swap theta reads a positive value: a read of zero is the state the hook must refuse
    function _checkSwapLanded() internal {
        if (meta.theta(id) == 0) zeroReads++;
    }

    function _countFailedSwap(bytes memory err) internal {
        if (keccak256(err) == keccak256(_unsettledRefusal())) {
            refusals++;
        } else {
            reverts++;
        }
    }

    /// @dev v4's wrapping of the hook's ssAMMMath__DidNotConverge, which is what a swap that would leave an unsolvable state meets
    function _unsettledRefusal() internal view returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            address(hook),
            IHooks.beforeSwap.selector,
            abi.encodeWithSelector(Errors.ssAMMMath__DidNotConverge.selector),
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }

    function _done() internal view returns (bool) {
        return meta.currency(id).terminated;
    }

    function _legsWad() internal view returns (uint256 ftWad, uint256 fiatWad) {
        (uint256 r0, uint256 r1) = hook.reserves();
        (uint256 s0, uint256 s1) = hook.wadScales();
        ftWad = ftIs0 ? r0 * s0 : r1 * s1;
        fiatWad = ftIs0 ? r1 * s1 : r0 * s0;
    }

    function _warpTo(uint256 t) internal {
        if (t > vm.getBlockTimestamp()) vm.warp(t);
        vm.roll(vm.getBlockNumber() + 1);
        _tick();
    }

    function _tick() internal {
        uint256 t = vm.getBlockTimestamp();
        if (lastBelow) secondsBelow += t - lastTs;
        lastTs = t;
    }

    function _mark() internal {
        bool below = meta.theta(id) < meta.thetaMinOf(id);
        if (below && !lastBelow) breaches++;
        lastBelow = below;
    }
}

/// @dev The currency, the Issuer's seed and a handler with the Curator's role, shared by the campaigns
abstract contract ThetaCampaignBase is ForkFixture {
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant GAMMA_20BPS = 0.002e18;

    MetaVifi internal meta;
    bytes32 internal id;
    ThetaHandler internal handler;
    address internal guarantorB = makeAddr("campaignGuarantorB");

    function setUp() public virtual override {
        super.setUp();
        hookTau = 1 days;
        meta = _deployGovernedCore(RR_MAX);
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

        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: _rwaFiat(),
                rateSource: _gateFor("NGN"),
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: 0.5e18,
                gamma: GAMMA_20BPS,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(_deployHookFor(SSAMM_A)),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
        handler =
            new ThetaHandler(meta, keeper, id, [issuer, guarantorB], GRACE_WINDOW, THETA_MIN_FLOOR, THETA_MIN_CEILING);
        VifiGovernance gov = governance;
        gov.grantRole(gov.CURATOR_ROLE(), address(handler), 0);
        targetContract(address(handler));
        targetSender(makeAddr("thetaCampaignSender"));
    }

    /// @dev The rwaFiat the currency is admitted against; the real cNGN, which sorts first in the pool
    function _rwaFiat() internal virtual returns (address) {
        return Addresses.CNGN;
    }

    function _select(bytes4[] memory selectors) internal {
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }
}

/// @notice The whole mix: swaps, deposits, withdrawals, floor changes, time and the door
/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract ThetaCampaignTest is ThetaCampaignBase {
    function setUp() public override {
        super.setUp();
        handler.prelude();

        bytes4[] memory selectors = new bytes4[](8);
        selectors[0] = ThetaHandler.swap.selector;
        selectors[1] = ThetaHandler.deposit.selector;
        selectors[2] = ThetaHandler.request.selector;
        selectors[3] = ThetaHandler.withdraw.selector;
        selectors[4] = ThetaHandler.setFloor.selector;
        selectors[5] = ThetaHandler.warp.selector;
        selectors[6] = ThetaHandler.door.selector;
        selectors[7] = ThetaHandler.dip.selector;
        _select(selectors);
    }

    /// @dev The opening script moved the pool by every kind of call, so the campaign never runs without them
    function test_prelude_drivesEveryMove() public view {
        assertGt(handler.swaps(), 1, "swaps in both directions");
        assertGt(handler.deposits(), 0, "a deposit");
        assertGt(handler.withdrawals(), 0, "a withdrawal");
        assertEq(handler.floorChanges(), 2, "a floor raised and put back");
        assertGt(handler.breaches(), 0, "a stretch under the floor");
        assertEq(handler.reverts(), 0, "no handler call reverted");
        assertEq(handler.refusals(), 0, "a swap was refused");
        assertFalse(handler.closedEarly());
    }

    /// @dev A script of fourteen calls drawn from the whole mix: no close falls due before a full grace window of
    /// breach, and no call reverts. The same property as the campaign, over short scripts the fuzzer shrinks
    /// @dev Unoptimized, 1,000 runs took 12.3 seconds, so the default profile is capped at 64.
    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 200
    /// forge-config: ci.fuzz.runs = 400
    function test_fuzz_noCloseIsDueBeforeAGraceWindowUnderAnyMix(uint256 seed) public {
        for (uint256 i = 0; i < 14; i++) {
            uint256 draw = uint256(keccak256(abi.encode(seed, i)));
            uint256 op = draw % 8;
            if (op == 0) handler.swap(draw >> 8);
            else if (op == 1) handler.deposit(draw >> 8);
            else if (op == 2) handler.request(draw >> 8);
            else if (op == 3) handler.withdraw(draw >> 8);
            else if (op == 4) handler.setFloor(draw >> 8);
            else if (op == 5) handler.warp(draw >> 8);
            else if (op == 6) handler.door();
            else handler.dip(draw >> 8);
        }
        assertFalse(handler.closedEarly(), "a close fell due before a grace window under the floor");
        assertEq(handler.reverts(), 0, "a call reverted");
        assertEq(handler.refusals(), 0, "a swap was refused");
        assertEq(meta.theta(id), handler.expectedTheta(), "theta is D over D0");
    }

    /// @dev A close, scripted to its end, is checked against the time under the floor: it lands only after a full
    /// grace window of it
    function test_scriptedClose_fallsDueOnlyAfterAFullGraceWindowUnderTheFloor() public {
        handler.scriptedClose();
        assertEq(handler.closes(), 1, "not vacuous: the currency closed");
        assertTrue(handler.terminated(), "and it is terminated");
        assertGe(handler.secondsBelow(), GRACE_WINDOW, "after a full window of breach");
        assertFalse(handler.closedEarly(), "the ghost agrees");
        assertEq(handler.reverts(), 0);
        assertEq(handler.refusals(), 0, "a swap was refused");
    }

    /// @dev No close fell due before a full grace window of net breach, under any mix of swaps, deposits,
    /// withdrawals, floor changes and time. Each close is checked as it happens, against the seconds theta spent
    /// under the floor
    function invariant_noCloseBeforeAFullGraceWindowOfBreach() public view {
        assertFalse(handler.closedEarly(), "a close fell due before a grace window under the floor");
    }

    /// @dev Theta is the pool's invariant over its genesis value, and the genesis value never moves
    function invariant_thetaIsTheInvariantOverTheGenesisValue() public view {
        assertEq(meta.genesisDOf(id), handler.genesis0(), "the genesis invariant moved");
        assertEq(meta.theta(id), handler.expectedTheta(), "theta is not D over D0");
    }

    /// @dev No handler call reverted, and none was refused by the core
    function invariant_noHandlerCallReverts() public view {
        assertEq(handler.reverts(), 0, "a handler call reverted");
        assertEq(handler.refusals(), 0, "a swap was refused");
    }
}

/// @notice Swaps, time and the door only: no close is ever due, and theta never falls under one
/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
contract ThetaSwapCampaignTest is ThetaCampaignBase {
    function setUp() public override {
        super.setUp();
        handler.preludeSwapsOnly();

        bytes4[] memory selectors = new bytes4[](3);
        selectors[0] = ThetaHandler.swap.selector;
        selectors[1] = ThetaHandler.warp.selector;
        selectors[2] = ThetaHandler.door.selector;
        _select(selectors);
    }

    /// @dev A script of twenty swaps, time and door calls: theta never falls under one and no breach is opened
    /// @dev Unoptimized, 1,000 runs took 15.6 seconds, so the default profile is capped at 64.
    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 200
    /// forge-config: ci.fuzz.runs = 400
    function test_fuzz_swapsAloneNeverMakeACloseDue(uint256 seed) public {
        for (uint256 i = 0; i < 20; i++) {
            uint256 draw = uint256(keccak256(abi.encode(seed, i)));
            uint256 op = draw % 3;
            if (op == 0) handler.swap(draw >> 8);
            else if (op == 1) handler.warp(draw >> 8);
            else handler.door();
        }
        assertFalse(handler.nonSwapOp(), "nothing but swaps");
        assertEq(meta.thetaBreachedAtOf(id), 0, "a swap opened a breach record");
        assertGe(meta.theta(id) + 2, 1e18, "a swap lowered theta");
        assertEq(handler.closes(), 0, "a close fell due");
        assertEq(handler.reverts(), 0, "a call reverted");
        assertEq(handler.refusals(), 0, "a swap was refused");
    }

    function test_prelude_swapsInBothDirections() public view {
        assertGt(handler.swaps(), 1, "swaps in both directions");
        assertFalse(handler.nonSwapOp(), "nothing but swaps");
        assertEq(handler.reverts(), 0, "no handler call reverted");
        assertEq(handler.refusals(), 0, "a swap was refused");
    }

    /// @dev Swaps alone never make a close due: theta never falls under its genesis reading beyond the solver's
    /// last wei, no breach is on record, and the door reports sound
    function invariant_swapsAloneNeverOpenABreach() public view {
        assertFalse(handler.nonSwapOp(), "the campaign ran something other than a swap");
        assertEq(meta.thetaBreachedAtOf(id), 0, "a swap opened a breach record");
        assertGe(meta.theta(id) + 2, 1e18, "a swap lowered theta");
        assertEq(handler.closes(), 0, "a close fell due");
        assertFalse(meta.terminationPending(), "and the vault's gate is open");
    }

    function invariant_noHandlerCallReverts() public view {
        assertEq(handler.reverts(), 0, "a handler call reverted");
        assertEq(handler.refusals(), 0, "a swap was refused");
    }
}

/// @notice Swaps sized to the edge of what the solver can settle, with time and the door, in either token order: the
/// hook refuses a swap whose stored state theta cannot solve, and after every swap it accepts theta reads a positive
/// value, equal to D over the genesis value
/// @dev Exact-output swaps that leave as little as a ten-millionth of the out leg, exact-input swaps of up to three
/// hundred times the in leg, and the plain balancing swap. The refusals are counted, and every other failed call is a
/// revert, which the campaign requires to stay at zero. How many swaps were refused is not asserted: that depends on
/// the seed, and the opening script drives one refusal and one deep swap that lands
abstract contract ThetaEdgeCampaignBase is ThetaCampaignBase {
    function _preludeEdge() internal virtual;

    function setUp() public virtual override {
        super.setUp();
        _preludeEdge();

        bytes4[] memory selectors = new bytes4[](4);
        selectors[0] = ThetaHandler.swap.selector;
        selectors[1] = ThetaHandler.edgeSwap.selector;
        selectors[2] = ThetaHandler.warp.selector;
        selectors[3] = ThetaHandler.door.selector;
        _select(selectors);
    }

    /// @dev The opening script drove a swap the hook refused and a deep one it took, and nothing reverted
    function test_prelude_drivesARefusalAndADeepSwap() public view {
        assertGe(handler.refusals(), 1, "a swap was refused");
        assertGe(handler.edgeSwaps(), 1, "a deep swap landed");
        assertEq(handler.reverts(), 0, "no handler call reverted");
        assertEq(handler.zeroReads(), 0, "no accepted swap read zero");
        assertGt(meta.theta(id), 0);
    }

    /// @dev A script of sixteen edge swaps, balancing swaps, time and door calls: theta never reads zero after an
    /// accepted swap, no breach opens, and nothing reverts
    /// forge-config: pr.fuzz.runs = 200
    /// forge-config: ci.fuzz.runs = 400
    function test_fuzz_noAcceptedSwapReadsZero(uint256 seed) public {
        for (uint256 i = 0; i < 16; i++) {
            uint256 draw = uint256(keccak256(abi.encode(seed, i)));
            uint256 op = draw % 4;
            if (op == 0) handler.swap(draw >> 8);
            else if (op == 1) handler.warp(draw >> 8);
            else if (op == 2) handler.door();
            else handler.edgeSwap(draw >> 8);
        }
        assertEq(handler.zeroReads(), 0, "an accepted swap left theta reading zero");
        assertGt(meta.theta(id), 0, "theta reads zero");
        assertEq(meta.thetaBreachedAtOf(id), 0, "a swap opened a breach record");
        assertEq(handler.reverts(), 0, "a call reverted");
        assertEq(meta.theta(id), handler.expectedTheta(), "theta is D over D0");
    }

    /// @dev After any accepted swap theta reads a positive value, and it is the pool's invariant over its genesis value
    function invariant_noAcceptedSwapReadsZero() public view {
        assertEq(handler.zeroReads(), 0, "an accepted swap left theta reading zero");
        assertGt(meta.theta(id), 0, "theta reads zero");
        assertEq(meta.theta(id), handler.expectedTheta(), "theta is not D over D0");
        assertEq(meta.genesisDOf(id), handler.genesis0(), "the genesis invariant moved");
    }

    /// @dev Swaps never take theta under the floor, so no breach is on record, no close is due and the gate is open
    function invariant_swapsNeverOpenABreach() public view {
        assertGe(meta.theta(id), meta.thetaMinOf(id), "theta fell under the floor");
        assertEq(meta.thetaBreachedAtOf(id), 0, "a swap opened a breach record");
        assertEq(handler.closes(), 0, "a close fell due");
        assertFalse(meta.terminationPending(), "and the vault's gate is open");
    }

    /// @dev Every call that failed was a refusal; none reverted for another reason
    function invariant_noHandlerCallReverts() public view {
        assertEq(handler.reverts(), 0, "a handler call reverted for a reason other than the refusal");
    }

    function afterInvariant() public view {
        console.log("edge campaign: swaps landed", handler.swaps());
        console.log("edge campaign: swaps refused", handler.refusals());
    }
}

/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
/// @dev Unoptimized, 1,000 runs of the fuzz test took 31.0 seconds, so the default profile is capped at 64.
/// forge-config: default.fuzz.runs = 64
/// forge-config: pr.fuzz.runs = 200
/// forge-config: ci.fuzz.runs = 400
contract ThetaEdgeCampaignFiatFirstTest is ThetaEdgeCampaignBase {
    /// @dev rwaFiat in, exact out: a swap the hook refuses and a deeper one it takes, on the fresh seed
    function _preludeEdge() internal override {
        handler.preludeEdge(true, 13_996_477_229_403_049_440_491_072, 13_996_640_792_208_558_792_608_820);
    }
}

/// @dev The vFiat sorts first in this one, which flips the stored order against the campaign above
/// forge-config: default.invariant.fail-on-revert = true
/// forge-config: pr.invariant.fail-on-revert = true
/// forge-config: ci.invariant.fail-on-revert = true
/// forge-config: nightly.invariant.fail-on-revert = true
/// forge-config: debug.invariant.fail-on-revert = true
/// @dev Unoptimized, 1,000 runs of the fuzz test took 31.2 seconds, so the default profile is capped at 64.
/// forge-config: default.fuzz.runs = 64
/// forge-config: pr.fuzz.runs = 200
/// forge-config: ci.fuzz.runs = 400
contract ThetaEdgeCampaignFtFirstTest is ThetaEdgeCampaignBase {
    address internal constant HIGH_FIAT = 0xFFfFfFffFFfffFFfFFfFFFFFffFFFffffFfFFFfF;

    function _rwaFiat() internal override returns (address) {
        vm.etch(HIGH_FIAT, address(new EdgeFiat()).code);
        EdgeFiat(HIGH_FIAT).mint(issuer, ISSUER_CNGN);
        _approvePermit2(issuer, HIGH_FIAT);
        return HIGH_FIAT;
    }

    /// @dev vFiat in, exact out: a swap the hook refuses and a deeper one it takes, on the fresh seed
    function _preludeEdge() internal override {
        handler.preludeEdge(false, 13_996_477_195_674, 13_996_640_789_962);
    }
}
