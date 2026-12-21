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
import {VpammReads} from "test/utils/VpammReads.sol";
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
        return VpammReads.reserves(c.vpammKey, c.ftIsCurrency0);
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

    /// @dev The fee rate the currencies under test were admitted with, WAD
    function _gamma() internal view virtual returns (uint256);

    /// @dev What every exit that clears must satisfy: the redeemed amount is the sized amount or the sized amount
    /// less the units the fallback dropped, the fee is taken on it and rounded up, the unexercised tokens are
    /// parked, the books close
    function _checkBooks(Outcome memory o, uint256 exitF, uint256 sized) internal {
        uint256 parked = o.post.zR - o.pre.zR;
        assertEq(parked % UNIT, 0, "the parked redemption tokens are whole units");
        uint256 dropped = parked / UNIT;
        assertLe(dropped, 1, "the rounding costs one unit at most");
        assertLe(dropped, sized, "the fallback drops no more than the sizing");
        uint256 redeemed = sized - dropped;
        uint256 fee = Math.mulDiv(redeemed, _gamma(), 1e18, Math.Rounding.Ceil);
        assertEq(o.usdcOut, redeemed - fee, "the payout is the redeemed amount net of the fee");
        assertEq(o.pre.xR - o.post.xR, sized * UNIT, "the pool gave the sized amount");
        assertEq(o.rtSupplyPre - o.rtSupplyPost, redeemed * UNIT, "only the exercised tokens burn");
        assertEq(o.pre.sU - o.post.sU, redeemed, "the escrow falls by the redeemed amount");
        assertEq((o.post.qU - o.pre.qU) + (o.post.bU - o.pre.bU), fee, "the fee books to the vault and Guarantors");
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

/// @notice An exact-in exit pays its sizing in full: the vpAMM prices exactly, so the buy-back's rounding never
/// leaves the exercise short and no exit falls back to a smaller exercise.
/// @dev Under the v4 curve the pool's rounding left the exercise a few fiat wei short when the root sat a few
/// redemption-token wei above a whole raw USDC unit, and the exit then paid one unit less. The tests keep putting
/// the root there on purpose, on the real core, vpAMM and PoolManager (Base fork), and now require that nothing
/// falls back.
contract ContractionFallbackTest is FallbackProbe, LowRateExitFixture {
    using TransientStateLibrary for IPoolManager;

    uint256 internal constant WHOLE_OUTPUT = 2_000_000e6;
    uint256 internal constant ONE_USDC_RATE = 1e18 + 1; // the lowest rate the gate admits
    uint256 internal constant ONE_USDC_RATE_PREMIUM = 0.05e18;
    uint256 internal constant SWEEP_GAMMA = 0.002e18; // 20 bps

    function setUp() public override(LowRateExitFixture, ForkFixture) {
        LowRateExitFixture.setUp();
    }

    function _gamma() internal view override returns (uint256) {
        return exitGamma;
    }

    /// @notice The whole output of a 2,000,000 USDC expansion at rate 5 exits in both token orders, each paying
    /// its full sizing and parking nothing.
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
            assertEq(o.usdcOut, sized, "the exit pays its full sizing");
            assertEq(o.post.zR, o.pre.zR, "and parks nothing");
        }
    }

    /// @notice At the lowest rate, every root in the band clears, pays its sizing and leaves the books closed.
    function test_contraction_fallback_clearsEveryRootAboveAUnitAtARateOf1() public {
        Tally memory t;
        for (uint256 i = 0; i < 2; i++) {
            bytes32 id = _createInOrder(i == 0 ? "ONA" : "ONB", ONE_USDC_RATE, ONE_USDC_RATE_PREMIUM, i == 0);
            _sweepHolding(meta, router, id, _hold(id, WHOLE_OUTPUT, 1), t);
        }
        assertEq(t.reverts, 0, "no exit reverts");
        assertGt(t.probes, 0, "the sweep ran");
        assertEq(t.fallbacks, 0, "and no exit falls back");
    }

    /// @dev The sweep at one rate and expansion size, in both token orders
    function _sweepRate(uint256 rate, uint256 usdcIn, string memory tag) internal {
        Tally memory t;
        for (uint256 o = 0; o < 2; o++) {
            bytes32 id = _createInOrder(string.concat(tag, vm.toString(o)), rate, rate / 20, o == 0);
            _sweepHolding(meta, router, id, _hold(id, usdcIn, 1), t);
        }
        assertEq(t.reverts, 0, "no exit reverts");
        assertGt(t.probes, 0, "the sweep ran");
        assertEq(t.fallbacks, 0, "and no exit falls back");
    }

    /// @notice The same sweep at a rate of 2, 5 and the shipped TTD rate of 6.8, in both token orders, with
    /// a 1,000,000 (1,100,000 at a rate of 5) and a 2,000,000 USDC expansion.
    function test_contraction_fallback_clearsEveryRootAboveAUnitAtARateOf2With1MUsdc() public {
        _sweepRate(2e18, 1_000_000e6, "TWA");
    }

    function test_contraction_fallback_clearsEveryRootAboveAUnitAtARateOf2With2MUsdc() public {
        _sweepRate(2e18, WHOLE_OUTPUT, "TWB");
    }

    /// @dev A 1,100,000 USDC expansion, a size that kept the sweep inside the pool's range at a rate of 5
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

    /// @notice The same sweeps at the fee rate of 20 bps: every exit still clears and pays its sizing less the fee
    /// rounded up on the redeemed amount, and the fee books close.
    function test_contraction_fallback_clearsEveryRootAboveAUnitAtARateOf5With20BpsFee() public {
        exitGamma = SWEEP_GAMMA;
        _sweepRate(5e18, 1_100_000e6, "FGA");
    }

    function test_contraction_fallback_clearsEveryRootAboveAUnitAtTheTtdRateWith20BpsFee() public {
        exitGamma = SWEEP_GAMMA;
        _sweepRate(TTD_RATE, 1_000_000e6, "FGB");
    }

    function test_contraction_fallback_clearsEveryRootAboveAUnitAtARateOf1With20BpsFee() public {
        exitGamma = SWEEP_GAMMA;
        Tally memory t;
        for (uint256 i = 0; i < 2; i++) {
            bytes32 id = _createInOrder(i == 0 ? "FGC" : "FGD", ONE_USDC_RATE, ONE_USDC_RATE_PREMIUM, i == 0);
            _sweepHolding(meta, router, id, _hold(id, WHOLE_OUTPUT, 1), t);
        }
        assertEq(t.reverts, 0, "no exit reverts");
        assertGt(t.probes, 0, "the sweep ran");
        assertEq(t.fallbacks, 0, "and no exit falls back");
    }

    /// @dev An exit of nearly the whole holding that sizes a few thousand redemption-token wei above a whole
    /// unit: it clears, pays its sizing and parks no redemption tokens
    function _anExit(bytes32 id, uint256 held) internal returns (Outcome memory o, uint256 exitF, uint256 root) {
        uint256 nMax = _root(meta, id, held) / UNIT;
        exitF = _exitForRoot(meta, id, (nMax - 1) * UNIT + 5_000, held);
        o = _run(meta, router, id, exitF);
        assertTrue(o.ok, "the exit clears");
        assertEq(o.post.zR, o.pre.zR, "and parks no redemption tokens");
        root = _root(meta, id, exitF);
        uint256 sized = _sizedUnits(root);
        assertEq(o.usdcOut, sized - Math.mulDiv(sized, exitGamma, 1e18, Math.Rounding.Ceil), "it pays its full sizing");
    }

    /// @notice An exit parks the fiat left over in `zF` and no redemption tokens, and every book closes at lock
    /// close.
    function test_contraction_fallback_parksTheUnexercisedUnit() public {
        bytes32 id = _createInOrder("PKA", ONE_USDC_RATE, ONE_USDC_RATE_PREMIUM, true);
        uint256 held = _hold(id, WHOLE_OUTPUT, 1);
        (Outcome memory o, uint256 exitF, uint256 root) = _anExit(id, held);
        _checkBooks(o, exitF, _sizedUnits(root));
        assertEq(o.post.zR, o.pre.zR, "no redemption tokens parked");
        assertGe(o.post.zF, o.pre.zF, "and the fiat left over parked");
    }

    /// @notice The fee, the vault and Guarantor books and the escrow carry the redeemed amount, which is the
    /// sized one, and the event carries the net payout.
    function test_contraction_fallback_booksTheRedeemedAmountWithAFee() public {
        exitGamma = 0.003e18;
        bytes32 id = _createInOrder("FEE", ONE_USDC_RATE, ONE_USDC_RATE_PREMIUM, true);
        uint256 held = _hold(id, WHOLE_OUTPUT, 1);
        (Outcome memory o, uint256 exitF, uint256 root) = _anExit(id, held);
        uint256 redeemed = _sizedUnits(root);
        uint256 fee = Math.mulDiv(redeemed, exitGamma, 1e18, Math.Rounding.Ceil);
        assertEq(o.post.zR, o.pre.zR, "nothing parked");
        assertEq(o.usdcOut, redeemed - fee, "the payout is the redeemed amount net of the fee");
        assertEq(o.eventOut, o.usdcOut, "the event carries the net payout");
        assertEq(o.eventIn, exitF, "and the whole FT in");
        assertEq(o.pre.sU - o.post.sU, redeemed, "the escrow falls by the redeemed amount");
        assertEq((o.post.qU - o.pre.qU) + (o.post.bU - o.pre.bU), fee, "the fee books to the vault and Guarantors");
        assertEq(o.rtSupplyPost, o.post.xR + o.post.zR, "the redemption supply is the pool plus the parked book");
    }

    /// @notice The fee is taken on the redeemed amount, which is the amount the exit was sized for, at a count whose
    /// fee rounds up.
    /// @dev At a fee of 5% the fee on n units is n / 20 rounded up, so a sized count of 20q + 1 pays a fee of q + 1.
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
        assertTrue(found, "an exit whose count rounds its fee up was found");
    }

    /// @dev Looks for an exit sized at `n` units and checks its fee; false when none sizes to a count of 1 modulo 20
    function _checkFeeAtCount(bytes32 id, uint256 held, uint256 n) internal returns (bool) {
        for (uint256 r = 1; r <= 24; r++) {
            uint256 exitF = _exitForRoot(meta, id, n * UNIT + r, held);
            if (exitF == 0) continue;
            uint256 sized = _sizedUnits(_root(meta, id, exitF));
            if (sized % 20 != 1) continue;
            Outcome memory o = _run(meta, router, id, exitF);
            if (!o.ok) continue;
            uint256 fee = Math.mulDiv(sized, exitGamma, 1e18, Math.Rounding.Ceil);
            assertEq(fee, sized / 20 + 1, "the fee rounds up");
            assertEq(o.post.zR, o.pre.zR, "nothing parked");
            assertEq(o.usdcOut, sized - fee, "the payout is net of the fee on the redeemed amount");
            assertEq(o.eventOut, o.usdcOut, "the event carries it");
            assertEq(o.pre.sU - o.post.sU, sized, "the escrow falls by the redeemed amount");
            assertEq((o.post.qU - o.pre.qU) + (o.post.bU - o.pre.bU), fee, "and the fee books are that fee");
            return true;
        }
        return false;
    }

    /// @notice The nav moves by the same amount, to within one raw unit, for two exits that size to the same units
    /// and differ only in the redemption-token wei above the unit.
    function test_contraction_fallback_leavesTheNavWithinOneUnitOfAFullExercise() public {
        bytes32 id = _createInOrder("NAV", ONE_USDC_RATE, ONE_USDC_RATE_PREMIUM, true);
        uint256 held = _hold(id, WHOLE_OUTPUT, 1);
        (Outcome memory o, uint256 exitF, uint256 root) = _anExit(id, held);
        uint256 control = _exitForRoot(meta, id, (root / UNIT) * UNIT + 9_000, held);
        Outcome memory c = _run(meta, router, id, control);
        assertTrue(c.ok, "the control exits");
        assertEq(c.post.zR, c.pre.zR, "and parks nothing");
        assertEq(c.usdcOut, o.usdcOut, "it pays the same USDC");
        int256 navMoved = int256(o.navPre) - int256(o.navPost);
        int256 controlMoved = int256(c.navPre) - int256(c.navPost);
        emit log_named_int("nav moved by the exit", navMoved);
        emit log_named_int("nav moved by the control exit", controlMoved);
        emit log_named_uint("exitF", exitF);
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

    /// @notice Across rate, fee rate, expansion size, token order and root, an exact-in exit never reverts, pays
    /// its sizing less the fee, and never falls back to a smaller exercise.
    /// @dev The rate is drawn from four decades (1 to 5, 5 to 50, 50 to 500, 500 to 5,000) so the low rates,
    /// where the rounding bites, are not a thin slice. Each run sweeps the roots one to twelve wei above a unit
    /// at three places in the holding, six random sizes and the whole holding; a run admits a currency on the
    /// fork, so the pr and ci runs are capped at 64.
    /// @dev Unoptimized, 64 runs took 22.3 seconds, so the default profile is capped at 16.
    /// forge-config: default.fuzz.runs = 16
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 64
    /// forge-config: nightly.fuzz.runs = 256
    function test_fuzz_contraction_fallback_neverRevertsAndPaysTheSizing(
        uint256 decade,
        uint256 rateSeed,
        uint256 usdcSeed,
        uint256 sizeSeed,
        uint256 gammaSeed,
        bool ftIsCurrency0
    ) public {
        exitGamma = bound(gammaSeed, 0, MAX_GAMMA);
        uint256 rate = _fuzzRate(decade, rateSeed);
        _fuzzSweep(rate, bound(usdcSeed, 100_000e6, WHOLE_OUTPUT), sizeSeed, ftIsCurrency0);
    }

    /// @dev A rate drawn from the decade `decade` (1 to 5, 5 to 50, 50 to 500, 500 to 5,000)
    function _fuzzRate(uint256 decade, uint256 rateSeed) internal pure returns (uint256) {
        uint256[4] memory base = [uint256(1e18 + 1), 5e18, 50e18, 500e18];
        uint256[4] memory span = [uint256(4e18 - 1), 45e18, 450e18, 4_500e18];
        decade = bound(decade, 0, 3);
        return base[decade] + bound(rateSeed, 0, span[decade]);
    }

    /// @dev The fuzz's exits on one currency: the roots one to twelve wei above a unit at three places, six sized
    /// from the seed and the whole holding, none of which may revert or fall back
    function _fuzzSweep(uint256 rate, uint256 usdcIn, uint256 sizeSeed, bool ftIsCurrency0) internal {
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
        assertEq(t.fallbacks, 0, "and none falls back to a smaller exercise");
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

    /// @dev An exit of FT in a state at a rate of 1, with the FT it needs moved from the test router
    /// to `holder`. Returns the size and the USDC its sizing gives, which the exit pays in full
    function _exitFor(address holder) internal returns (bytes32 id, uint256 exitF, uint256 sized) {
        id = _createInOrder("MIN", ONE_USDC_RATE, ONE_USDC_RATE_PREMIUM, true);
        uint256 held = _hold(id, WHOLE_OUTPUT, 1);
        Outcome memory o;
        uint256 root;
        (o, exitF, root) = _anExit(id, held);
        sized = _sizedUnits(root);
        assertEq(o.usdcOut, sized, "the exit pays its full sizing");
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

    /// @notice A hook-routed exit through the Universal Router pays its sizing, so a minimum one unit above the
    /// sizing refuses it, with the router naming the amount the exit paid, and a minimum at the sizing lets it
    /// through.
    /// @dev The router checks the minimum on the output the VARQ hook returns, after the core has settled
    /// the exit, so the check sees the paid amount. The FT is settled before the swap.
    function test_contraction_fallback_universalRouterRefusesAnExitBelowItsMinimum() public {
        (bytes32 id, uint256 exitF, uint256 sized) = _exitFor(alice);
        _approveThroughPermit2(address(meta.currency(id).ft));

        (bool ok, bytes memory refusal) = address(this).call(abi.encodeCall(this.urExit, (id, exitF, sized + 1, true)));
        assertFalse(ok, "a minimum above the sizing refuses the exit");
        assertEq(bytes4(refusal), V4_TOO_LITTLE_RECEIVED, "on the router's minimum output");
        (uint256 minimum, uint256 received) = this.tooLittleReceived(refusal);
        assertEq(minimum, sized + 1, "the router names the caller's minimum");
        assertEq(received, sized, "and the amount the exit pays");

        assertEq(this.urExit(id, exitF, sized, true), sized, "a minimum at the sizing lets it through");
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

    /// @notice The same window holds at a rate of 1, with the escrow already at the paid amount.
    function test_contraction_fallback_booksThePaidAmountBeforeTheCallbackOfAFallbackExit() public {
        bytes32 id = _createInOrder("ORF", ONE_USDC_RATE, ONE_USDC_RATE_PREMIUM, true);
        uint256 held = _hold(id, WHOLE_OUTPUT, 1);
        (, uint256 exitF,) = _anExit(id, held);
        _assertCallbackWindow(id, exitF, false);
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
    /// sized amount and returns it, so a caller that wants a floor compares the return value itself.
    function test_contraction_fallback_aDirectCoreCallHasNoMinimumAndReturnsThePaidAmount() public {
        CoreCaller caller = new CoreCaller(Addresses.POOL_MANAGER, address(meta));
        (bytes32 id, uint256 exitF, uint256 sized) = _exitFor(address(caller));
        address to = makeAddr("directTo");
        (uint256 ftIn, uint256 usdcOut) = caller.contractIO(id, -int256(exitF), to);
        assertEq(ftIn, exitF, "the whole FT in is taken");
        assertEq(usdcOut, sized, "the call pays the sizing");
        assertEq(IERC20(Addresses.USDC).balanceOf(to), usdcOut, "and the return value is what the recipient got");
    }
}
