// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {LowRateExitFixture, ExactInProbe} from "./ContractionExactIn.t.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {TestSwapper, CoreCaller, ReentrantCoreCaller} from "./TestSwapper.sol";
import {IUniversalRouter} from "test/UniversalRouter.t.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {IVARQ} from "src/interfaces/core/IVARQ.sol";
import {ExitMath} from "src/math/ExitMath.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {Vm} from "@forge-std/Vm.sol";
import {Actions} from "v4-periphery/src/libraries/Actions.sol";
import {PathKey} from "v4-periphery/src/libraries/PathKey.sol";
import {IAllowanceTransfer} from "v4-periphery/lib/permit2/src/interfaces/IAllowanceTransfer.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {Errors} from "src/utils/Errors.sol";

/// @dev Runs one exact-in exit on the real core and reads back every book it touches, then restores the
/// state. Sizes exits by the root they ask the buy-back for, so a test can put the root a chosen number of
/// redemption-token wei above a whole raw USDC unit.
abstract contract FallbackProbe is ExactInProbe {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    /// @dev Redemption-token wei in one raw USDC unit
    uint256 internal constant UNIT = 1e12;

    /// @dev The largest number of redemption-token wei above a unit that a sweep puts the root (three times the
    /// largest the pool needed), and a
    /// coarser tail past it
    uint256 internal constant BAND = 24;
    uint256 internal constant TAIL_POINTS = 5;

    struct Outcome {
        bool ok;
        uint256 short; // fiat wei the exercise lacked, when it reverted
        uint256 usdcOut; // what the exit paid the recipient
        uint256 eventIn; // `amountIn` of the Contraction event
        uint256 eventOut; // `amountOut` of the Contraction event
        DataTypes.Currency pre;
        DataTypes.Currency post;
        uint256 ftSupplyPre;
        uint256 ftSupplyPost;
        uint256 rtSupplyPre;
        uint256 rtSupplyPost;
        uint256 coreFtPost; // the core's fiat-token balance after the exit
        uint256 poolFtDelta; // the fiat tokens the PoolManager gained
        uint256 navPre;
        uint256 navPost;
    }

    struct Tally {
        uint256 probes;
        uint256 reverts; // exits that reverted Core__ExerciseShortfall
        uint256 fallbacks; // exits that exercised less than they bought
    }

    function _reservesOf(MetaVifi metaVifi, bytes32 id) internal view returns (uint256 xR, uint256 yF) {
        DataTypes.Currency memory c = metaVifi.currency(id);
        int24 lower = TickMath.minUsableTick(c.vpammKey.tickSpacing);
        int24 upper = TickMath.maxUsableTick(c.vpammKey.tickSpacing);
        PoolId pid = c.vpammKey.toId();
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER);
        (uint160 sqrtPriceX96,,,) = pm.getSlot0(pid);
        (uint128 liq,,) = pm.getPositionInfo(pid, address(metaVifi), lower, upper, bytes32(0));
        uint256 amt0 = Math.mulDiv(liq, 1 << 96, sqrtPriceX96);
        uint256 amt1 = Math.mulDiv(liq, sqrtPriceX96, 1 << 96);
        (yF, xR) = c.ftIsCurrency0 ? (amt0, amt1) : (amt1, amt0);
    }

    /// @dev The root the exit of exitF asks the buy-back for, before any rounding
    function _root(MetaVifi metaVifi, bytes32 id, uint256 exitF) internal view returns (uint256) {
        (uint256 xR, uint256 yF) = _reservesOf(metaVifi, id);
        return ExitMath.optimalR(exitF, xR, yF, _pR(metaVifi, id));
    }

    /// @dev The raw USDC units the exit buys back: the root floored to whole units, one wei under it
    function _sizedUnits(uint256 root) internal pure returns (uint256) {
        return root == 0 ? 0 : (root - 1) / UNIT;
    }

    /// @dev The smallest exit in (0, hi] whose root reaches target, 0 if none does
    function _exitForRoot(MetaVifi metaVifi, bytes32 id, uint256 target, uint256 hi) internal view returns (uint256) {
        (uint256 xR, uint256 yF) = _reservesOf(metaVifi, id);
        uint256 pr = _pR(metaVifi, id);
        if (ExitMath.optimalR(hi, xR, yF, pr) < target) return 0;
        uint256 lo = 0;
        uint256 up = hi;
        while (up - lo > 1) {
            uint256 mid = (lo + up) / 2;
            if (ExitMath.optimalR(mid, xR, yF, pr) >= target) up = mid;
            else lo = mid;
        }
        return up;
    }

    function _run(MetaVifi metaVifi, TestSwapper sw, bytes32 id, uint256 exitF) internal returns (Outcome memory o) {
        uint256 snap = vm.snapshotState();
        o.pre = metaVifi.currency(id);
        o.ftSupplyPre = o.pre.ft.totalSupply();
        o.rtSupplyPre = o.pre.rt.totalSupply();
        uint256 poolFtPre = o.pre.ft.balanceOf(Addresses.POOL_MANAGER);
        o.navPre = metaVifi.navL();
        vm.recordLogs();
        try sw.contraction(id, exitF, makeAddr("out")) returns (uint256 usdc) {
            o.ok = true;
            o.usdcOut = usdc;
        } catch (bytes memory err) {
            bytes memory reason = _unwrapHookRevert(err);
            require(
                bytes4(reason) == Errors.Core__ExerciseShortfall.selector, "probe: a revert other than the shortfall"
            );
            bytes memory args = new bytes(reason.length - 4);
            for (uint256 i = 0; i < args.length; i++) {
                args[i] = reason[i + 4];
            }
            (uint256 available, uint256 required) = abi.decode(args, (uint256, uint256));
            o.short = required - available;
            vm.revertToState(snap);
            return o;
        }
        o.post = metaVifi.currency(id);
        o.ftSupplyPost = o.post.ft.totalSupply();
        o.rtSupplyPost = o.post.rt.totalSupply();
        o.coreFtPost = o.post.ft.balanceOf(address(metaVifi));
        o.poolFtDelta = o.post.ft.balanceOf(Addresses.POOL_MANAGER) - poolFtPre;
        o.navPost = metaVifi.navL();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(metaVifi) && logs[i].topics[0] == IVARQ.Contraction.selector) {
                (o.eventIn, o.eventOut) = abi.decode(logs[i].data, (uint256, uint256));
            }
        }
        vm.revertToState(snap);
    }

    /// @dev What every exit that clears must satisfy, gamma zero: the payout is the sized amount or the
    /// sized amount less the units the fallback dropped, the unexercised tokens are parked, the books close
    function _checkBooks(Outcome memory o, uint256 exitF, uint256 sized) internal {
        assertLe(o.usdcOut, sized, "the exit never pays above its sizing");
        uint256 dropped = sized - o.usdcOut;
        assertLe(dropped, 1, "the rounding costs one unit at most");
        assertEq(o.post.zR - o.pre.zR, dropped * UNIT, "the unexercised tokens park in zR");
        assertEq(o.pre.xR - o.post.xR, sized * UNIT, "the pool gave the sized amount");
        assertEq(o.rtSupplyPre - o.rtSupplyPost, o.usdcOut * UNIT, "only the exercised tokens burn");
        assertEq(o.pre.sU - o.post.sU, o.usdcOut, "the escrow falls by what was paid");
        assertEq(o.eventOut, o.usdcOut, "the event carries the paid amount");
        assertEq(o.eventIn, exitF, "the event carries the whole FT in");
        assertEq(o.rtSupplyPost, o.post.xR + o.post.zR, "the redemption supply is the pool plus the parked book");
        assertGe(o.coreFtPost, o.post.zF, "the core holds the parked fiat");
        assertEq(
            exitF,
            o.poolFtDelta + (o.ftSupplyPre - o.ftSupplyPost) + (o.post.zF - o.pre.zF),
            "the FT in goes to the pool, the burn or the parked book"
        );
    }

    function _exercise(MetaVifi metaVifi, TestSwapper sw, bytes32 id, uint256 exitF, Tally memory t) internal {
        uint256 root = _root(metaVifi, id, exitF);
        Outcome memory o = _run(metaVifi, sw, id, exitF);
        t.probes++;
        if (!o.ok) {
            t.reverts++;
            return;
        }
        _checkBooks(o, exitF, _sizedUnits(root));
        if (o.post.zR != o.pre.zR) t.fallbacks++;
    }

    function _bandR(uint256 b) internal pure returns (uint256) {
        if (b <= BAND) return b;
        uint256[TAIL_POINTS] memory tail = [uint256(64), 100, 200, 500, 1000];
        return tail[b - BAND - 1];
    }

    /// @dev Exits whose roots sit `r` wei above unit `n`, for every r of the band and the tail
    function _sweepUnit(MetaVifi metaVifi, TestSwapper sw, bytes32 id, uint256 held, uint256 n, Tally memory t)
        internal
    {
        for (uint256 b = 0; b <= BAND + TAIL_POINTS; b++) {
            uint256 f = _exitForRoot(metaVifi, id, n * UNIT + _bandR(b), held);
            if (f != 0) _exercise(metaVifi, sw, id, f, t);
        }
    }

    /// @dev Three places in the holding's range, plus the whole holding
    function _sweepHolding(MetaVifi metaVifi, TestSwapper sw, bytes32 id, uint256 held, Tally memory t) internal {
        uint256 nMax = _root(metaVifi, id, held) / UNIT;
        _sweepUnit(metaVifi, sw, id, held, nMax - 1, t);
        _sweepUnit(metaVifi, sw, id, held, nMax / 3, t);
        _sweepUnit(metaVifi, sw, id, held, nMax / 11 + 1, t);
        _exercise(metaVifi, sw, id, held, t);
    }
}

