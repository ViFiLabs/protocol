// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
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
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {ssAMMMath} from "src/math/ssAMMMath.sol";
import {Errors} from "src/utils/Errors.sol";
import {CoreStateLib} from "src/lib/CoreStateLib.sol";

using CoreStateLib for MetaVifi;

/// @notice Theta against a pool that a swap has pushed to the edge of what the solver can settle, in both token
/// orders and for the four swap shapes: an exact-input or an exact-output swap, paying in either leg
/// @dev A swap the hook accepts must leave stored reserves whose D settles in the order and at the scales theta
/// reads them, so theta is never zero after a swap. Each amount below is a single swap on the fresh seed, found by
/// an integer replica of the hook's pricing. A refused witness is a swap the hook priced fine and that left a state
/// theta could not read; an accepted witness is one the hook still takes, with theta equal to D over the genesis D
/// solved here with the library. An order witness settles in the order theta reads and not in the other one, and a
/// slow witness takes more than 32 Newton steps, so a read that swapped its arguments or gave up early reads zero
/// there
abstract contract ThetaSettleEdgeBase is ForkFixture {
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant GAMMA_20BPS = 0.002e18;

    /// @dev Newton steps above which a settle is slow: past any short cap a read might carry
    uint256 internal constant SLOW_STEPS = 32;
    /// @dev What the swapper holds, far above the dearest swap here: 1e32 vFiat wei and 1e12 rwaFiat
    uint256 internal constant FT_FUNDING = 1e32;
    uint256 internal constant FIAT_FUNDING = 1e18;

    MetaVifi internal meta;
    ssAMMHook internal hook;
    SsammSwapper internal swapper;
    bytes32 internal id;
    bool internal ftIs0;

    function _rwaFiat() internal virtual returns (address);

    function _fundFiat(address to, uint256 amount) internal virtual;

    function setUp() public override {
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

        hook = _deployHookFor(SSAMM_A);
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
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: 60
            })
        );
        swapper = new SsammSwapper(meta);
        ftIs0 = V4Currency.unwrap(meta.currency(id).ssammKey.currency0) == address(meta.currency(id).ft);
        deal(address(meta.currency(id).ft), address(swapper), FT_FUNDING);
        _fundFiat(address(swapper), FIAT_FUNDING);
    }

    /*  helpers  */

    /// @dev The refusal a swap meets when the hook cannot settle the state it would leave: v4's wrapping of the
    /// hook's ssAMMMath__DidNotConverge
    function _refusal() internal view returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            address(hook),
            IHooks.beforeSwap.selector,
            abi.encodeWithSelector(Errors.ssAMMMath__DidNotConverge.selector),
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }

    /// @dev The swap is refused, and the pool and theta stay as they were
    function _refuse(bool rwaIn, bool exactOut, uint256 amount) internal {
        (uint256 r0, uint256 r1) = hook.reserves();
        uint256 thetaBefore = meta.theta(id);
        vm.expectRevert(_refusal());
        swapper.swapExact(id, rwaIn, exactOut, amount);
        (uint256 e0, uint256 e1) = hook.reserves();
        assertEq(e0, r0, "the pool did not move");
        assertEq(e1, r1);
        assertEq(meta.theta(id), thetaBefore, "and theta did not move");
        assertGt(thetaBefore, 0);
    }

    /// @dev The swap lands, theta reads D over the genesis D in the stored order, and no breach opens
    function _land(bool rwaIn, bool exactOut, uint256 amount) internal returns (uint256 r0, uint256 r1) {
        swapper.swapExact(id, rwaIn, exactOut, amount);
        (r0, r1) = hook.reserves();
        (uint256 s0, uint256 s1) = hook.wadScales();
        uint256 expected = Math.mulDiv(ssAMMMath.d(r0 * s0, r1 * s1, SSAMM_A), 1e18, meta.genesisDOf(id));
        assertGt(expected, 0, "not vacuous: the state has an invariant");
        assertEq(meta.theta(id), expected, "theta is D over the genesis D, read in the pool's own order");
        assertGe(meta.theta(id), THETA_MIN, "over the floor");
        assertEq(meta.thetaBreachedAtOf(id), 0, "no breach on record");
        assertFalse(meta.terminationPending(), "the vault's gate is open");
    }

    /// @dev The stored state settles in key order and does not in the reverse order
    function _assertOrderWitness(uint256 r0, uint256 r1) internal view {
        (uint256 s0, uint256 s1) = hook.wadScales();
        (bool forwardOk,) = ssAMMMath.tryD(r0 * s0, r1 * s1, SSAMM_A);
        (bool reverseOk,) = ssAMMMath.tryD(r1 * s1, r0 * s0, SSAMM_A);
        assertTrue(forwardOk, "settles in key order");
        assertFalse(reverseOk, "and not in the reverse order");
    }

    /// @dev The stored state takes more than SLOW_STEPS Newton steps to settle
    function _assertSlow(uint256 r0, uint256 r1) internal view {
        (uint256 s0, uint256 s1) = hook.wadScales();
        assertGt(_steps(r0 * s0, r1 * s1), SLOW_STEPS, "a slow settle");
    }

    /// @dev The Newton steps ssAMMMath.d takes on (x, y) at SSAMM_A, counted with a copy of its loop
    function _steps(uint256 x, uint256 y) internal pure returns (uint256) {
        uint256 s = x + y;
        uint256 ann = SSAMM_A * 4;
        uint256 dInvariant = s;
        for (uint256 i = 1; i <= 255; i++) {
            uint256 dP = Math.mulDiv(Math.mulDiv(dInvariant, dInvariant, x * 2), dInvariant, y * 2);
            uint256 dPrev = dInvariant;
            dInvariant = Math.mulDiv(ann * s + dP * 2, dInvariant, (ann - 1) * dInvariant + 3 * dP);
            if (dInvariant > dPrev ? dInvariant - dPrev <= 1 : dPrev - dInvariant <= 1) return i;
        }
        revert("does not settle");
    }
}

