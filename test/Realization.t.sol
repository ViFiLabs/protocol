// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {BackingBound} from "./BackingBound.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {ERC4626Adapter} from "src/ERC4626Adapter.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Canon's stage-3a gauge (`core-maths.md:774`): `liquidCapacity`, the dollars one
/// `removeDepth` (P8) can actually raise out of a VFE's positions, and the weight the forced
/// realization of `:429` apportions an impairment residual by.
/// @dev THE SUITE'S ONE JOB IS TO SEPARATE THE GAUGE FROM THE REMOVAL BOUND. M7's `terminate`
/// measured a VFE's capacity as `residualDepth(id) + c.zR`; canon writes `z* + r*` with
/// `r* = min(S^res_R, (Z_F - z* P_R)/(P_R - rho))`, and `residualDepth`'s own docblock proves
/// from Lemma 3 (`:389`) that the second arm is strictly the smaller whenever fiat circulates.
/// The gap is not decorative: on this fixture the two read 48,917.368421 against 50,085.966322,
/// and after one maximal P8 they read ZERO against 2,471.443554. Every test below is written so
/// that substituting the M7 form kills it.
/// @dev THE FIXTURE IS `Termination.t.sol`'s, DELIBERATELY. Reaching a funded multi-VFE state
/// with real `Q_U`, `B_U` and `H_U` buckets, an ssAMM seed, and a Morpho-backed venue that can be
/// impaired takes exactly the four calls that suite already composes. A third recipe for the same
/// state would be a third thing to keep true.
/// @dev THE HAND DERIVATION, so `test_liquidCapacity_isCanonsEffectiveGaugeToTheUnit` is a check
/// and not a replay. At the pinned block this fixture opens with a parked book of `Z_R = 9,970` R
/// against `Z_F = 46,970 * P_R` of parked fiat, and a vpAMM priced at `rho = P_R/20` (genesis
/// seeds it at the premium `I_R = O_R/20`). So `z* = min(9,970, 46,970) = 9,970`, the exercise
/// budget left over is `37,000 * P_R`, each pulled R brings `rho` of its own fiat and therefore
/// costs only `P_R - rho = 0.95 P_R`, and `r* = 37,000/0.95 = 38,947.368421...`. The gauge is
/// `9,970 + 38,947.368421... = 48,917.368421...` USD, floored to 6 dp. Three round numbers and a
/// division; the three are asserted below so the derivation is anchored rather than asserted.
contract RealizationTest is ForkFixture {
    /// @dev `Termination.t.sol`'s and `Impairment.t.sol`'s venue ceiling, 20% over cost basis.
    uint256 internal constant MAX_GAIN_BPS = 2_000;

    uint256 internal constant PROVISION = 100_000e6;

    /// @dev A fee rate that actually charges, so `Q_U` and `B_U` are real buckets rather than two
    /// zeroes -- `Termination.t.sol`'s, and needed here for the same reason: the impairment that
    /// opens `terminate`'s door is measured against a Vault claim those buckets are part of.
    uint256 internal constant GAMMA_30BPS = 0.003e18;

    /// @dev `alpha = 0.6`, so the fee SPLITS and the rent `B_U` is non-empty.
    uint256 internal constant ALPHA_60PCT = 6_000;

    /// @dev The fee-bearing entry, driven through `MetaVifiHarness.exposed_mint`: the minted legs
    /// land in the PARKED books rather than the pool, which is what gives `Z_R` and `Z_F` the
    /// values the hand derivation above starts from.
    uint256 internal constant MINT_IN = 10_000e6;

    /// @dev Two more entry volumes, unequal to `MINT_IN` and to each other, so the three gauges in
    /// the registry test are three distinguishable numbers rather than one repeated.
    uint256 internal constant MINT_IN_2 = 4_000e6;
    uint256 internal constant MINT_IN_3 = 25_000e6;

    uint256 internal constant HUB_PUSH = 400e6;
    uint256 internal constant PAD = 1_000e6;
    uint256 internal constant ZETA_HALF = 0.5e18;

    /// @dev `I_R` at the pinned block, derived off-chain from the feed's raw answer exactly as
    /// every other suite derives it: `O_R = 1e26/75018`, `I_R = O_R/20`. The `/20` is what makes
    /// `rho = P_R/20` at genesis, which is the third input to the hand derivation.
    uint256 internal constant PREMIUM = 66650670505745287797;

    uint256 internal constant SSAMM_A = 1_000;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    /// @dev The hand-derived gauge for `_funded()`, USD 6 dp: `9,970 + 37,000/0.95` floored. See
    /// the file header for the whole of the derivation. A literal rather than a re-computation --
    /// a test that recomputed the implementation's own formula would agree with it however wrong
    /// it was, which is the failure mode this constant exists to avoid.
    uint256 internal constant GAUGE = 48_917_368_421;

    /// @dev The parked book the derivation starts from, R WAD.
    uint256 internal constant PARKED_R = 9_970e18;

    /// @dev The parked fiat the derivation starts from, expressed in the R it can exercise:
    /// `Z_F/P_R`, R WAD.
    uint256 internal constant PARKED_F_IN_R = 46_970e18;

    MetaVifiHarness internal meta;
    ERC4626Adapter internal adapter;
    ViFiFactory internal factory;
    ViFiRouter internal router;
    SSAMMHook internal hook;
    address internal rateSource;

    function setUp() public override {
        super.setUp();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED));
        meta = new MetaVifiHarness(Addresses.USDC, Addresses.POOL_MANAGER, Addresses.POSITION_MANAGER, RR_MAX);
        meta.setFloatStrategy(lp);
        adapter = new ERC4626Adapter(address(meta), MAX_GAIN_BPS, Addresses.MORPHO_PRIME_USDC);
        meta.setAdapter(address(adapter));
        factory = new ViFiFactory(meta);
        meta.setFactory(address(factory));
        router = new ViFiRouter(Addresses.POOL_MANAGER, address(meta));
        meta.setRouter(address(router));
    }

    /*  fixture -- `Termination.t.sol`'s, see the file header  */

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _openCurrency(uint256 buffer, string memory symbol) internal returns (bytes32 id) {
        _fillFloat(PROVISION + PAD);
        hook = _deployHookFor(SSAMM_A);
        id = factory.createCurrency(
            ViFiFactory.CurrencyParams({
                name: string.concat("ViFi ", symbol),
                symbol: symbol,
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: buffer,
                gamma: GAMMA_30BPS,
                alphaBps: ALPHA_60PCT,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev The Issuer hands its whole `W_F` back through the factory, which mints `S_G`. Needed
    /// because `_splitFee` folds `beta` into `alpha` while `totalShares() == 0` (`:546`). It does
    /// NOT move `W_F = S_F - Y_F - Z_F` (`:148`): the fiat goes to the ssAMM, which is neither
    /// leg the gauge reads.
    function _seed(bytes32 id) internal {
        MetaVifi.Currency memory c = meta.currency(id);
        uint256 wF = c.ft.balanceOf(issuer);
        fundCNGN(issuer, wF / 1e12);
        vm.startPrank(issuer);
        c.ft.approve(address(factory), wF);
        IERC20(Addresses.CNGN).approve(address(factory), wF / 1e12);
        factory.seedCurrency(id);
        vm.stopPrank();
    }

    function _mintWithFee(bytes32 id, uint256 usdcIn) internal {
        fundUSDC(address(this), usdcIn);
        IERC20(Addresses.USDC).approve(address(meta), usdcIn);
        meta.exposed_mint(id, usdcIn);
    }

    function _fundedCurrency(uint256 buffer, string memory symbol, uint256 mintIn) internal returns (bytes32 id) {
        id = _openCurrency(buffer, symbol);
        _seed(id);
        _mintWithFee(id, mintIn);
        meta.pushToHub(id, HUB_PUSH);
    }

    /// @dev One funded currency with every idle dollar in the venue, which is the state the hand
    /// derivation in the file header is taken at.
    function _funded() internal returns (bytes32 id) {
        id = _fundedCurrency(ZETA_HALF, "vNGN", MINT_IN);
        meta.deployIdle(_idle());
    }

    function _idle() internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(meta));
    }

    function _ids(bytes32 a, bytes32 b, bytes32 c) internal pure returns (bytes32[] memory ids) {
        ids = new bytes32[](3);
        ids[0] = a;
        ids[1] = b;
        ids[2] = c;
    }

    /// @dev `Impairment.t.sol`'s `_repriceVenue`: moves the VAULT's share price, which is what a
    /// lending venue repricing actually is. Every first-party contract stays live code.
    function _repriceVenue(uint256 grossUsdc) internal {
        vm.mockCall(
            address(adapter.vault()), abi.encodeWithSelector(IERC4626.previewRedeem.selector), abi.encode(grossUsdc)
        );
    }

    /// @dev `Termination.t.sol`'s `_impairTo`: drives an impairment whose residual `M_U -
    /// value(AUM)` (`:429`) is exactly `residual`, over a registry of any size.
    function _impairTo(uint256 residual, bytes32[] memory ids) internal {
        _repriceVenue(BackingBound.mU(meta, ids) - _idle() - residual);
    }

    /// @dev Everything canon's stage 2 can reach, `A_U + Sum (H_U + Q_U + C_U)` (`:429`) --
    /// `Termination.t.sol`'s `_vaultClaim`, and the number `terminate`'s first guard half weighs
    /// the residual against.
    function _vaultClaim(bytes32[] memory ids) internal view returns (uint256 total) {
        total = meta.aU();
        for (uint256 i = 0; i < ids.length; i++) {
            MetaVifi.Currency memory c = meta.currency(ids[i]);
            total += c.hU + c.qU + meta.cU(ids[i]);
        }
    }

    /// @dev M7's capacity, `ceil((S^res_R + Z_R)/1e12)` -- `Termination.t.sol:_capacity` verbatim,
    /// and the number `terminate`'s SECOND guard half still reads. It is here for two jobs: to
    /// size the impairment that opens that door, and to be the figure the gauge is measured
    /// AGAINST. Task 3 of this milestone is what retires it from the guard.
    function _capacityM7(bytes32 id) internal view returns (uint256) {
        return Math.ceilDiv(meta.residualDepth(id) + meta.currency(id).zR, 1e12);
    }

    /// @dev A real termination, driven through `terminate` at the same one-unit-past-the-boundary
    /// door `Termination.t.sol` uses. There is deliberately no second way to set the flag.
    function _terminatedAmongTwoLive() internal returns (bytes32 dead, bytes32 liveA, bytes32 liveB) {
        dead = _fundedCurrency(ZETA_HALF, "vNGN", MINT_IN);
        liveA = _fundedCurrency(ZETA_HALF, "vGHS", MINT_IN_2);
        liveB = _fundedCurrency(ZETA_HALF, "vKES", MINT_IN_3);
        meta.deployIdle(_idle());
        bytes32[] memory ids = _ids(dead, liveA, liveB);
        _impairTo(_vaultClaim(ids) + _capacityM7(dead) + 1, ids);
        meta.terminate(dead);
    }

    /*  the gauge  */

    /// @dev THE HAND-DERIVED CHECK. `GAUGE` is `9,970 + 37,000/0.95` floored to 6 dp, computed off
    /// three round fixture quantities and a division -- see the file header. The three are
    /// asserted first so the literal is anchored to this state rather than to a run of the
    /// implementation, and the last assertion is the separation that matters: canon's `r*` is
    /// STRICTLY under Definition 8's `S^res_R`, which is why the gauge is 1,168.597901 USD under
    /// M7's `residualDepth + Z_R`.
    /// @dev Killed by: any change to the gauge's form. Substituting M7's `residualDepth(id) +
    /// c.zR` moves it to 50,085.966322; dropping the `min` on `r*` moves it to the same place;
    /// dropping `z*` moves it to 38,947.368421.
    function test_liquidCapacity_isCanonsEffectiveGaugeToTheUnit() public {
        bytes32 id = _funded();
        MetaVifi.Currency memory c = meta.currency(id);
        uint256 rate = meta.pR(id);

        assertApproxEqAbs(c.zR, PARKED_R, 1e6, "the derivation's first input: Z_R is 9,970 R");
        assertApproxEqAbs(
            Math.mulDiv(c.zF, 1e18, rate), PARKED_F_IN_R, 1e6, "its second: Z_F exercises 46,970 R at P_R"
        );
        assertApproxEqAbs(meta.rho(id) * 20, rate, 1e3, "its third: genesis prices the vpAMM at rho = P_R/20");

        assertEq(meta.liquidCapacity(id), GAUGE, "9,970 + 37,000/0.95, floored to 6 dp");

        // The pool leg the gauge admitted, WAD: everything above the parked book it started from.
        uint256 rStar = GAUGE * 1e12 - c.zR;
        assertGt(rStar, 0, "not vacuous: r* is a real pool leg rather than a degenerate zero");
        assertLt(rStar, meta.residualDepth(id), "and it is STRICTLY under S^res_R, so the min really bound");
        assertEq(_capacityM7(id), 50_085_966_322, "and M7's form reads 1,168.597901 USD higher");
    }

    /// @dev THE GAUGE MEASURED AGAINST THE OPERATION IT PREDICTS, which is the only check that
    /// cannot be satisfied by a wrong formula agreeing with itself: `removeDepth` is driven at
    /// exactly the dollars this view promised and the dollars it delivers to `H_U` are compared
    /// back. It also settles what the number MEANS -- the request is fed to a call that pulls from
    /// the pool, so the capacity being asserted is the one that INCLUDES the fiat the pull itself
    /// supplies, not the capacity standing before one.
    /// @dev IT IS TWO-SIDED ON PURPOSE, AND THE FEASIBILITY LEG ALONE WOULD NOT BE. Driving P8 at
    /// the gauge and reading back what it raised proves the gauge is not an OVER-statement; a
    /// gauge that understated by any margin would pass that leg untouched, because `removeDepth`
    /// delivers whatever it is asked for below its ceiling. So the refusal leg runs FIRST, at one
    /// raw 6-dp unit above the gauge, and pins the other side: `MAXIMAL` in the name is that
    /// assertion, not the successful one. It runs first because it changes nothing, and because
    /// `vm.expectRevert` binds to the next call whatever that call is.
    /// @dev THE ONE-UNIT TOLERANCE IS `_pullVpamm`'s DOCUMENTED FLOOR, not slack. v4 rounds a
    /// removal DOWN, so the pull delivers `Delta_R` or a wei under it; the request sits exactly on
    /// a 6-dp boundary, so losing that wei drops the raised dollars by one raw unit. `assertLe` is
    /// what pins the direction: P8 may deliver a unit less than the gauge promised, never more.
    /// @dev Killed by: M7's form and every other over-stating mutation, which make the SECOND call
    /// revert `ParkedFiatShortfall`; and by any under-stating one, which makes the FIRST succeed.
    function test_liquidCapacity_isWhatAMaximalRemoveDepthActuallyRaises() public {
        bytes32 id = _funded();
        uint256 gauge = meta.liquidCapacity(id);
        assertGt(gauge, 0, "not vacuous: there is capacity to raise");
        uint256 hubBefore = meta.currency(id).hU;

        // One raw unit past the gauge is refused, which is what makes the gauge MAXIMAL rather
        // than merely feasible. Partial, because both payload fields are the pool's rounding to
        // decide and not this test's to predict.
        vm.expectPartialRevert(MetaVifi.ParkedFiatShortfall.selector);
        meta.removeDepth(id, (gauge + 1) * 1e12);

        (uint256 rExercised, uint256 usdcToHub) = meta.removeDepth(id, gauge * 1e12);

        assertLe(usdcToHub, gauge, "P8 never raises more than the gauge promised");
        assertApproxEqAbs(usdcToHub, gauge, 1, "and raises it to the unit, less the pull's own wei");
        assertEq(
            meta.currency(id).hU,
            hubBefore + usdcToHub,
            "the dollars landed in H_U, which is where stage 3a absorbs them"
        );
        assertEq(meta.currency(id).zR, 0, "and the parked book is spent flat: this really was the maximal pull");
        assertApproxEqAbs(rExercised, gauge * 1e12, 1e6, "the exercise burned the whole request");
    }

    /// @dev THE OTHER SIDE OF THE SAME BOUNDARY. M7's capacity is not merely larger, it is
    /// INFEASIBLE: asked for, `removeDepth` refuses, because the exercise leg's fiat comes out of
    /// `Z_F` and `Z_F` is what `r*` is measured against. This is the test that says why the
    /// milestone could not have been built on the old number.
    /// @dev THE REQUEST IS M7's FIGURE IN WAD, `S^res_R + Z_R`, and not its 6-dp form: the 6-dp
    /// form CEILS, which pushes the pool leg one rounding step past Definition 8's bound and earns
    /// `RemovalExceedsResidual` instead. The substantive claim is the other one -- that the
    /// exercise runs out of FIAT, which is the wall `r*` is measured against -- so the request is
    /// the one that clears the residual check and fails at the fiat.
    /// @dev PINNED BY SELECTOR WITHOUT ITS ARGUMENTS, through `expectPartialRevert` and not a bare
    /// `expectRevert`: both payload fields are functions of what the balanced pull actually
    /// delivered, which is the pool's rounding to decide and not this test's to predict.
    /// @dev Killed by: a gauge that returned M7's form, which would make the two requests equal
    /// and this call succeed.
    function test_liquidCapacity_stopsWhereM7sCapacityWouldHaveOverdrawn() public {
        bytes32 id = _funded();
        uint256 m7Wad = meta.residualDepth(id) + meta.currency(id).zR;
        assertGt(m7Wad / 1e12, meta.liquidCapacity(id), "not vacuous: the two figures really differ here");

        vm.expectPartialRevert(MetaVifi.ParkedFiatShortfall.selector);
        meta.removeDepth(id, m7Wad);
    }

    /// @dev THE SHARPEST SEPARATION IN THE SUITE, and the reachable form of "zero at the
    /// `Delta^max_R` floor". The literal form is NOT reachable: `residualDepth` is the senior arm
    /// of `r*`'s `min` and Lemma 3 (`:389`) puts the fiat arm strictly under it, so the gauge hits
    /// zero while the removal bound is still comfortably positive -- it can never be the other way
    /// round. Measured here: capacity ZERO against a `residualDepth` still reporting over 2,400 R.
    /// @dev The state is reached the only way it can be, by spending the capacity: one maximal P8
    /// empties `Z_R` and leaves `Z_F` at 66,650,670,196,680 wei, which exercises 5e-8 R.
    /// @dev Killed by: M7's form, which would report 2,471.443555 USD of capacity for a VFE that
    /// cannot raise a cent -- and stage 3a would then demand it and revert.
    function test_liquidCapacity_readsZeroWhileTheRemovalBoundStillReportsDepth() public {
        bytes32 id = _funded();
        meta.removeDepth(id, meta.liquidCapacity(id) * 1e12);

        assertEq(meta.liquidCapacity(id), 0, "the VFE can raise nothing more");
        assertGt(meta.residualDepth(id), 2_400e18, "while Definition 8's bound still admits over 2,400 R");
        assertGt(_capacityM7(id), 2_400e6, "which is exactly what M7's form would still have offered");
    }

    /// @dev Canon's Theorem 2 has already realized a terminated entry's position equity, so it is
    /// not a share of what stage 3a can reach -- `_liveEscrowTotal`'s rule and its `:848` citation,
    /// applied to the other half of the vault's claim.
    /// @dev RECORDED HONESTLY: the `terminated` early return is not the only thing holding this at
    /// zero. `terminate` unwinds the whole position, so `residualDepth` is zero afterwards, and it
    /// exercises `Z_F` to the wei, so `z*`'s fiat arm is zero too -- removing the early return
    /// alone leaves the answer unchanged. What this test kills is the GAUGE FORM: under M7's
    /// `residualDepth + Z_R` a closed venue advertises the 10,500 R senior reserve it is holding
    /// against uncollected user claims as though it were liquid, and stage 3a would apportion
    /// against it.
    function test_liquidCapacity_isZeroForATerminatedVfe() public {
        (bytes32 dead,,) = _terminatedAmongTwoLive();
        MetaVifi.Currency memory c = meta.currency(dead);

        assertTrue(c.terminated, "the fixture really closed it");
        assertGt(c.zR, 10_000e18, "not vacuous: over 10,000 R of parked reserve is standing there");
        assertEq(meta.liquidCapacity(dead), 0, "and none of it is capacity");
        assertGt(_capacityM7(dead), 10_000e6, "which is what M7's form would have called it");
    }

    /// @dev The denominator canon's `:429` apportions across, and the two properties Task 2 needs
    /// of it: it enumerates the LIVE set alone, and it equals the sum of the per-VFE gauges
    /// exactly, so the shares drawn against it can never total more than it.
    /// @dev THE `== a + b` FORM IS WHAT CARRIES BOTH CLAIMS AT ONCE. It fails high if the closed
    /// entry contributes anything, and it fails low if the total drops a live one -- and because
    /// `a != b` is asserted first, it cannot be satisfied by a total that picked the wrong two.
    /// @dev Killed by, MEASURED: M7's form with the `terminated` skip dropped (119,644.932644
    /// against 109,144.932644 -- the difference is exactly the closed venue's 10,500 R senior
    /// reserve); and dropping both the skip and `z*`'s `min`, where enumerating the closed entry
    /// underflows and the whole view reverts. NOT claimed: a total that floored the sum instead of
    /// summing floors. The two agree on this fixture -- the live entries' WAD remainders are ~5%
    /// of a 6-dp unit each and do not carry -- so that variant is unkilled here, and the reason
    /// the shipped form is the summed-floors one is the argument above, not a measurement.
    function test_liquidCapacityTotal_sumsTheLiveSetAlone() public {
        (bytes32 dead, bytes32 liveA, bytes32 liveB) = _terminatedAmongTwoLive();
        uint256 a = meta.liquidCapacity(liveA);
        uint256 b = meta.liquidCapacity(liveB);

        assertGt(a, 0, "not vacuous: the first live VFE carries real capacity");
        assertGt(b, 0, "and so does the second");
        assertTrue(a != b, "and they are distinguishable, so a total cannot agree by symmetry");
        assertGt(meta.currency(dead).zR, 0, "not vacuous: the closed entry has books a wrong sum would pick up");

        assertEq(meta.liquidCapacityTotal(), a + b, "the live set, summed as floored per-VFE figures");
    }

    /// @dev `Contraction.t.sol`'s and `Termination.t.sol`'s `_contraction`: drives the exit as
    /// the bound router would, funding the router with the holder's fiat and approving the core
    /// exactly as production's `fiatToUsdc` leg does.
    function _contraction(bytes32 id, address holder, uint256 exitF, address to) internal {
        MetaVifi.Currency memory c = meta.currency(id);
        vm.prank(holder);
        IERC20(address(c.ft)).transfer(address(router), exitF);
        vm.prank(address(router));
        IERC20(address(c.ft)).approve(address(meta), exitF);
        vm.prank(address(router));
        meta.contraction(id, exitF, to);
    }

    /// @dev `r*`'s fiat budget arm, `(Z_F - z* P_R)/(P_R - rho)`, derived in the test off
    /// quantities the core merely reports -- `Depth.t.sol:_parkedFiatCeiling` generalized to a
    /// non-zero `z*`. The `min` in `liquidCapacity` chooses between THIS and `residualDepth(id)`,
    /// and `_assertBudgetArmBinds` is what pins which one it takes.
    function _budgetArm(bytes32 id) internal view returns (uint256) {
        MetaVifi.Currency memory c = meta.currency(id);
        uint256 pr = meta.pR(id);
        uint256 zStar = Math.min(c.zR, Math.mulDiv(c.zF, 1e18, pr));
        return Math.mulDiv(c.zF - Math.mulDiv(zStar, pr, 1e18), 1e18, pr - meta.rho(id));
    }

    /// @dev The two claims that together say the `min` took the budget arm and did not merely tie:
    /// the gauge is `z* + budgetArm` exactly, and `S^res_R` was STRICTLY the larger of the two.
    /// Returns the gap so a caller can show it narrowing.
    function _assertBudgetArmBinds(bytes32 id, string memory at) internal returns (uint256 gap) {
        MetaVifi.Currency memory c = meta.currency(id);
        uint256 zStar = Math.min(c.zR, Math.mulDiv(c.zF, 1e18, meta.pR(id)));
        uint256 arm = _budgetArm(id);
        uint256 sRes = meta.residualDepth(id);
        assertGt(sRes, arm, string.concat(at, ": S^res_R is STRICTLY the larger arm"));
        assertEq(meta.liquidCapacity(id), (zStar + arm) / 1e12, string.concat(at, ": and the min took the budget one"));
        emit log_named_uint(string.concat("gap S^res_R - budget arm, wei @ ", at), sRes - arm);
        return sRes - arm;
    }

    /// @dev DEFINITION 8's BOUND IS THE ARM THE `min` NEVER TAKES, AND THAT IS A THEOREM RATHER
    /// THAN A PROPERTY OF THIS FIXTURE -- which is the answer this test puts on the record. The
    /// fiat partition `S_F = W_F + Y_F + Z_F` (`:148`) with `P_R = S_F/S_R` and `S_R = X_R + Z_R`
    /// gives the IDENTITY `Z_F - Z_R P_R = (P_R - rho)X_R - W_F`, so the budget arm is
    /// `X_R - W_F/(P_R - rho)` while `S^res_R` is `X_R - x(W_F)` -- and canon's Lemma 3 (`:389`),
    /// `x(y) < y/(P_R + rho) <= y/(P_R - rho)`, makes the first STRICTLY the smaller for every
    /// `W_F > 0`. `Z_F` is not a free variable that a fixture could raise against a small pool:
    /// the identity ties it to `X_R`, which is why no state selects the other arm.
    /// @dev SO THE TEST WALKS THE SURFACE TOWARD THE ONLY BOUNDARY WHERE THE TWO MEET. Three
    /// states with genuinely different `X_R`, `rho` and `W_F`: the funded fixture (gap 1,168.60
    /// R), the same VFE after a pool-reaching P8 has moved both pool legs, and a currency whose
    /// circulating fiat one ordinary exit has taken to 449,103 wei (gap 1,921 WEI). The gap
    /// narrows by nineteen orders of magnitude and does not close -- canon's own `W_F -> 0`
    /// boundary, "P8 drains `X_R` flat" (`:406`), approached and not crossed.
    /// @dev WHAT IT IS FOR. `residualDepth`'s arm cannot be killed by a mutation (dropping it
    /// leaves the suite green), so this is what stands in its place: it pins that the arm is
    /// unselected BECAUSE of the identity above, and it fails the day a new passage breaks that
    /// identity and lets Definition 8's bound become the binding one silently.
    /// @dev Killed by: dropping the fiat budget from the `min` (`rStar = sRes`), at all three
    /// states; flipping the branch sign, which lands on the same value.
    function test_liquidCapacity_neverSelectsDefinition8sBoundOverTheFiatBudget() public {
        bytes32 id = _funded();
        uint256 wide = _assertBudgetArmBinds(id, "the funded fixture");

        // A POOL-REACHING P8, so the next reading is taken against a different `X_R` and `rho`
        // rather than the same state twice: a parked-only removal would leave both untouched.
        uint256 xRBefore = meta.currency(id).rt.balanceOf(Addresses.POOL_MANAGER);
        meta.removeDepth(id, meta.currency(id).zR + 5_000e18);
        assertLt(meta.currency(id).rt.balanceOf(Addresses.POOL_MANAGER), xRBefore, "the pull really moved X_R");
        _assertBudgetArmBinds(id, "after a pool-reaching P8");

        // And the extreme: an UNSEEDED genesis keeps `W_F` with the Issuer, so one ordinary exit
        // through `contraction` takes the circulating supply to wei. `Termination.t.sol`'s state.
        bytes32 drained = _openCurrency(ZETA_HALF, "vWFX");
        MetaVifi.Currency memory a = meta.currency(drained);
        _contraction(drained, issuer, a.ft.balanceOf(issuer), issuer);
        assertLt(a.ft.balanceOf(issuer), 1e6, "not vacuous: W_F really is wei now, not the 1.4e25 it started at");
        assertGt(a.ft.balanceOf(issuer), 0, "and it is a real state rather than a contrived zero");
        uint256 narrow = _assertBudgetArmBinds(drained, "W_F all but gone");

        assertLt(narrow, wide / 1e15, "the two arms converge as W_F does, which is Lemma 3's boundary");
    }

    function test_liquidCapacity_revertsForAnUnknownCurrency() public {
        bytes32 id = keccak256("vNOPE");
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.UnknownCurrency.selector, id));
        meta.liquidCapacity(id);
    }
}