/// @notice An exact-in exit whose buy-back rounds against the exercise pays what the fiat left covers
/// instead of reverting, and one that is short by more than the bound still reverts.
/// @dev The pool's rounding leaves the exercise a few fiat wei short only when the root sits a few
/// redemption-token wei above a whole raw USDC unit and the pool is skewed hard. The tests put the root
/// there on purpose, on the real core, vpAMM and PoolManager (Base fork).
contract ContractionFallbackTest is FallbackProbe, LowRateExitFixture {
    using TransientStateLibrary for IPoolManager;

    uint256 internal constant WHOLE_OUTPUT = 2_000_000e6;
    uint256 internal constant ONE_USDC_RATE = 1e18 + 1; // the lowest rate the gate admits
    uint256 internal constant ONE_USDC_RATE_PREMIUM = 0.05e18;

    function setUp() public override(LowRateExitFixture, ForkFixture) {
        LowRateExitFixture.setUp();
    }

    /// @notice The whole output of a 2,000,000 USDC expansion at rate 5 exits in both token orders. With FT
    /// first the root is one wei above a unit and the exit pays one unit under its sizing.
    function test_contraction_fallback_paysTheWholeOutputAtARateOf5() public {
        for (uint256 i = 0; i < 2; i++) {
            bool ftFirst = i == 0;
            bytes32 id = _createInOrder(ftFirst ? "RSA" : "RSB", BRL_RATE, BRL_PREMIUM, ftFirst);
            uint256 held = _hold(id, WHOLE_OUTPUT, 1);
            uint256 root = _root(meta, id, held);
            uint256 sized = _sizedUnits(root);
            Outcome memory o = _run(meta, router, id, held);
            assertTrue(o.ok, "the whole holding exits");
            _checkBooks(o, held, sized);
            if (ftFirst) {
                assertEq(root % UNIT, 1, "the root is one wei above a unit");
                assertEq(o.usdcOut, sized - 1, "the exit pays one unit under its sizing");
                assertEq(o.post.zR - o.pre.zR, UNIT, "one unit of redemption tokens parks");
            } else {
                assertEq(o.usdcOut, sized, "the other order pays its full sizing");
                assertEq(o.post.zR, o.pre.zR, "and parks nothing");
            }
        }
    }

    /// @notice At the lowest rate the rounding reaches eight wei above a unit; every root in the band
    /// clears, pays its sizing or one unit under it, and leaves the books closed.
    function test_contraction_fallback_clearsEveryRootAboveAUnitAtARateOf1() public {
        Tally memory t;
        for (uint256 i = 0; i < 2; i++) {
            bytes32 id = _createInOrder(i == 0 ? "ONA" : "ONB", ONE_USDC_RATE, ONE_USDC_RATE_PREMIUM, i == 0);
            _sweepHolding(meta, router, id, _hold(id, WHOLE_OUTPUT, 1), t);
        }
        assertEq(t.reverts, 0, "no exit reverts");
        assertGt(t.fallbacks, 0, "the sweep reaches the fallback");
    }

    /// @dev The sweep at one rate and expansion size, in both token orders
    function _sweepRate(uint256 rate, uint256 usdcIn, string memory tag) internal {
        Tally memory t;
        for (uint256 o = 0; o < 2; o++) {
            bytes32 id = _createInOrder(string.concat(tag, vm.toString(o)), rate, rate / 20, o == 0);
            _sweepHolding(meta, router, id, _hold(id, usdcIn, 1), t);
        }
        assertEq(t.reverts, 0, "no exit reverts");
        assertGt(t.fallbacks, 0, "the sweep reaches the fallback");
    }

    /// @notice The same sweep at a rate of 2, 5 and the shipped TTD rate of 6.8, in both token orders, with
    /// a 1,000,000 (1,100,000 at a rate of 5) and a 2,000,000 USDC expansion.
    function test_contraction_fallback_clearsEveryRootAboveAUnitAtARateOf2With1MUsdc() public {
        _sweepRate(2e18, 1_000_000e6, "TWA");
    }

    function test_contraction_fallback_clearsEveryRootAboveAUnitAtARateOf2With2MUsdc() public {
        _sweepRate(2e18, WHOLE_OUTPUT, "TWB");
    }

    /// @dev A 1,100,000 USDC expansion: at exactly 1,000,000 no root in the band reaches the fallback once the
    /// root is exact, so the sweep would clear every exit without exercising it
    function test_contraction_fallback_clearsEveryRootAboveAUnitAtARateOf5With1MUsdc() public {
        _sweepRate(5e18, 1_100_000e6, "FVA");
    }

    function test_contraction_fallback_clearsEveryRootAboveAUnitAtARateOf5With2MUsdc() public {
        _sweepRate(5e18, WHOLE_OUTPUT, "FVB");
    }

    function test_contraction_fallback_clearsEveryRootAboveAUnitAtTheTtdRateWith1MUsdc() public {
        _sweepRate(TTD_RATE, 1_000_000e6, "TTA");
    }

    function test_contraction_fallback_clearsEveryRootAboveAUnitAtTheTtdRateWith2MUsdc() public {
        _sweepRate(TTD_RATE, WHOLE_OUTPUT, "TTB");
    }

    /// @dev Runs the exits of `_fallbackExit` candidates until one falls back
    function _firstFallback(bytes32 id, uint256 held) internal returns (Outcome memory o, uint256 exitF, uint256 root) {
        uint256 nMax = _root(meta, id, held) / UNIT;
        for (uint256 n = nMax - 1; n > nMax - 4; n--) {
            for (uint256 r = 1; r <= BAND; r++) {
                exitF = _exitForRoot(meta, id, n * UNIT + r, held);
                if (exitF == 0) continue;
                o = _run(meta, router, id, exitF);
                if (o.ok && o.post.zR != o.pre.zR) return (o, exitF, _root(meta, id, exitF));
            }
        }
        revert("no exit fell back");
    }

    /// @notice A fallback exit parks the unexercised unit of redemption tokens in `zR` and the fiat left in
    /// `zF`, and every book closes at lock close.
    function test_contraction_fallback_parksTheUnexercisedUnit() public {
        bytes32 id = _createInOrder("PKA", ONE_USDC_RATE, ONE_USDC_RATE_PREMIUM, true);
        uint256 held = _hold(id, WHOLE_OUTPUT, 1);
        (Outcome memory o, uint256 exitF, uint256 root) = _firstFallback(id, held);
        _checkBooks(o, exitF, _sizedUnits(root));
        assertEq(o.post.zR - o.pre.zR, UNIT, "one unit of redemption tokens parked");
        assertEq(_sizedUnits(root) - o.usdcOut, 1, "the exit paid one unit under its sizing");
        assertGt(o.post.zF, o.pre.zF, "the fiat left over parked");
    }

    /// @notice The fee, the vault and Guarantor books and the escrow carry the redeemed amount, not the sized
    /// one, and the event carries the net payout.
    function test_contraction_fallback_booksTheRedeemedAmountWithAFee() public {
        exitGamma = 0.003e18;
        bytes32 id = _createInOrder("FEE", ONE_USDC_RATE, ONE_USDC_RATE_PREMIUM, true);
        uint256 held = _hold(id, WHOLE_OUTPUT, 1);
        (Outcome memory o, uint256 exitF, uint256 root) = _firstFallback(id, held);
        uint256 redeemed = _sizedUnits(root) - (o.post.zR - o.pre.zR) / UNIT;
        uint256 fee = Math.mulDiv(redeemed, exitGamma, 1e18, Math.Rounding.Ceil);
        assertEq(o.post.zR - o.pre.zR, UNIT, "one unit parked");
        assertEq(o.usdcOut, redeemed - fee, "the payout is the redeemed amount net of the fee");
        assertEq(o.eventOut, o.usdcOut, "the event carries the net payout");
        assertEq(o.eventIn, exitF, "and the whole FT in");
        assertEq(o.pre.sU - o.post.sU, redeemed, "the escrow falls by the redeemed amount");
        assertEq((o.post.qU - o.pre.qU) + (o.post.bU - o.pre.bU), fee, "the fee books to the vault and Guarantors");
        assertEq(o.rtSupplyPost, o.post.xR + o.post.zR, "the redemption supply is the pool plus the parked book");
    }

    /// @notice The fee is taken on the redeemed amount, not on the amount the exit was sized for, in a state
    /// where the two fees differ.
    /// @dev At a fee of 5% the fee on n units is n / 20 rounded up, so a sized count of 20q + 1 pays a fee of
    /// q + 1 while the 20q units a fallback redeems pay q.
    function test_contraction_fallback_takesTheFeeOnTheRedeemedAmountNotTheSizedOne() public {
        exitGamma = 0.05e18;
        bytes32 id = _createInOrder("FE2", ONE_USDC_RATE, ONE_USDC_RATE_PREMIUM, true);
        uint256 held = _hold(id, WHOLE_OUTPUT, 1);
        uint256 nMax = _root(meta, id, held) / UNIT;
        uint256 firstN = nMax - 1 - ((nMax - 2) % 20); // the largest count below nMax that is 1 modulo 20
        bool found;
        for (uint256 k = 0; k < 10 && !found; k++) {
            found = _checkFeeAtCount(id, held, firstN - 20 * k);
        }
        assertTrue(found, "a fallback exit whose two fees differ was found");
    }

    /// @dev Looks for a fallback exit sized at `n` units and checks its fee; false when none falls back there
    function _checkFeeAtCount(bytes32 id, uint256 held, uint256 n) internal returns (bool) {
        for (uint256 r = 1; r <= 24; r++) {
            uint256 exitF = _exitForRoot(meta, id, n * UNIT + r, held);
            if (exitF == 0) continue;
            uint256 sized = _sizedUnits(_root(meta, id, exitF));
            if (sized % 20 != 1) continue;
            Outcome memory o = _run(meta, router, id, exitF);
            if (!o.ok || o.post.zR - o.pre.zR != UNIT) continue;
            uint256 redeemed = sized - 1;
            uint256 feeRedeemed = Math.mulDiv(redeemed, exitGamma, 1e18, Math.Rounding.Ceil);
            assertTrue(feeRedeemed != Math.mulDiv(sized, exitGamma, 1e18, Math.Rounding.Ceil), "the fees differ");
            assertEq(o.usdcOut, redeemed - feeRedeemed, "the payout is net of the fee on the redeemed amount");
            assertEq(o.eventOut, o.usdcOut, "the event carries it");
            assertEq(o.pre.sU - o.post.sU, redeemed, "the escrow falls by the redeemed amount");
            assertEq((o.post.qU - o.pre.qU) + (o.post.bU - o.pre.bU), feeRedeemed, "and the fee books are that fee");
            return true;
        }
        return false;
    }

    /// @notice The nav moves by the same amount, to within one raw unit, whether the exit falls back or
    /// the same units are bought and exercised in full.
    /// @dev The control exits the size that sizes the same exercised units with no rounding to cover.
    function test_contraction_fallback_leavesTheNavWithinOneUnitOfAFullExercise() public {
        bytes32 id = _createInOrder("NAV", ONE_USDC_RATE, ONE_USDC_RATE_PREMIUM, true);
        uint256 held = _hold(id, WHOLE_OUTPUT, 1);
        (Outcome memory o, uint256 exitF, uint256 root) = _firstFallback(id, held);
        uint256 control = _exitForRoot(meta, id, (root / UNIT - 1) * UNIT + 5_000, held);
        Outcome memory c = _run(meta, router, id, control);
        assertTrue(c.ok, "the control exits");
        assertEq(c.post.zR, c.pre.zR, "and falls back on nothing");
        assertEq(c.usdcOut, o.usdcOut, "it pays the same USDC");
        int256 navMoved = int256(o.navPre) - int256(o.navPost);
        int256 controlMoved = int256(c.navPre) - int256(c.navPost);
        emit log_named_int("nav moved by the fallback exit", navMoved);
        emit log_named_int("nav moved by the control exit", controlMoved);
        emit log_named_uint("fallback exitF", exitF);
        assertApproxEqAbs(navMoved, controlMoved, 1, "the nav differs by at most one raw unit");
    }

    /// @notice A dust exit buys nothing: no swap, nothing burns, all of it parks in `zF`.
    function test_contraction_fallback_leavesADustExitUnchanged() public {
        bytes32 id = _createInOrder("DST", BRL_RATE, BRL_PREMIUM, true);
        _hold(id, 20_000e6, 1);
        uint256 dust = 1e12;
        assertEq(_sizedUnits(_root(meta, id, dust)), 0, "the exit sizes to nothing");
        Outcome memory o = _run(meta, router, id, dust);
        assertTrue(o.ok, "the dust exit clears");
        _checkBooks(o, dust, 0);
        assertEq(o.usdcOut, 0, "it pays nothing");
        assertEq(o.post.zF - o.pre.zF, dust, "and parks all of it");
        assertEq(o.post.zR, o.pre.zR, "no redemption tokens park");
        assertEq(o.poolFtDelta, 0, "the pool is not touched");
    }

    /// @notice The exact-out exit is unchanged: it pays the USDC asked for, buys and exercises exactly that many
    /// dollars of redemption token and parks none.
    function test_contraction_fallback_leavesTheExactOutExitUnchanged() public {
        bytes32 id = _createInOrder("OUT", ONE_USDC_RATE, ONE_USDC_RATE_PREMIUM, true);
        _hold(id, WHOLE_OUTPUT, 1);
        DataTypes.Currency memory pre = meta.currency(id);
        uint256 rtSupplyPre = pre.rt.totalSupply();
        address to = makeAddr("exactOut");
        uint256 asked = 1_000e6;
        router.contract_(id, int256(asked), to);
        DataTypes.Currency memory post = meta.currency(id);
        assertEq(IERC20(Addresses.USDC).balanceOf(to), asked, "the recipient gets exactly the target");
        assertEq(post.zR, pre.zR, "no redemption tokens park");
        assertEq(
            rtSupplyPre - post.rt.totalSupply(),
            asked * UNIT,
            "it exercises exactly the target dollars of redemption token"
        );
        assertEq(pre.xR - post.xR, asked * UNIT, "and buys exactly those from the pool");
        assertEq(pre.sU - post.sU, asked, "the escrow falls by the target");
        assertEq(post.rt.totalSupply(), post.xR + post.zR, "the redemption supply is the pool plus the parked book");
    }

    /// @notice Across rate, expansion size, token order and root, an exact-in exit never reverts, and pays
    /// its sizing or one unit under it with the unexercised unit parked.
    /// @dev The rate is drawn from four decades (1 to 5, 5 to 50, 50 to 500, 500 to 5,000) so the low rates,
    /// where the rounding bites, are not a thin slice. Each run sweeps the roots one to twelve wei above a unit
    /// at three places in the holding, six random sizes and the whole holding; a run admits a currency on the
    /// fork, so the runs are capped at 64.
    /// forge-config: default.fuzz.runs = 64
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 64
    /// forge-config: nightly.fuzz.runs = 256
    function test_fuzz_contraction_fallback_neverRevertsAndPaysTheSizing(
        uint256 decade,
        uint256 rateSeed,
        uint256 usdcSeed,
        uint256 sizeSeed,
        bool ftIsCurrency0
    ) public {
        uint256[4] memory base = [uint256(1e18 + 1), 5e18, 50e18, 500e18];
        uint256[4] memory span = [uint256(4e18 - 1), 45e18, 450e18, 4_500e18];
        decade = bound(decade, 0, 3);
        uint256 rate = base[decade] + bound(rateSeed, 0, span[decade]);
        uint256 usdcIn = bound(usdcSeed, 100_000e6, WHOLE_OUTPUT);
        bytes32 id = _createInOrder("FZF", rate, rate / 20, ftIsCurrency0);
        uint256 held = _hold(id, usdcIn, 1);
        Tally memory t;
        uint256 nMax = _root(meta, id, held) / UNIT;
        for (uint256 k = 1; k <= 3; k++) {
            uint256 n = k == 1 ? nMax - 1 : (k == 2 ? nMax / 3 : bound(sizeSeed, 1, nMax - 1));
            for (uint256 r = 0; r <= 12; r++) {
                uint256 f = _exitForRoot(meta, id, n * UNIT + r, held);
                if (f != 0) _exercise(meta, router, id, f, t);
            }
        }
        for (uint256 i = 0; i < 6; i++) {
            _exercise(meta, router, id, bound(uint256(keccak256(abi.encode(sizeSeed, i))), 1, held), t);
        }
        _exercise(meta, router, id, held, t);
        assertEq(t.reverts, 0, "no exit reverts");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:*/
    /*                   The caller's minimum output                  */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    bytes4 internal constant V4_TOO_LITTLE_RECEIVED = bytes4(keccak256("V4TooLittleReceived(uint256,uint256)"));
    bytes4 internal constant ERC20_INSUFFICIENT_BALANCE =
        bytes4(keccak256("ERC20InsufficientBalance(address,uint256,uint256)"));
    uint8 internal constant V4_SWAP = 0x10;

    /// @dev The deployed router's four-field shape of an exact-in path swap
    struct ExactInputParams {
        V4Currency currencyIn;
        PathKey[] path;
        uint128 amountIn;
        uint128 amountOutMinimum;
    }

    address internal alice = makeAddr("alice");

    /// @dev A fallback exit of FT in a state at a rate of 1, with the FT it needs moved from the test router
    /// to `holder`. Returns the size and the USDC its sizing gives; the fallback pays one unit less
    function _fallbackExitFor(address holder) internal returns (bytes32 id, uint256 exitF, uint256 sized) {
        id = _createInOrder("MIN", ONE_USDC_RATE, ONE_USDC_RATE_PREMIUM, true);
        uint256 held = _hold(id, WHOLE_OUTPUT, 1);
        Outcome memory o;
        uint256 root;
        (o, exitF, root) = _firstFallback(id, held);
        sized = _sizedUnits(root);
        assertEq(o.usdcOut, sized - 1, "the exit falls back by one unit");
        vm.prank(address(router));
        IERC20(address(o.pre.ft)).transfer(holder, exitF);
    }

    /// @dev One exact-in swap of FT for USDC on the VARQ pool through the deployed Universal Router, with
    /// the minimum output both on the swap and on the take. Settled first, the FT is paid in before the
    /// swap, the route the integrator notes give; swap first, it is settled after the swap
    function urExit(bytes32 id, uint256 exitF, uint256 minOut, bool settleFirst) external returns (uint256 received) {
        DataTypes.Currency memory c = meta.currency(id);
        PathKey[] memory path = new PathKey[](1);
        path[0] = PathKey({
            intermediateCurrency: V4Currency.wrap(Addresses.USDC),
            fee: c.varqKey.fee,
            tickSpacing: c.varqKey.tickSpacing,
            hooks: c.varqKey.hooks,
            hookData: ""
        });
        V4Currency cIn = V4Currency.wrap(address(c.ft));
        bytes memory swap = abi.encode(
            ExactInputParams({currencyIn: cIn, path: path, amountIn: uint128(exitF), amountOutMinimum: uint128(minOut)})
        );
        bytes[] memory params = new bytes[](3);
        bytes memory actions;
        if (settleFirst) {
            actions = abi.encodePacked(uint8(Actions.SETTLE), uint8(Actions.SWAP_EXACT_IN), uint8(Actions.TAKE_ALL));
            params[0] = abi.encode(cIn, exitF, true);
            params[1] = swap;
        } else {
            actions = abi.encodePacked(uint8(Actions.SWAP_EXACT_IN), uint8(Actions.SETTLE_ALL), uint8(Actions.TAKE_ALL));
            params[0] = swap;
            params[1] = abi.encode(cIn, exitF);
        }
        params[2] = abi.encode(V4Currency.wrap(Addresses.USDC), minOut);
        bytes[] memory inputs = new bytes[](1);
        inputs[0] = abi.encode(actions, params);
        uint256 before = IERC20(Addresses.USDC).balanceOf(alice);
        vm.prank(alice);
        IUniversalRouter(Addresses.UNIVERSAL_ROUTER).execute(abi.encodePacked(V4_SWAP), inputs, block.timestamp);
        received = IERC20(Addresses.USDC).balanceOf(alice) - before;
    }

    /// @dev `urExit` in a snapshot: whether it cleared, what it paid, and the revert data
    function _ur(bytes32 id, uint256 exitF, bool settleFirst)
        internal
        returns (bool ok, uint256 received, bytes memory err)
    {
        uint256 snap = vm.snapshotState();
        bytes memory ret;
        (ok, ret) = address(this).call(abi.encodeCall(this.urExit, (id, exitF, 0, settleFirst)));
        if (ok) received = abi.decode(ret, (uint256));
        else err = ret;
        vm.revertToState(snap);
    }

    function _contains(bytes memory data, bytes4 selector) internal pure returns (bool) {
        for (uint256 i = 0; i + 4 <= data.length; i++) {
            if (bytes4(abi.encodePacked(data[i], data[i + 1], data[i + 2], data[i + 3])) == selector) return true;
        }
        return false;
    }

    function _approveThroughPermit2(address token) internal {
        vm.startPrank(alice);
        IERC20(token).approve(Addresses.PERMIT2, type(uint256).max);
        IAllowanceTransfer(Addresses.PERMIT2)
            .approve(token, Addresses.UNIVERSAL_ROUTER, type(uint160).max, uint48(block.timestamp + 1 days));
        vm.stopPrank();
    }

    /// @dev The two arguments of a `V4TooLittleReceived` revert, decoded from calldata so the selector can be
    /// skipped
    function tooLittleReceived(bytes calldata refusal) external pure returns (uint256 minimum, uint256 received) {
        (minimum, received) = abi.decode(refusal[4:], (uint256, uint256));
    }

    /// @notice A hook-routed exit through the Universal Router that falls back pays one unit under its
    /// sizing, so a minimum set at the sizing refuses it, with the router naming the amount the fallback
    /// paid, and a minimum one unit lower lets it through.
    /// @dev The router checks the minimum on the output the VARQ hook returns, after the core has settled
    /// the exit, so the check sees the paid amount, not the sized one. The FT is settled before the swap.
    function test_contraction_fallback_universalRouterRefusesAnExitBelowItsMinimum() public {
        (bytes32 id, uint256 exitF, uint256 sized) = _fallbackExitFor(alice);
        _approveThroughPermit2(address(meta.currency(id).ft));

        (bool ok, bytes memory refusal) = address(this).call(abi.encodeCall(this.urExit, (id, exitF, sized, true)));
        assertFalse(ok, "a minimum at the sizing refuses the fallback exit");
        assertEq(bytes4(refusal), V4_TOO_LITTLE_RECEIVED, "on the router's minimum output");
        (uint256 minimum, uint256 received) = this.tooLittleReceived(refusal);
        assertEq(minimum, sized, "the router names the caller's minimum");
        assertEq(received, sized - 1, "and the amount the fallback pays");

        assertEq(
            this.urExit(id, exitF, sized - 1, true),
            sized - 1,
            "a minimum one unit lower lets it through at the paid amount"
        );
    }

    /// @notice A hook-routed FT sale that settles after the swap reverts exactly when its FT is above what the
    /// PoolManager holds, and the same sale settled first clears.
    /// @dev The hook takes the swap's input out of the PoolManager before the router settles it, which the
    /// integrator notes tell routers to avoid. It is the same on the base and on the fix: the exit's own
    /// payment to the PoolManager comes after the callback on both.
    function test_contraction_fallback_aSwapFirstRouteFailsAboveThePoolManagersFt() public {
        bytes32 id = _createInOrder("SWF", ONE_USDC_RATE, ONE_USDC_RATE_PREMIUM, true);
        uint256 held = _hold(id, WHOLE_OUTPUT, 1);
        uint256 poolFt = meta.currency(id).ft.balanceOf(Addresses.POOL_MANAGER);
        assertLt(poolFt, held, "the expansion left the manager less FT than the holding");
        address ft = address(meta.currency(id).ft);
        vm.prank(address(router));
        IERC20(ft).transfer(alice, held);
        _approveThroughPermit2(ft);

        (bool okAt,,) = _ur(id, poolFt, false);
        assertTrue(okAt, "a sale of exactly the manager's FT clears when settled after the swap");
        (bool okOver,, bytes memory err) = _ur(id, poolFt + 1, false);
        assertFalse(okOver, "one wei more reverts");
        assertTrue(_contains(err, ERC20_INSUFFICIENT_BALANCE), "on the token's balance check");
        (bool okFirst, uint256 paid,) = _ur(id, poolFt + 1, true);
        assertTrue(okFirst, "the same sale settled first clears");
        assertGt(paid, 0, "and pays");
    }

    /// @notice Inside the caller's callback the redemption is already booked and the core's two PoolManager
    /// deltas are still open: it owes the FT for the buy-back and is owed the redemption tokens.
    /// @dev Pins the order of the exit: swap, book, callback, settle. Booked after the callback or settled
    /// before it, the callback would see the pre-exit escrow or two closed deltas.
    function test_contraction_fallback_booksBeforeTheCallbackAndSettlesAfterIt() public {
        bytes32 id = _createInOrder("ORD", BRL_RATE, BRL_PREMIUM, true);
        uint256 held = _hold(id, 200_000e6, 1);
        _assertCallbackWindow(id, held / 3, false);
    }

    /// @notice The same window holds for an exit that falls back, with the escrow already at the paid amount.
    function test_contraction_fallback_booksThePaidAmountBeforeTheCallbackOfAFallbackExit() public {
        bytes32 id = _createInOrder("ORF", ONE_USDC_RATE, ONE_USDC_RATE_PREMIUM, true);
        uint256 held = _hold(id, WHOLE_OUTPUT, 1);
        (, uint256 exitF,) = _firstFallback(id, held);
        _assertCallbackWindow(id, exitF, true);
    }

    DataTypes.Currency internal windowSeen;
    int256 internal windowFtDelta;
    int256 internal windowRtDelta;

    /// @dev Called from inside the exit's callback: what the core's books and PoolManager deltas look like then
    function recordWindow(bytes32 id) external {
        DataTypes.Currency memory c = meta.currency(id);
        windowSeen = c;
        IPoolManager pm = IPoolManager(Addresses.POOL_MANAGER);
        windowFtDelta = pm.currencyDelta(address(meta), V4Currency.wrap(address(c.ft)));
        windowRtDelta = pm.currencyDelta(address(meta), V4Currency.wrap(address(c.rt)));
    }

    function _assertCallbackWindow(bytes32 id, uint256 exitF, bool expectFallback) internal {
        ReentrantCoreCaller probe = new ReentrantCoreCaller(Addresses.POOL_MANAGER, address(meta));
        DataTypes.Currency memory pre = meta.currency(id);
        vm.prank(address(router));
        IERC20(address(pre.ft)).transfer(address(probe), exitF);
        probe.arm(address(this), abi.encodeCall(this.recordWindow, (id)));
        probe.contract_(id, -int256(exitF), makeAddr("windowTo"));
        assertTrue(probe.succeeded(), "the recorder ran inside the callback");
        DataTypes.Currency memory post = meta.currency(id);
        assertEq(post.zR != pre.zR, expectFallback, "the exit falls back as the test expects");
        assertLt(post.sU, pre.sU, "the exit redeems something");
        assertEq(windowSeen.sU, post.sU, "the escrow is booked before the callback, at the paid amount");
        assertLt(windowFtDelta, 0, "the core owes the PoolManager the FT of the buy-back inside the callback");
        assertGt(windowRtDelta, 0, "and is owed the redemption tokens");
        assertEq(windowSeen.xR, pre.xR, "the pool ledger is written after the callback");
    }

    /// @notice A direct call of the core from a contract inside a lock has no minimum: the core pays the
    /// fallback amount and returns it, so a caller that wants a floor compares the return value itself.
    function test_contraction_fallback_aDirectCoreCallHasNoMinimumAndReturnsThePaidAmount() public {
        CoreCaller caller = new CoreCaller(Addresses.POOL_MANAGER, address(meta));
        (bytes32 id, uint256 exitF, uint256 sized) = _fallbackExitFor(address(caller));
        address to = makeAddr("directTo");
        (uint256 ftIn, uint256 usdcOut) = caller.contractIO(id, -int256(exitF), to);
        assertEq(ftIn, exitF, "the whole FT in is taken");
        assertEq(usdcOut, sized - 1, "the call pays one unit under the sizing and does not revert");
        assertEq(IERC20(Addresses.USDC).balanceOf(to), usdcOut, "and the return value is what the recipient got");
    }
}
