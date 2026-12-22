// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {OtcDeskFixture} from "test/utils/OtcDeskFixture.sol";
import {OtcDeskHandler} from "test/OtcDeskInvariant.t.sol";
import {TestSwapper} from "test/TestSwapper.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {OtcBoundsModel} from "test/utils/OtcBoundsModel.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {MetaVifi, USDC_TO_WAD} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {VifiGovernance} from "src/VifiGovernance.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice One actor repeats pump, forward buy, push and reverse sell cycles against the desk-on core and a
/// desk-off core in the same state, and the results are compared after every cycle
/// @dev The actor and the allowance accounting are the invariant campaign's own handler, so a result here reads
/// the same as there: the actor's result at the start price with the desk on, less the larger of its desk-off
/// result and zero, less the allowance the design accepts. The Allocator posts through the real setter at each
/// cycle start, after the Curator and Allocator have fitted the desk to its capacity cap
contract OtcCumulativeCyclesTest is OtcDeskFixture {
    /// @dev One cycle's inputs. The four phases run in the order `order` names, each in its own block unless its
    /// bit in `sameBlock` joins it to the one before
    struct Cycle {
        uint8 order; // permutation of the four phases, 0 to 23; 0 is pump, buy, push, sell
        uint8 pumpPct; // share of the held fiat sold through the core to lift the street price, 0 to 100
        uint16 buyUsd; // whole USDC of the forward buy
        uint16 pushUsd; // whole USDC of the second buy
        uint8 sellPct; // share of the held fiat sold at the end, 0 to 100
        uint8 sameBlock; // bit i joins phase i + 1 to phase i's block
        uint8 flags; // bit 0: exact-out sales, bit 1: exact-out buys
        uint32 waitSec; // seconds that pass after the cycle
        uint16 fwdGapBps; // the forward price posted below the street price
        uint16 revGapBps; // the reverse price posted below the street price, lifted to the setter's floor
    }

    /// @dev The actor's and the allowance's readings after a cycle, USDC 6 dp
    struct Point {
        int256 on;
        int256 off;
        uint256 allowance;
        uint256 ops;
        int256 closed; // desk-on result less desk-off result once both sell everything through the core, doors shut
    }

    uint256 internal constant INVENTORY_USDC = 20_000e6;
    uint256 internal constant MAX_USD = 40_000;
    uint256 internal constant MAX_FWD_GAP_BPS = 5_000;
    uint256 internal constant MAX_REV_GAP_BPS = 800;
    uint256 internal constant MAX_WAIT = 30 days;
    uint256 internal constant PHASES = 4;
    uint256 internal constant ORDERS = 24;
    uint256 internal constant BPS = 10_000;
    uint256 internal constant MAX_CYCLES = 12;
    uint256 internal constant REGIMES = 4;

    /// @dev The launch cap on the desk's standing effect, in bps of nav(), held here as a literal so a change to the
    /// library's cap fails this test instead of moving its bound
    uint256 internal constant LAUNCH_NAV_CAP_BPS = 5;

    /// @dev The band the desk's standing effect may sit in runs from minus the cap to plus the cap
    uint256 internal constant BAND_WIDTH = 2;

    /// @dev The invariant campaign's rounding slack: a few raw units per action and a few for the run
    uint256 internal constant ROUNDING_PER_OP = 10;
    uint256 internal constant ROUNDING_BASE = 10;

    OtcDeskHandler internal handler;
    TestSwapper internal offRouter;
    MetaVifi internal offCore;
    bytes32 internal offId;
    uint256 internal sStart;
    uint256 internal refusedPosts;
    uint256 internal refusedFits;
    uint256 internal unmatchedPhases;

    function setUp() public virtual override {
        super.setUp();
        VifiGovernance onGovernance = governance;
        vm.mockCall(rateSource, abi.encodeWithSelector(IRateSource.isStale.selector), abi.encode(false));
        OtcDeskHandler.World memory on = OtcDeskHandler.World({metaVifi: meta, router: router, id: id});

        offCore = _deployGovernedCore(RR_MAX);
        offRouter = new TestSwapper(Addresses.POOL_MANAGER, address(offCore));
        offCore.setVault(lp);
        ViFiFactory offFactory = _deployFactory(offCore);
        offCore.setFactory(address(offFactory));
        _deployKeeper(offCore, offFactory);
        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(offCore), GENESIS_FLOAT);
        offCore.putFloat(GENESIS_FLOAT);
        vm.stopPrank();
        offId = _createCurrency("NGN", PROVISION, GAMMA_20BPS, ALPHA_BPS);
        offCore.pushToHub(offId, HUB);
        OtcDeskHandler.World memory off = OtcDeskHandler.World({metaVifi: offCore, router: offRouter, id: offId});

        sStart = _street(id);
        handler = new OtcDeskHandler(on, off, rateSource, GAMMA_20BPS, _genesisZF(id));
        onGovernance.grantRole(onGovernance.ALLOCATOR_ROLE(), address(handler), 0);
        onGovernance.grantRole(onGovernance.CURATOR_ROLE(), address(handler), 0);

        // both cores are fitted to the capacity cap, so only the door prices differ between them
        _fitCore(meta, id);
        _fitCore(offCore, offId);

        // the actor's inventory, bought with the desk off on both cores
        handler.nextBlock();
        handler.buy(INVENTORY_USDC, false);
        handler.nextBlock();
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Cycles                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The hub down to the cap and the forward floor at the lowest level that leaves the cap to sell
    function _fitCore(MetaVifi core, bytes32 ccy) internal {
        DataTypes.Currency memory c = core.currency(ccy);
        uint256 cap = OtcBoundsModel.capOf(c);
        if (c.hU > cap) core.pullFromHub(ccy, c.hU - cap);
        core.setOtcFloors(ccy, OtcBoundsModel.floorAtCap(core, ccy), 0);
    }

    /// @dev The cycle a seed names, with every field inside its bound
    function _cycleOf(uint256 seed, uint256 i) internal pure returns (Cycle memory c) {
        uint256 r = uint256(keccak256(abi.encode(seed, i)));
        c.order = uint8(r % ORDERS);
        c.pumpPct = uint8((r >> 8) % 101);
        c.buyUsd = uint16((r >> 16) % (MAX_USD + 1));
        c.pushUsd = uint16((r >> 32) % (MAX_USD / 4 + 1));
        c.sellPct = uint8((r >> 48) % 101);
        c.sameBlock = uint8((r >> 56) % 8);
        c.flags = uint8((r >> 64) % 4);
        c.waitSec = uint32(((r >> 72) % 4 == 0) ? (r >> 80) % MAX_WAIT : 0);
        c.fwdGapBps = uint16((r >> 112) % (MAX_FWD_GAP_BPS + 1));
        c.revGapBps = uint16((r >> 128) % (MAX_REV_GAP_BPS + 1));
    }

    /// @dev The canonical attack: pump, forward buy and push in one block, then sell, each cycle in its own blocks
    function _canonical(
        uint256 pumpPct,
        uint256 buyUsd,
        uint256 pushUsd,
        uint256 sellPct,
        uint256 fwdGap,
        uint256 revGap
    ) internal pure returns (Cycle memory c) {
        c.order = 0;
        c.pumpPct = uint8(pumpPct);
        c.buyUsd = uint16(buyUsd);
        c.pushUsd = uint16(pushUsd);
        c.sellPct = uint8(sellPct);
        c.sameBlock = 2; // the push joins the buy's block
        c.fwdGapBps = uint16(fwdGap);
        c.revGapBps = uint16(revGap);
    }

    /// @dev The phase that runs in slot `slot` of the order's permutation of the four phases
    function _phaseAt(uint256 order, uint256 slot) internal pure returns (uint256) {
        uint256[4] memory left = [uint256(0), 1, 2, 3];
        uint256[4] memory radix = [uint256(6), 2, 1, 1];
        uint256 rem = order % ORDERS;
        for (uint256 i = 0; i <= slot; i++) {
            uint256 k = rem / radix[i];
            rem = rem % radix[i];
            uint256 picked = left[k];
            for (uint256 j = k; j < PHASES - 1 - i; j++) {
                left[j] = left[j + 1];
            }
            if (i == slot) return picked;
        }
        revert("unreachable");
    }

    /// @dev The Allocator's post for a cycle: the Curator and Allocator fit the desk to the cap first, then the
    /// forward price sits fwdGapBps under the street price, no lower than the setter's half-street floor, and the
    /// reverse price revGapBps under it, no lower than the setter's reference floor
    function _post(Cycle memory c) internal {
        try handler.fit() {}
        catch {
            refusedFits++;
        }
        uint256 s = _street(id);
        uint256 pFwd = Math.mulDiv(s, BPS - c.fwdGapBps, BPS);
        if (pFwd < s / 2) pFwd = s / 2;
        uint256 pRev = Math.mulDiv(s, BPS - c.revGapBps, BPS);
        uint256 minRev = _minPRev(id);
        if (pRev < minRev) pRev = minRev;
        try meta.setOtcPrices(id, pFwd, pRev) {}
        catch {
            refusedPosts++;
        }
    }

    function _usd(uint256 whole) internal pure returns (uint256) {
        return whole * 1e6;
    }

    /// @dev The actor's fiat and USDC on both cores, to tell whether a phase traded on each
    function _actorBalances() internal view returns (uint256[4] memory b) {
        b[0] = meta.currency(id).ft.balanceOf(address(router));
        b[1] = IERC20(Addresses.USDC).balanceOf(address(router));
        b[2] = offCore.currency(offId).ft.balanceOf(address(offRouter));
        b[3] = IERC20(Addresses.USDC).balanceOf(address(offRouter));
    }

    /// @dev Runs a phase and counts it as unmatched when the actor traded on one core and not the other: the two
    /// cores then did not do the same thing, and their results are not comparable
    function _runPhase(uint256 phase, Cycle memory c) internal {
        uint256[4] memory before = _actorBalances();
        _doPhase(phase, c);
        uint256[4] memory after_ = _actorBalances();
        bool onTraded = before[0] != after_[0] || before[1] != after_[1];
        bool offTraded = before[2] != after_[2] || before[3] != after_[3];
        if (onTraded != offTraded) unmatchedPhases++;
    }

    function _doPhase(uint256 phase, Cycle memory c) internal {
        bool exactSell = c.flags & 1 != 0;
        bool exactBuy = c.flags & 2 != 0;
        if (phase == 0) {
            if (c.pumpPct != 0) handler.sell(c.pumpPct, exactSell);
        } else if (phase == 1) {
            if (c.buyUsd != 0) handler.buy(_usd(c.buyUsd), exactBuy);
        } else if (phase == 2) {
            if (c.pushUsd != 0) handler.buy(_usd(c.pushUsd), exactBuy);
        } else {
            if (c.sellPct != 0) handler.sell(c.sellPct, exactSell);
        }
    }

    /// @dev One cycle on both cores. The Allocator posts first when `post` is set
    function _runCycle(Cycle memory c, bool post) internal {
        handler.nextBlock();
        if (post) _post(c);
        handler.nextBlock();
        for (uint256 i = 0; i < PHASES; i++) {
            _runPhase(_phaseAt(c.order, i), c);
            if (i < PHASES - 1 && (c.sameBlock >> i) & 1 == 0) handler.nextBlock();
        }
        handler.nextBlock();
        if (c.waitSec != 0) handler.warp(c.waitSec);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Measurements                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _reading() internal view returns (Point memory p) {
        p.on = handler.result(0);
        p.off = handler.result(1);
        p.allowance = handler.allowance();
        p.ops = handler.ops();
    }

    /// @dev The actor's holdings in USDC at the start price, USDC and fiat together
    function _holdings(MetaVifi core, TestSwapper r, bytes32 ccy) internal view returns (int256) {
        uint256 fiat = core.currency(ccy).ft.balanceOf(address(r));
        return int256(IERC20(Addresses.USDC).balanceOf(address(r))) + int256(Math.mulDiv(fiat, 1e6, sStart));
    }

    /// @dev Both doors shut and everything the actor holds sold through the core, then the two cores' results
    /// compared. A sale the core refuses leaves its fiat valued at the start price. Changes state: take a snapshot
    function _closeOut() internal returns (int256) {
        meta.setOtcPrices(id, 0, 0);
        handler.nextBlock();
        _sellAll(meta, router, id);
        _sellAll(offCore, offRouter, offId);
        return _holdings(meta, router, id) - _holdings(offCore, offRouter, offId);
    }

    function _sellAll(MetaVifi core, TestSwapper r, bytes32 ccy) internal {
        uint256 fiat = core.currency(ccy).ft.balanceOf(address(r));
        if (fiat == 0) return;
        try r.contraction(ccy, fiat, address(r)) {} catch {}
    }

    /// @dev Runs the cycles and reads the points after each. The Allocator re-posts at every cycle when `repost`
    /// is set, and at the first only otherwise; it never posts when `desk` is clear
    function _runPlan(Cycle[] memory cycles, bool desk, bool repost, bool close) internal returns (Point[] memory pts) {
        pts = new Point[](cycles.length);
        for (uint256 i = 0; i < cycles.length; i++) {
            _runCycle(cycles[i], desk && (repost || i == 0));
            pts[i] = _reading();
            if (close) {
                uint256 snap = vm.snapshotState();
                pts[i].closed = _closeOut();
                vm.revertToState(snap);
            }
        }
    }

    function _plan(uint256 seed, uint256 n) internal pure returns (Cycle[] memory cycles) {
        cycles = new Cycle[](n);
        for (uint256 i = 0; i < n; i++) {
            cycles[i] = _cycleOf(seed, i);
        }
    }

    /// @dev The desk-on result less the no-profit line less the allowance and the campaign's rounding slack
    function _residual(Point memory p) internal pure returns (int256) {
        int256 line = p.off > 0 ? p.off : int256(0);
        return p.on - line - int256(p.allowance) - int256(_slack(p));
    }

    function _slack(Point memory p) internal pure returns (uint256) {
        return p.ops * ROUNDING_PER_OP + ROUNDING_BASE;
    }

    /// @dev The actor gained over its desk-off result by no more than the allowance and the rounding slack. This is
    /// the invariant campaign's allowance applied to the difference itself, with no floor at zero on the desk-off
    /// result, so a desk-off loss does not widen it
    function _withinAllowance(Point memory p) internal pure returns (bool) {
        return p.on - p.off <= int256(p.allowance) + int256(_slack(p));
    }

    /// @dev The actor gained over its desk-off result by no more than the width of the band the desk may move the
    /// vault's standing effect in, 2 x the launch cap of nav(), plus the rounding slack. Each desk fill keeps that effect
    /// within plus or minus the cap of nav(), so the value the desk can hand over in total is the width of the
    /// band, however many cycles run. This bound has no allowance term to absorb a mispriced fill
    function _withinBand(Point memory p) internal view returns (bool) {
        uint256 navUsdc = meta.nav() / USDC_TO_WAD;
        int256 band = int256(navUsdc * BAND_WIDTH * LAUNCH_NAV_CAP_BPS / BPS);
        return p.on - p.off <= band + int256(_slack(p));
    }

    /// @dev How the Allocator posts, by regime: 0 leaves the cycle's own gaps, 1 is the honest operator (forward at
    /// the street price, reverse at the setter's floor), 2 and 3 are the lowest forward price the setter takes with
    /// the reverse price at its floor, reposted every cycle (2) or posted once (3)
    function _applyRegime(Cycle memory c, uint256 regime) internal pure {
        if (regime == 1) {
            c.fwdGapBps = 0;
            c.revGapBps = 0;
        } else if (regime >= 2) {
            c.fwdGapBps = uint16(MAX_FWD_GAP_BPS);
            c.revGapBps = 0;
        }
    }

    function _log(string memory label, uint256 i, Point memory p) internal {
        emit log_named_string("point", label);
        emit log_named_uint("  cycle", i + 1);
        emit log_named_int("  on - off", p.on - p.off);
        emit log_named_int("  residual over the allowance", _residual(p));
        emit log_named_uint("  allowance", p.allowance);
        emit log_named_int("  closed on - off", p.closed);
        emit log_named_uint("  unmatched phases so far", unmatchedPhases);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                           Tests                            */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev With no door posted the two cores stay identical: the harness measures the desk and nothing else
    function test_cycles_noPostsLeaveTheCoresIdentical() public {
        Cycle[] memory cs = _plan(7, 4);
        Point[] memory pts = _runPlan(cs, false, false, true);
        for (uint256 i = 0; i < pts.length; i++) {
            assertEq(pts[i].on, pts[i].off, "the same result");
            assertEq(pts[i].closed, 0, "the same result once closed");
        }
        assertEq(unmatchedPhases, 0, "every phase traded on both cores");
    }

    /// @dev The canonical attack, three cycles, both doors posted by the honest operator. The desk fills and the
    /// two cores' results differ, so the bounds below are not met by a desk that never acts
    function test_cycles_canonicalAttackStaysWithinTheAllowance() public {
        Cycle[] memory cs = new Cycle[](3);
        cs[0] = _canonical(12, 10_000, 5_000, 60, 0, 0);
        cs[1] = _canonical(62, 10_000, 5_000, 23, 0, 0);
        cs[2] = _canonical(49, 29_000, 1_000, 96, 0, 0);
        Point[] memory pts = _runPlan(cs, true, true, true);
        assertGt(handler.forwardFills(), 0, "not vacuous: the forward door filled");
        assertEq(unmatchedPhases, 0, "every phase traded on both cores");
        assertEq(refusedPosts + refusedFits, 0, "every post and fit was accepted");
        for (uint256 i = 0; i < pts.length; i++) {
            assertTrue(pts[i].on != pts[i].off, "not vacuous: the cores differ");
            assertTrue(_withinAllowance(pts[i]), "the gain is within the allowance");
            assertTrue(_withinBand(pts[i]), "the gain is within the nav band");
            assertLe(pts[i].closed, 0, "sold through the core, the actor ends no richer than with the desk off");
        }
    }

    /// @dev Up to twelve cycles in any order of the four phases, with sizes, waits and posts fuzzed, under every
    /// posting regime. After every cycle the actor's gain over its desk-off result is within the allowance, which
    /// is the sum over the cycles of the three terms the design accepts: the forward capacity bought above the start
    /// price, the held-push time allowance, and the saving the desk measurably gave on each action it filled. The
    /// gain also stays within the width of the desk's nav band, a bound that does not move with what a fill gave. Once
    /// the actor has sold everything through the core with the doors shut it is no richer than with the desk off,
    /// up to rounding. A run where the actor traded on one core and not the other is not comparable and is skipped
    /// forge-config: default.fuzz.runs = 300
    /// forge-config: pr.fuzz.runs = 300
    /// forge-config: ci.fuzz.runs = 600
    /// forge-config: nightly.fuzz.runs = 2000
    function test_fuzz_cycles_gainStaysWithinTheAllowance(uint256 seed, uint8 cycleCount, uint8 regime) public {
        uint256 n = bound(cycleCount, 1, MAX_CYCLES);
        uint256 posting = bound(regime, 0, REGIMES - 1);
        Cycle[] memory cs = _plan(seed, n);
        for (uint256 i = 0; i < n; i++) {
            _applyRegime(cs[i], posting);
        }
        Point[] memory pts = _runPlan(cs, true, posting != 3, false);
        if (unmatchedPhases != 0) return;
        assertEq(refusedPosts + refusedFits, 0, "every post and fit was accepted");
        for (uint256 i = 0; i < n; i++) {
            assertTrue(_withinAllowance(pts[i]), "the gain is within the allowance");
            assertTrue(_withinBand(pts[i]), "the gain is within the nav band");
        }
        int256 closed = _closeOut();
        assertLe(closed, int256(_slack(pts[n - 1])), "sold through the core, no richer than with the desk off");
    }
}

/// @notice The three-cycle search that found +931.35 USDC above the desk-off result, replayed on the current code
/// @dev The search's cycle parameters come from `keccak256(seed, i)`: a forward price 0 to 300 bps and a reverse
/// price 0 to 600 bps under the street price, a pump of 10% to 100% of the fiat, a buy of 1,000 to 35,000 USDC,
/// an extra buy of up to 8,000, and a sale of 20% to 100% of what the actor then holds. The actor holds 20,000 USDC
/// of fiat bought before the first post, and each core sells its own holdings, not the lower of the two. A raw
/// post writes the prices past the setter's bounds, as the search did; a legal post goes through the setter
/// after fitting the desk to its capacity cap
contract OtcCumulativeOldScenarioTest is OtcDeskFixture {
    uint256 internal constant CYCLES = 12;
    uint256 internal constant OLD_SEED = 956;
    uint256 internal constant OLD_CYCLES = 4;

    int256 internal usd;
    int256 internal fiat;

    function _tb(uint256 u) internal {
        if (u < 1e6) return;
        fundUSDC(address(router), u);
        try router.expansion(id, u, address(router)) returns (uint256 f) {
            usd -= int256(u);
            fiat += int256(f);
        } catch {}
    }

    function _ts(uint256 f) internal {
        if (f < 1e18) return;
        try router.contraction(id, f, address(router)) returns (uint256 u) {
            usd += int256(u);
            fiat -= int256(f);
        } catch {}
    }

    /// @dev The actor's result after each cycle, marked at the street price before the first cycle
    function _cycles(bool deskOn, bool legal, uint256 seed) internal returns (int256[] memory pnl) {
        pnl = new int256[](CYCLES);
        usd = 0;
        fiat = 0;
        if (legal) _withinCapacity();
        _tb(20_000e6);
        _nextBlock();
        uint256 mark = _street(id);
        usd = 0;
        for (uint256 i = 0; i < CYCLES; i++) {
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            uint256 sNow = _street(id);
            if (deskOn) {
                uint256 pFwd = sNow * (10_000 - r % 300) / 10_000;
                uint256 pRev = sNow * (10_000 - (r >> 16) % 600) / 10_000;
                if (legal) {
                    _withinCapacity();
                    uint256 minRev = _minPRev(id);
                    if (pRev < minRev) pRev = minRev;
                    meta.setOtcPrices(id, pFwd, pRev);
                } else {
                    _post(pFwd, pRev);
                }
            }
            _nextBlock();
            _ts(uint256(fiat) * (10 + (r >> 32) % 91) / 100);
            _nextBlock();
            _tb(1_000e6 + (r >> 48) % 34_000e6);
            _tb((r >> 80) % 8_000e6);
            _nextBlock();
            _ts(uint256(fiat) * (20 + (r >> 96) % 81) / 100);
            if ((r >> 120) % 3 == 0) _nextBlock();
            pnl[i] = usd + int256(Math.mulDiv(uint256(fiat), 1e6, mark));
        }
    }

    /// @dev The desk-on result less the desk-off result after each cycle
    function _gains(bool legal) internal returns (int256[] memory gains) {
        uint256 snap = vm.snapshotState();
        int256[] memory on = _cycles(true, legal, OLD_SEED);
        vm.revertToState(snap);
        int256[] memory off = _cycles(false, legal, OLD_SEED);
        vm.revertToState(snap);
        gains = new int256[](CYCLES);
        for (uint256 i = 0; i < CYCLES; i++) {
            gains[i] = on[i] - off[i];
        }
    }

    /// @dev The old search ended +931.35 USDC above the desk-off result after three cycles. With the doors posted as
    /// the search posted them, and with the doors posted through the setter, the first OLD_CYCLES prefixes now end at
    /// or below the desk-off result. Every prefix is logged
    function test_oldSearch_seed956_endsAtOrBelowDeskOff() public {
        for (uint256 m = 0; m < 2; m++) {
            int256[] memory gains = _gains(m == 1);
            for (uint256 i = 0; i < CYCLES; i++) {
                emit log_named_uint(m == 1 ? "legal posts, cycles" : "raw posts, cycles", i + 1);
                emit log_named_int("  desk on less desk off, USDC 6dp", gains[i]);
                if (i < OLD_CYCLES) assertLe(gains[i], 0, "no gain over the desk-off result");
            }
        }
    }
}