/// @notice The rwaFiat sorts first, the case the real cNGN is in
contract ThetaSettleEdgeFiatFirstTest is ThetaSettleEdgeBase {
    function _rwaFiat() internal pure override returns (address) {
        return Addresses.CNGN;
    }

    function _fundFiat(address to, uint256 amount) internal override {
        fundCNGN(to, amount);
    }

    function test_edge_order_rwaFiatIsCurrency0() public view {
        assertFalse(ftIs0, "the rwaFiat is currency0");
    }

    /// @notice rwaFiat in, exact out: the hook priced a swap that would leave a state this order cannot settle
    function test_edge_rwaInExactOut_refusedWhereTheStoredStateDoesNotSettle() public {
        _refuse(true, true, 13996477229403049440491072);
    }

    /// @notice rwaFiat in, exact out, far deeper than the refused one and still settled: it lands
    function test_edge_rwaInExactOut_landsWhereTheStoredStateSettles() public {
        _land(true, true, 13996640792208558792608820);
    }

    /// @notice rwaFiat in, exact in: the dearest swap found that settles, in 39 Newton steps
    function test_edge_rwaInExactIn_aSlowSettleStillReadsTheInvariant() public {
        (uint256 r0, uint256 r1) = _land(true, false, 43318307612669328);
        _assertSlow(r0, r1);
    }

    /// @notice vFiat in, exact out: the state settles in key order and does not in the reverse order
    function test_edge_ftInExactOut_theStoredStateSettlesOnlyInKeyOrder() public {
        (uint256 r0, uint256 r1) = _land(false, true, 13996640792211);
        _assertOrderWitness(r0, r1);
    }

    /// @notice vFiat in, exact in: the state settles in key order and does not in the reverse order
    function test_edge_ftInExactIn_theStoredStateSettlesOnlyInKeyOrder() public {
        (uint256 r0, uint256 r1) = _land(false, false, 43837070046421773152981876736);
        _assertOrderWitness(r0, r1);
    }

    /// @notice Two swaps: an rwaFiat-in swap takes almost all of the vFiat out and lands, and a small vFiat-in
    /// swap after it is refused. The refused swap pays in the pool's second token, so a check that ran only on
    /// swaps paying in the first token would let it land on a state this order cannot settle
    function test_edge_ftInExactIn_afterAnRwaInSwap_refusedWhereTheStoredStateDoesNotSettle() public {
        (uint256 r0, uint256 r1) = _land(true, true, 13996555740945719467442176);
        assertEq(r0, 141715426315419, "the first swap's rwaFiat leg");
        assertEq(r1, 85065260790970037824, "and vFiat leg");
        _refuse(false, false, 13229659386224694);
    }
}

/// @notice The vFiat sorts first, which flips the stored order against the other contract: the same four shapes
/// meet the edge in other places
contract ThetaSettleEdgeFtFirstTest is ThetaSettleEdgeBase {
    address internal constant HIGH_FIAT = 0xFFfFfFffFFfffFFfFFfFFFFFffFFFffffFfFFFfF;

    function _rwaFiat() internal override returns (address) {
        vm.etch(HIGH_FIAT, address(new EdgeFiat()).code);
        EdgeFiat(HIGH_FIAT).mint(issuer, ISSUER_CNGN);
        _approvePermit2(issuer, HIGH_FIAT);
        return HIGH_FIAT;
    }

    function _fundFiat(address to, uint256 amount) internal override {
        EdgeFiat(HIGH_FIAT).mint(to, amount);
    }

    function test_edge_order_vFiatIsCurrency0() public view {
        assertTrue(ftIs0, "the vFiat is currency0");
    }

    /// @notice vFiat in, exact out: refused
    function test_edge_ftInExactOut_refusedWhereTheStoredStateDoesNotSettle() public {
        _refuse(false, true, 13996477195674);
    }

    /// @notice vFiat in, exact in: refused
    function test_edge_ftInExactIn_refusedWhereTheStoredStateDoesNotSettle() public {
        _refuse(false, false, 91163134123533556193951744);
    }

    /// @notice vFiat in, exact out: the dearest swap found that settles, in 35 Newton steps
    function test_edge_ftInExactOut_aSlowSettleStillReadsTheInvariant() public {
        (uint256 r0, uint256 r1) = _land(false, true, 13996640789962);
        _assertSlow(r0, r1);
    }

    /// @notice vFiat in, exact in: the dearest swap found that settles, in 39 Newton steps
    function test_edge_ftInExactIn_aSlowSettleStillReadsTheInvariant() public {
        (uint256 r0, uint256 r1) = _land(false, false, 43778112129073795376437264384);
        _assertSlow(r0, r1);
    }

    /// @notice rwaFiat in, exact out: the state settles in key order and does not in the reverse order
    function test_edge_rwaInExactOut_theStoredStateSettlesOnlyInKeyOrder() public {
        (uint256 r0, uint256 r1) = _land(true, true, 13996640792209869631273490);
        _assertOrderWitness(r0, r1);
    }

    /// @notice rwaFiat in, exact in: a deep swap that settles
    function test_edge_rwaInExactIn_landsWhereTheStoredStateSettles() public {
        _land(true, false, 43954412256386288);
    }
}
