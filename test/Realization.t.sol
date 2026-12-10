// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TEST_GAIN_RATE_BPS, TEST_READ_GAS, TEST_WRITE_GAS} from "test/utils/AycCaps.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {ForkFixture} from "./ForkFixture.sol";
import {BackingBound} from "./BackingBound.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {deployableIdleOf} from "test/utils/AycViews.sol";
import {IMetaVifi} from "src/interfaces/IMetaVifi.sol";
import {IRealizer} from "src/interfaces/core/IRealizer.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {Errors} from "src/utils/Errors.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {FaultyAYCAdapter} from "test/utils/FaultyAYCAdapter.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {TestSwapper} from "./TestSwapper.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin/contracts/interfaces/IERC4626.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";

/// @notice Canon's stage-3a gauge (`core-maths.md:774`): `liquidCapacity`, the dollars one
/// uncapped forced removal can raise out of a VFE's positions, and the weight the forced
/// realization of `:429` apportions an impairment residual by.
/// @dev Public Allocator removals have a separate NAV cap and cooldown. Tests of the maximal
/// gauge use the harness's PoolManager lock around the same library call used by forced loss
/// realization; the loss driver itself is exercised below.
/// @dev THE SUITE'S ONE JOB IS TO SEPARATE THE GAUGE FROM THE REMOVAL BOUND. The superseded
/// `terminate` guard measured a VFE's capacity as `residualDepth(id) + c.zR`; canon writes `z* + r*` with
/// `r* = min(S^res_R, (Z_F - z* P_R)/(P_R - rho))`, and `residualDepth`'s own docblock proves
/// from Lemma 3 (`:389`) that the second arm is strictly the smaller whenever fiat circulates.
/// The contract prices the pull at the position's own fiat per redemption token (`Y_F/X_R`), not at
/// the spot `rho`, and holds back two fiat wei of the budget. The two agree to far less than one 6 dp
/// step at the fixtures below, so the hand derivation and the spot-priced helpers still describe the
/// figures; the executable-capacity tests at the end of the file pin the difference.
/// The gap is not decorative: on this fixture the two read 48,917.368421 against 50,085.966322,
/// and after one maximal P8 they read ZERO against 2,471.443554. Every test below is written so
/// that substituting the superseded form kills it.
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
    /// @dev THE PAD ALSO HAS TO CLEAR THE BUFFER FLOOR. `deployableFloat()` holds back
    /// `navL() / 100`, and at genesis `navL()` is `PROVISION + PAD`, so a pad under
    /// `PROVISION / 99` leaves the genesis short of its own provision by a hair and it reverts
    /// `Core__DrawExceedsMax`. `PROVISION / 50` is twice the floor: comfortably clear, still small
    /// enough that `A_U` after genesis stays a rounding-scale number rather than a second float.
    uint256 internal constant PAD = PROVISION / 50;
    uint256 internal constant ZETA_HALF = 0.5e18;

    /// @dev HOW FAR THE CORE'S `rho` CAN SIT FROM THE POSITION'S OWN `Y_F/X_R`, in WAD-units of
    /// `rho`. MEASURED exactly at the drained state below, against `getAmountsForLiquidity`'s own
    /// output rather than a balance read: **57.26 units**, and the split is not the obvious one.
    /// A v4 position's MARKED `Y_F/X_R` is not the marginal price `sqrtP^2` at all -- the two
    /// agree only in the limit of an unbounded range, and full-range ticks are wide but finite --
    /// and THAT is +56.71 of the 57.26. `rho()`'s own two `mulDiv` floors contribute -0.55, and
    /// `sqrtPriceX96` quantisation contributes nothing at all (2.5e-30 relative, 0.0 wei of arm).
    /// The `--isolate` state, whose `sqrtPriceX96` and liquidity differ, implies ~1,119 units by
    /// the same amplification. Rounded up to a power of two that covers both, so it reads as the
    /// bound it is rather than as a fitted number.
    uint256 internal constant RHO_ULP_WAD = 4_096;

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

    /// @dev The same derivation for the SECOND VFE of `_twoLive`, which differs from the first in
    /// one input: `MINT_IN_2` lands `3,988` R in the parked book instead of `9,970`. The surplus
    /// parked fiat is unchanged at `37,000` R -- it comes from the genesis `PROVISION`, which both
    /// share -- so `GAUGE_B = 3,988 + 37,000/0.95` floored, on the header's three round numbers.
    uint256 internal constant GAUGE_B = 42_935_368_421;

    /// @dev The residual left PAST the whole Vault claim in the driver's fixture, USD 6 dp --
    /// `_impairTo` sizes the impairment so this is exact. A round 10,000 dollars against a
    /// registry that can raise 91,852.736842, so the stage covers it in full and the shares below
    /// are its proportional split rather than two capped drains.
    uint256 internal constant UNMET = 10_000e6;

    /// @dev `UNMET * GAUGE / (GAUGE + GAUGE_B)` floored, computed by hand off the two anchored
    /// gauges: `10,000 * 48,917.368421 / 91,852.736842`. A literal for `GAUGE`'s own reason -- a
    /// test that recomputed the driver's `mulDiv` would agree with it however wrong it was.
    uint256 internal constant SHARE_A = 5_325_629_927;

    /// @dev And the complement, `10,000 * 42,935.368421 / 91,852.736842` floored. The two sum to
    /// `UNMET - 1`: both shares floor, and the driver's second pass sweeps the missing unit.
    uint256 internal constant SHARE_B = 4_674_370_072;

    /// @dev What `test_realizeForLoss_namesTheResidualNoLiveVfeCanCarry` asks for BEYOND the whole
    /// registry's capacity, and what the zero-gauge refusal reports, USD 6 dp.
    uint256 internal constant SHORTFALL = 5_000e6;

    /// @dev The third VFE's gauge, `_threeLive`'s `KES`. The header's derivation again, with the
    /// mint changed: `MINT_IN_3` nets `24,925` R into the parked book (the `0.3%` entry fee, as
    /// on the other two), against the same `37,000/0.95` of fiat-budgeted pool leg.
    uint256 internal constant GAUGE_C = 63_872_368_421;

    /// @dev The residual `test_realizationShare_isWhatTheDriverDemandsToTheUnit` runs at, USD
    /// 6 dp. It is chosen SMALL for one structural reason: at 12,000 dollars every VFE's share
    /// stays under its own parked book (`3,309 < 3,988` binds first), so every pull is
    /// parked-only, `_pullvpAMM` is never called, and there is NO v4 rounding anywhere in the
    /// transaction. That is what lets that test assert to the unit with no tolerance at all.
    uint256 internal constant UNMET_3 = 12_000e6;

    /// @dev `MetaVifi.USDC_TO_WAD`, which is `internal` there. The gauge quotes 6-dp dollars of R
    /// at par, so this is the whole of the conversion in either direction -- `liquidCapacity`'s
    /// own instruction to a caller sizing a P8 off it.
    uint256 internal constant USDC_TO_WAD_T = 1e12;

    /// @dev The expansion and contraction that put `_funded()` where a removal of the spot-priced
    /// capacity reverts: the expansion leaves the spot price reading above the position's ratio, and
    /// the contraction leaves the most a removal accepts 20,000 wei of redemption tokens below a 6 dp
    /// boundary, less than the 47,984 wei the spot-priced figure overstates it by. The exit buys whole
    /// micro-units of redemption token and parks the fiat left over, so the size is tuned within one
    /// such step. USDC 6 dp and FT wei.
    uint256 internal constant WINDOW_EXPANSION_USDC = 6_982_317_861;
    uint256 internal constant WINDOW_CONTRACTION_FT = 999_987_944_344_734_167_870;

    /// @dev How far below a 6 dp boundary the contraction picker aims the most a removal accepts, RT wei.
    /// The spot price overstated the capacity by tens of thousands of wei, so a state this close under a
    /// boundary is one where that capacity rounded up across it.
    uint256 internal constant WINDOW_BELOW_WEI = 20_000;

    /// @dev How far above a 6 dp boundary the picker aims it, RT wei: a state where a capacity that holds
    /// back more than `CAPACITY_SLACK_WEI` drops a whole dollar.
    uint256 internal constant WINDOW_ABOVE_WEI = 16;

    /// @dev The most steps the contraction picker takes before it settles for the last size it tried.
    uint256 internal constant PICKER_STEPS = 8;

    /// @dev The trade sizes the executable-capacity fuzz draws from.
    uint256 internal constant MIN_TRADE_USDC = 1e6;
    uint256 internal constant MAX_TRADE_USDC = 20_000e6;

    /// @dev How many RT wei the most a removal accepts may exceed one dollar above the capacity: what the
    /// capacity is allowed to hold back from the exact figure. A few wei, since the held-back fiat is
    /// worth a fraction of an RT wei at this fixture's rate; a loose bound would hide an over-cautious
    /// capacity.
    uint256 internal constant CAPACITY_SLACK_WEI = 4;

    MetaVifiHarness internal meta;
    ViFiLens internal lens;
    ERC4626Adapter internal adapter;
    ViFiFactory internal factory;
    TestSwapper internal router;
    ssAMMHook internal hook;
    address internal rateSource;

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedHarness(RR_MAX);
        meta.setVault(lp);
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, Addresses.MORPHO_PRIME_USDC);
        meta.listAdapter(
            address(adapter),
            DataTypes.AdmissionParams(
                type(uint256).max, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        // last, so the fixture deploys every other contract at the address it did before the lens existed
        lens = _deployLens(meta);
    }

    /*  fixture -- `Termination.t.sol`'s, see the file header  */

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _openCurrency(uint256 buffer, string memory currencyName) internal returns (bytes32 id) {
        _fillFloat(PROVISION + PAD);
        hook = _deployHookFor(SSAMM_A);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: currencyName,
                rwaFiat: Addresses.CNGN,
                rateSource: _rateSourceFor(currencyName, rateSource),
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: buffer,
                gamma: GAMMA_30BPS,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_60PCT,
                ssammA: SSAMM_A,
                ssammFee: 0,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: 0,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    function _mintWithFee(bytes32 id, uint256 usdcIn) internal {
        fundUSDC(address(this), usdcIn);
        IERC20(Addresses.USDC).transfer(address(meta), usdcIn);
        meta.exposed_mint(id, usdcIn);
    }

    function _fundedCurrency(uint256 buffer, string memory currencyName, uint256 mintIn) internal returns (bytes32 id) {
        id = _openCurrency(buffer, currencyName);
        _mintWithFee(id, mintIn);
        meta.pushToHub(id, HUB_PUSH);
    }

    /// @dev One funded currency with every idle dollar in the venue, which is the state the hand
    /// derivation in the file header is taken at.
    function _funded() internal returns (bytes32 id) {
        id = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
    }

    /// @dev A fresh strengthening rate and a deep parked-book fixture leave more parked R
    /// than parked fiat can exercise, with P_R below rho. The test harness batches the
    /// balanced add that public depth policy would spread over several cooldown windows.
    function _fiatLimitedCurrency() internal returns (bytes32 id) {
        id = _funded();
        _fillFloat(1_400_000e6);
        meta.pushToHub(id, 1_300_000e6);
        meta.deployHubToHeadroom(id, 1_250_000e6);
        _mockOracleRate(rateSource, id, 50e18);
        meta.exposed_unboundedAddDepth(id, 50_000e6);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));

        DataTypes.Currency memory c = meta.currency(id);
        uint256 rate = _pR(meta, id);
        assertLt(rate, _rho(meta, id), "the pool supplies more fiat per R than exercise needs");
        assertGt(c.zR, Math.mulDiv(c.zF, 1e18, rate), "parked fiat limits the parked exercise");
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
    /// the residual against. A closed entry contributes nothing, as in `_vaultClaimTotal`: its
    /// escrow is the user claim, which the purse identity would misread as headroom (D127).
    function _vaultClaim(bytes32[] memory ids) internal view returns (uint256 total) {
        total = meta.aU();
        for (uint256 i = 0; i < ids.length; i++) {
            DataTypes.Currency memory c = meta.currency(ids[i]);
            if (c.terminated) continue;
            total += c.hU + c.qU + _cU(meta, ids[i]);
        }
    }

    /// @dev THE SUPERSEDED CAPACITY, `ceil((S^res_R + Z_R)/1e12)` -- retired from `terminate`'s
    /// guard and kept for one job only: to be the figure canon's gauge is measured AGAINST
    /// below. `Termination.t.sol:_supersededGauge` is the same helper, where it also pins the
    /// boundary the old predicate refused at.
    function _supersededGauge(bytes32 id) internal view returns (uint256) {
        return Math.ceilDiv(meta.residualDepth(id) + meta.currency(id).zR, 1e12);
    }

    /// @dev A real termination, driven through `terminate` past the boundary its guard now reads:
    /// the pro-rata predicate is registry-wide, so the impairment has to exceed what ALL THREE
    /// entries together could raise before any one of them is asked past its own capacity. There
    /// is deliberately no second way to set the flag.
    /// @dev The governance door's two halves, held by two DISTINCT addresses so a fixture cannot
    /// pass with the gate deleted. `Termination.t.sol` carries the same pair.
    function _cosign(bytes32 id) internal {
        address guardian = makeAddr("guardian");
        governance.grantRole(governance.GUARDIAN_ROLE(), guardian, 0);
        vm.prank(guardian);
        meta.cosignTermination(id);
    }

    function _appointCurator() internal returns (address curator) {
        curator = makeAddr("curator");
        governance.grantRole(governance.CURATOR_ROLE(), curator, 0);
    }

    function _terminatedAmongTwoLive() internal returns (bytes32 dead, bytes32 liveA, bytes32 liveB) {
        dead = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        liveA = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        liveB = _fundedCurrency(ZETA_HALF, "KES", MINT_IN_3);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        // THE DECLARED DOOR, NOT THE COLLATERAL ONE, AND THE ORDER IS WHY. The collateral door is
        // internal now and fires from the raise over the WHOLE registry (D93), so an impairment
        // large enough to open it for `dead` closes its siblings in the same call -- and this
        // fixture exists to leave two of them live. So the closure is declared first, on a solvent
        // protocol, and the impairment follows it. The terminal state is identical either way: the
        // doors differ in their guards and share one process.
        _cosign(dead);
        vm.prank(_appointCurator());
        keeper.declareTermination(dead);
        bytes32[] memory ids = _ids(dead, liveA, liveB);
        _impairTo(_vaultClaim(ids) + lens.liquidCapacityTotal() + SHORTFALL, ids);
    }

    /*  the gauge  */

    /// @dev THE HAND-DERIVED CHECK. `GAUGE` is `9,970 + 37,000/0.95` floored to 6 dp, computed off
    /// three round fixture quantities and a division -- see the file header. The three are
    /// asserted first so the literal is anchored to this state rather than to a run of the
    /// implementation, and the last assertion is the separation that matters: canon's `r*` is
    /// STRICTLY under Definition 8's `S^res_R`, which is why the gauge is 1,168.597901 USD under
    /// the superseded `residualDepth + Z_R`.
    /// @dev Killed by: any change to the gauge's form. Substituting the superseded `residualDepth(id) +
    /// c.zR` moves it to 50,085.966322; dropping the `min` on `r*` moves it to the same place;
    /// dropping `z*` moves it to 38,947.368421.
    function test_publicRemoveDepth_refusesAMaximalGaugeAboveTheNavCap() public {
        bytes32 id = _funded();
        vm.expectPartialRevert(Errors.Core__DepthNavExceeded.selector);
        keeper.removeDepth(id, lens.liquidCapacity(id) * 1e12);
    }

    function test_liquidCapacity_isCanonsEffectiveGaugeToTheUnit() public {
        bytes32 id = _funded();
        DataTypes.Currency memory c = meta.currency(id);
        uint256 rate = _pR(meta, id);

        assertApproxEqAbs(c.zR, PARKED_R, 1e6, "the derivation's first input: Z_R is 9,970 R");
        assertApproxEqAbs(
            Math.mulDiv(c.zF, 1e18, rate), PARKED_F_IN_R, 1e6, "its second: Z_F exercises 46,970 R at P_R"
        );
        assertApproxEqAbs(_rho(meta, id) * 20, rate, 1e3, "its third: genesis prices the vpAMM at rho = P_R/20");

        assertEq(lens.liquidCapacity(id), GAUGE, "9,970 + 37,000/0.95, floored to 6 dp");

        // The pool leg the gauge admitted, WAD: everything above the parked book it started from.
        uint256 rStar = GAUGE * 1e12 - c.zR;
        assertGt(rStar, 0, "not vacuous: r* is a real pool leg rather than a degenerate zero");
        assertLt(rStar, meta.residualDepth(id), "and it is STRICTLY under S^res_R, so the min really bound");
        assertEq(_supersededGauge(id), 50_085_966_322, "and the superseded form reads 1,168.597901 USD higher");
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
    /// @dev THE ONE-UNIT TOLERANCE IS `_pullvpAMM`'s DOCUMENTED FLOOR, not slack. v4 rounds a
    /// removal DOWN, so the pull delivers `Delta_R` or a wei under it; the request sits exactly on
    /// a 6-dp boundary, so losing that wei drops the raised dollars by one raw unit. `assertLe` is
    /// what pins the direction: P8 may deliver a unit less than the gauge promised, never more.
    /// @dev Killed by: the superseded form and every other over-stating mutation, which make the SECOND call
    /// revert `Core__ParkedFiatShortfall`; and by any under-stating one, which makes the FIRST succeed.
    function test_liquidCapacity_isWhatAMaximalForcedRemovalRaises() public {
        bytes32 id = _funded();
        uint256 gauge = lens.liquidCapacity(id);
        assertGt(gauge, 0, "not vacuous: there is capacity to raise");
        uint256 hubBefore = meta.currency(id).hU;

        // One raw unit past the gauge is refused, which is what makes the gauge MAXIMAL rather
        // than merely feasible. Partial, because both payload fields are the pool's rounding to
        // decide and not this test's to predict.
        vm.expectPartialRevert(Errors.Core__ParkedFiatShortfall.selector);
        keeper.removeDepth(id, (gauge + 1) * 1e12);

        (uint256 rExercised, uint256 usdcToHub) = meta.exposed_forcedRemoveDepth(id, gauge * 1e12);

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

    /// @dev Finding 13: P7 can make the parked leg fiat-limited while P_R <= rho. The
    /// quoted capacity then needs a pool pull even when the request is less than Z_R.
    /// Killed by: using min(rOut, Z_R), which skips that pull and reverts Core__ParkedFiatShortfall.
    function test_forcedRemoveDepth_usesThePoolWhenParkedFiatIsTheLimit() public {
        bytes32 id = _fiatLimitedCurrency();
        DataTypes.Currency memory before = meta.currency(id);
        uint256 gauge = lens.liquidCapacity(id);
        uint256 parkedLimit = Math.mulDiv(before.zF, 1e18, _pR(meta, id));
        uint256 pooledBefore = before.rt.balanceOf(Addresses.POOL_MANAGER);
        assertGt(gauge * USDC_TO_WAD_T, parkedLimit, "the quote needs the pool's fiat");
        assertLt(gauge * USDC_TO_WAD_T, before.zR, "the old split would skip the pool");

        vm.expectPartialRevert(Errors.Core__RemovalExceedsResidual.selector);
        keeper.removeDepth(id, (gauge + 1) * USDC_TO_WAD_T);

        (uint256 exercised, uint256 raised) = meta.exposed_forcedRemoveDepth(id, gauge * USDC_TO_WAD_T);
        DataTypes.Currency memory after_ = meta.currency(id);
        assertLe(raised, gauge, "the withdrawal does not exceed the quote");
        assertApproxEqAbs(raised, gauge, 1, "the quoted dollars reach the hub, less pool rounding");
        assertEq(after_.hU, before.hU + raised, "the hub receives the realized dollars");
        assertEq(after_.zR, before.zR - parkedLimit, "only fiat-backed parked R is exercised");
        assertLt(after_.rt.balanceOf(Addresses.POOL_MANAGER), pooledBefore, "the pool leg was used");
        assertApproxEqAbs(exercised, gauge * USDC_TO_WAD_T, 1e6, "the request is exercised");
    }

    function test_forcedRemoveDepth_keepsThePoolWhenParkedFiatCoversTheRequest() public {
        bytes32 id = _fiatLimitedCurrency();
        DataTypes.Currency memory before = meta.currency(id);
        uint256 request = Math.mulDiv(before.zF, 1e18, _pR(meta, id)) / USDC_TO_WAD_T;
        uint256 pooledBefore = before.rt.balanceOf(Addresses.POOL_MANAGER);

        (uint256 exercised, uint256 raised) = meta.exposed_forcedRemoveDepth(id, request * USDC_TO_WAD_T);
        DataTypes.Currency memory after_ = meta.currency(id);
        assertEq(raised, request, "the parked books cover the request exactly");
        assertEq(exercised, request * USDC_TO_WAD_T, "the parked leg has no pool rounding");
        assertEq(after_.zR, before.zR - exercised, "the parked book supplies the whole request");
        assertEq(after_.rt.balanceOf(Addresses.POOL_MANAGER), pooledBefore, "no pool withdrawal is needed");
    }

    /// @dev The same state must work through the loss driver, where a refused P8 would
    /// revert the whole mark before the stage-3 watermark correction can run.
    function test_markYield_raisesThroughFiatLimitedParkedDepth() public {
        bytes32 id = _fiatLimitedCurrency();
        bytes32[] memory ids = new bytes32[](1);
        ids[0] = id;
        DataTypes.Currency memory c = meta.currency(id);
        uint256 parkedUsd = Math.mulDiv(c.zF, 1e18, _pR(meta, id)) / USDC_TO_WAD_T;
        uint256 need = (parkedUsd + lens.liquidCapacity(id)) / 2;
        assertGt(need, parkedUsd, "the raise needs fiat from the pool");
        assertLt(need * USDC_TO_WAD_T, c.zR, "the old split would revert before booking the loss");
        assertGt(need * USDC_TO_WAD_T, meta.nav() * 10 / 10_000, "forced realization exceeds the depth cap");
        _impairTo(_vaultClaim(ids) + need, ids);

        keeper.markYield();
        assertEq(meta.depthNextAt(), 0, "forced realization did not charge the depth cooldown");

        assertFalse(meta.currency(id).terminated, "the available depth covers the loss");
        assertLe(BackingBound.mU(meta, ids), BackingBound.valueAum(meta), "the mark restores backing");
        assertEq(
            _idle() + meta.aycMarked(address(adapter)), BackingBound.mU(meta, ids), "the watermark follows the loss"
        );
        assertEq(keeper.markYield(), 0, "a repeated mark has nothing left to book");
    }

    /// @dev THE OTHER SIDE OF THE SAME BOUNDARY. The superseded capacity is not merely larger, it is
    /// INFEASIBLE: asked for, `removeDepth` refuses, because the exercise leg's fiat comes out of
    /// `Z_F` and `Z_F` is what `r*` is measured against. This is the test that says why the
    /// gauge could not have been built on the old number.
    /// @dev THE REQUEST IS THE SUPERSEDED FIGURE IN WAD, `S^res_R + Z_R`, and not its 6-dp form: the 6-dp
    /// form CEILS, which pushes the pool leg one rounding step past Definition 8's bound and earns
    /// `Core__RemovalExceedsResidual` instead. The substantive claim is the other one -- that the
    /// exercise runs out of FIAT, which is the wall `r*` is measured against -- so the request is
    /// the one that clears the residual check and fails at the fiat.
    /// @dev PINNED BY SELECTOR WITHOUT ITS ARGUMENTS, through `expectPartialRevert` and not a bare
    /// `expectRevert`: both payload fields are functions of what the balanced pull actually
    /// delivered, which is the pool's rounding to decide and not this test's to predict.
    /// @dev Killed by: a gauge that returned the superseded form, which would make the two requests equal
    /// and this call succeed.
    function test_liquidCapacity_stopsWhereTheOldCapacityWouldHaveOverdrawn() public {
        bytes32 id = _funded();
        uint256 oldWad = meta.residualDepth(id) + meta.currency(id).zR;
        assertGt(oldWad / 1e12, lens.liquidCapacity(id), "not vacuous: the two figures really differ here");

        vm.expectPartialRevert(Errors.Core__ParkedFiatShortfall.selector);
        keeper.removeDepth(id, oldWad);
    }

    /// @dev THE SHARPEST SEPARATION IN THE SUITE, and the reachable form of "zero at the
    /// `Delta^max_R` floor". The literal form is NOT reachable: `residualDepth` is the senior arm
    /// of `r*`'s `min` and Lemma 3 (`:389`) puts the fiat arm strictly under it, so the gauge hits
    /// zero while the removal bound is still comfortably positive -- it can never be the other way
    /// round. Measured here: capacity ZERO against a `residualDepth` still reporting over 2,400 R.
    /// @dev The state is reached the only way it can be, by spending the capacity: one maximal P8
    /// empties `Z_R` and leaves `Z_F` at 66,650,670,196,680 wei, which exercises 5e-8 R.
    /// @dev Killed by: the superseded form, which would report 2,471.443555 USD of capacity for a VFE that
    /// cannot raise a cent -- and stage 3a would then demand it and revert.
    function test_liquidCapacity_readsZeroWhileTheRemovalBoundStillReportsDepth() public {
        bytes32 id = _funded();
        meta.exposed_forcedRemoveDepth(id, lens.liquidCapacity(id) * 1e12);

        assertEq(lens.liquidCapacity(id), 0, "the VFE can raise nothing more");
        assertGt(meta.residualDepth(id), 2_400e18, "while Definition 8's bound still admits over 2,400 R");
        assertGt(_supersededGauge(id), 2_400e6, "which is exactly what the superseded form would still have offered");
    }

    /// @dev Canon's Theorem 2 has already realized a terminated entry's position equity, so it is
    /// not a share of what stage 3a can reach -- `_liveEscrowTotal`'s rule and its `:848` citation,
    /// applied to the other half of the vault's claim.
    /// @dev RECORDED HONESTLY: the `terminated` early return is not the only thing holding this at
    /// zero. `terminate` unwinds the whole position, so `residualDepth` is zero afterwards, and it
    /// exercises `Z_F` to the wei, so `z*`'s fiat arm is zero too -- removing the early return
    /// alone leaves the answer unchanged -- and since the touch cancels the parked R (D127) the old
    /// 10,500 R senior reserve is gone too, so even the superseded `residualDepth + Z_R` form reads
    /// zero here. What stands in the closed entry is the user claim in DOLLARS, and that is what
    /// this pins is not capacity: stage 3a must never apportion against a holder's escrow.
    function test_liquidCapacity_isZeroForATerminatedVfe() public {
        (bytes32 dead,,) = _terminatedAmongTwoLive();
        DataTypes.Currency memory c = meta.currency(dead);

        assertTrue(c.terminated, "the fixture really closed it");
        assertGe(c.sU, 10_000e6, "not vacuous: 10,000 dollars of user claim is standing there");
        assertEq(c.zR, 0, "behind no parked R: the touch cancelled it");
        assertEq(lens.liquidCapacity(dead), 0, "and none of it is capacity");
    }

    /// @dev The denominator canon's `:429` apportions across, and the two properties the driver needs
    /// of it: it enumerates the LIVE set alone, and it equals the sum of the per-VFE gauges
    /// exactly, so the shares drawn against it can never total more than it.
    /// @dev THE `== a + b` FORM IS WHAT CARRIES BOTH CLAIMS AT ONCE. It fails high if the closed
    /// entry contributes anything, and it fails low if the total drops a live one -- and because
    /// `a != b` is asserted first, it cannot be satisfied by a total that picked the wrong two.
    /// @dev Killed by, MEASURED: the superseded form with the `terminated` skip dropped (119,644.932644
    /// against 109,144.932644 -- the difference is exactly the closed venue's 10,500 R senior
    /// reserve); and dropping both the skip and `z*`'s `min`, where enumerating the closed entry
    /// underflows and the whole view reverts. NOT claimed: a total that floored the sum instead of
    /// summing floors. The two agree on this fixture -- the live entries' WAD remainders are ~5%
    /// of a 6-dp unit each and do not carry -- so that variant is unkilled here, and the reason
    /// the shipped form is the summed-floors one is the argument above, not a measurement.
    function test_liquidCapacityTotal_sumsTheLiveSetAlone() public {
        (bytes32 dead, bytes32 liveA, bytes32 liveB) = _terminatedAmongTwoLive();
        uint256 a = lens.liquidCapacity(liveA);
        uint256 b = lens.liquidCapacity(liveB);

        assertGt(a, 0, "not vacuous: the first live VFE carries real capacity");
        assertGt(b, 0, "and so does the second");
        assertTrue(a != b, "and they are distinguishable, so a total cannot agree by symmetry");
        assertGt(meta.currency(dead).sU, 0, "not vacuous: the closed entry has an escrow a wrong sum would pick up");

        assertEq(lens.liquidCapacityTotal(), a + b, "the live set, summed as floored per-VFE figures");
    }

    /// @dev `Contraction.t.sol`'s and `Termination.t.sol`'s `_contraction`: moves the holder's
    /// fiat onto the swapper, which pays it through the callback inside its lock.
    function _contraction(bytes32 id, address holder, uint256 exitF, address to) internal {
        DataTypes.Currency memory c = meta.currency(id);
        vm.prank(holder);
        IERC20(address(c.ft)).transfer(address(router), exitF);
        router.contraction(id, exitF, to);
    }

    /// @dev `r*`'s fiat budget arm at the SPOT price, `(Z_F - z* P_R)/(P_R - rho)`, derived in the
    /// test off quantities the core merely reports -- `Depth.t.sol:_parkedFiatCeiling` generalized to
    /// a non-zero `z*`. This is the superseded model, kept for two uses: the old figure that the
    /// non-vacuity assertions compare against, and the reading of which arm the `min` takes. The
    /// contract itself prices the pull at `Y_F/X_R` and holds back two fiat wei, so its arm sits a
    /// few thousand wei from this one at these fixtures, far inside one 6 dp step.
    function _budgetArm(bytes32 id) internal view returns (uint256) {
        return _budgetArmAt(id, _rho(meta, id));
    }

    /// @dev The same arm at a chosen spot price, so the superseded capacity can be read at the price the core
    /// used to read.
    function _budgetArmAt(bytes32 id, uint256 rho) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        uint256 pr = _pR(meta, id);
        uint256 zStar = Math.min(c.zR, Math.mulDiv(c.zF, 1e18, pr));
        return Math.mulDiv(c.zF - Math.mulDiv(zStar, pr, 1e18), 1e18, pr - rho);
    }

    /// @dev `z*`, the parked arm both ceilings share.
    function _zStar(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        return Math.min(c.zR, Math.mulDiv(c.zF, 1e18, _pR(meta, id)));
    }

    /// @dev HOW FINELY THE SPOT-PRICED BUDGET ARM CAN BE READ AT ALL, in wei, and it is the number
    /// that decides whether comparing the two ceilings means anything at a given state. The arm is
    /// `(Z_F - z* P_R)/(P_R - rho)`, so `d(arm)/d(rho) = arm/(P_R - rho) ~ X_R/(P_R - rho)` --
    /// an amplification of 3.26e19 on the drained fixture, i.e. 32.6 wei of arm for every
    /// WAD-unit of error in `rho`. And `rho` carries error: MEASURED at the drained state, it
    /// sits 57.26 WAD-units off the position's own `Y_F/X_R` (`RHO_ULP_WAD` carries the split),
    /// which is 1,868 wei of arm -- against a real Lemma 3 margin of 52.66 wei. So even the run
    /// that PASSES reads a gap of 1,921 wei that is 97% representation error. `RHO_ULP_WAD` is a
    /// round bound covering that state and the `--isolate` one.
    function _armResolutionWei(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        uint256 xR = c.rt.balanceOf(Addresses.POOL_MANAGER);
        return Math.mulDiv(xR, RHO_ULP_WAD, _pR(meta, id) - _rho(meta, id));
    }

    /// @dev The two claims that together say the `min` took the budget arm and did not merely tie:
    /// `S^res_R` was STRICTLY the larger of the two, by a margin `rho`'s resolution cannot
    /// account for, and the gauge is `z* + budgetArm` exactly. Returns the gap so a caller can
    /// show it narrowing.
    function _assertBudgetArmBinds(bytes32 id, string memory at) internal returns (uint256 gap) {
        uint256 zStar = _zStar(id);
        uint256 arm = _budgetArm(id);
        uint256 sRes = meta.residualDepth(id);
        assertGt(sRes, arm, string.concat(at, ": S^res_R is STRICTLY the larger arm"));
        gap = sRes - arm;
        assertGt(gap, _armResolutionWei(id), string.concat(at, ": and by more than rho can resolve"));
        // The contract prices the pull at the position's own ratio, so its figure equals the spot-priced
        // one only to within one 6 dp unit; an exact match would be luck of the floor.
        assertApproxEqAbs(
            lens.liquidCapacity(id), (zStar + arm) / 1e12, 1, string.concat(at, ": and the min took the budget one")
        );
        emit log_named_uint(string.concat("gap S^res_R - budget arm, wei @ ", at), gap);
    }

    /// @dev WHAT IS TRUE AT THE `W_F -> 0` BOUNDARY, WHERE `_assertBudgetArmBinds` IS NOT. The
    /// two ceilings have converged to inside the arm's own resolution, so WHICH of them the `min`
    /// selects is not a fact about the protocol -- it is a fact about the last bit of `rho`, and
    /// it reverses under a 43-wei perturbation of `Y_F`. What replaces the ordering claim is the
    /// reason the ordering stopped mattering: the gauge floors to 6 dp, and by the time the two
    /// ceilings can trade places they differ by ~1e4 wei against a floor of 1e12, so BOTH ARMS
    /// PRODUCE THE SAME NUMBER. That is the assertion -- not an inequality that happens to hold.
    /// @dev WHICH MEANS THE OUTER `min` IS NOT KILLED HERE, AND MEASURED, IT IS NOT KILLED
    /// ANYWHERE: replacing `Math.min(sRes, ...)` with the budget arm alone leaves the suite at
    /// 440 green in both `forge test` and `forge test --isolate`. It stays regardless, and the
    /// justification is canon rather than mutation -- `r*` IS a `min` (`:774`), and
    /// `residualDepth`'s bound is the wall that holds if a future passage breaks the identity
    /// this test's own docblock rests on. AGENTS.md section 11 admits a guard when "a call can
    /// plausibly succeed while violating it"; the identity is exactly what makes that
    /// implausible TODAY, and exactly what a new passage could remove.
    /// Returns the unsigned gap so the caller can show the convergence.
    function _assertArmsConverged(bytes32 id, string memory at) internal returns (uint256 gap) {
        uint256 zStar = _zStar(id);
        uint256 arm = _budgetArm(id);
        uint256 sRes = meta.residualDepth(id);
        gap = sRes > arm ? sRes - arm : arm - sRes;

        assertLe(gap, _armResolutionWei(id), string.concat(at, ": the two ceilings are inside rho's resolution"));
        assertEq(
            (zStar + sRes) / 1e12,
            (zStar + arm) / 1e12,
            string.concat(at, ": so both arms floor to the same gauge and neither ordering is a behaviour")
        );
        assertEq(lens.liquidCapacity(id), (zStar + sRes) / 1e12, string.concat(at, ": which is what it reports"));
        emit log_named_uint(string.concat("|gap| S^res_R - budget arm, wei @ ", at), gap);
    }

    /// @dev DEFINITION 8's BOUND IS THE ARM THE `min` DOES NOT TAKE WHILE THERE IS MATERIAL FIAT
    /// IN CIRCULATION, AND THAT IS A THEOREM IN R RATHER THAN A PROPERTY OF THIS FIXTURE -- but
    /// it is a theorem in R and the contract compares two INTEGERS, which is the distinction this
    /// test now puts on the record. The fiat partition `S_F = W_F + Y_F + Z_F` (`:148`) with
    /// `P_R = S_F/S_R` and `S_R = X_R + Z_R` gives the IDENTITY
    /// `Z_F - Z_R P_R = (P_R - rho)X_R - W_F`, so the budget arm is `X_R - W_F/(P_R - rho)` while
    /// `S^res_R` is `X_R - x(W_F)` -- and canon's Lemma 3 (`:389`),
    /// `x(y) < y/(P_R + rho) <= y/(P_R - rho)`, makes the first STRICTLY the smaller for every
    /// `W_F > 0`. `Z_F` is not a free variable that a fixture could raise against a small pool:
    /// the identity ties it to `X_R`.
    /// @dev THE MARGIN THAT THEOREM LEAVES IS `W_F * 2 rho / (P_R^2 - rho^2)`, WHICH GOES TO ZERO
    /// WITH `W_F` WHILE THE ARM'S OWN RESOLUTION DOES NOT. The identity holds only for a `rho`
    /// equal to `Y_F/X_R` exactly, and at the drained state below the core's `rho` sits 57.26
    /// WAD-units away from it -- almost all of it the range truncation rather than `rho()`'s own
    /// floors, which `RHO_ULP_WAD` splits. `_armResolutionWei` carries the amplification:
    /// `d(arm)/d(rho) ~ X_R/(P_R - rho)` is 3.26e19 there, so those 57.26 units are 1,868 wei of
    /// arm against a real margin of 52.66 wei -- the gap the passing run reports as 1,921 is 97%
    /// representation error. MEASURED both ways: plain `forge test` reads +1,921 wei and
    /// `--isolate`, which perturbs `Y_F` by 43 wei, reads -36,483 -- the same state, the ordering
    /// reversed, because below `W_F ~ 4.8e8` wei the comparison is not resolvable at all.
    /// `--isolate` is the perturbation, not the cause; plain was passing on the right side of a
    /// coin-flip.
    /// @dev SO THE TEST WALKS THE SURFACE TO THAT BOUNDARY AND CHANGES ITS CLAIM WHEN IT ARRIVES.
    /// Three states with genuinely different `X_R`, `rho` and `W_F`: the funded fixture (gap
    /// 1,168.60 R), the same VFE after a pool-reaching P8 has moved both pool legs -- at both of
    /// which the budget arm binds by more than `rho` can resolve -- and a currency whose
    /// circulating fiat one ordinary exit has taken to ~449,103 wei, where the two have converged
    /// INSIDE that resolution and the facts left are that they converged and that both arms floor
    /// to the same gauge. That is canon's own `W_F -> 0` boundary, "P8 drains `X_R` flat"
    /// (`:406`), reached rather than approached.
    /// @dev WHAT IT IS FOR. `residualDepth`'s arm cannot be killed by a mutation (dropping it
    /// leaves the suite green), so this is what stands in its place: it pins that the arm is
    /// unselected BECAUSE of the identity above wherever the identity is legible, and it fails
    /// the day a new passage breaks that identity and lets Definition 8's bound become the
    /// binding one silently at a state where the margin is real.
    /// @dev Killed by: dropping the fiat budget from the `min` (`rStar = sRes`), and flipping the
    /// branch sign, which lands on the same value. Both die at the funded fixture, the first
    /// state they reach -- MEASURED as the failure, rather than inferred for the later two.
    function test_liquidCapacity_takesTheFiatBudgetArmDownToRhosResolution() public {
        bytes32 id = _funded();
        uint256 wide = _assertBudgetArmBinds(id, "the funded fixture");

        // A POOL-REACHING P8, so the next reading is taken against a different `X_R` and `rho`
        // rather than the same state twice: a parked-only removal would leave both untouched.
        uint256 xRBefore = meta.currency(id).rt.balanceOf(Addresses.POOL_MANAGER);
        keeper.removeDepth(id, meta.currency(id).zR + 5_000e18);
        assertLt(meta.currency(id).rt.balanceOf(Addresses.POOL_MANAGER), xRBefore, "the pull really moved X_R");
        _assertBudgetArmBinds(id, "after a pool-reaching P8");

        // And the extreme: once the Issuer has walked its genesis `W_F` out of the ssAMM (D116,
        // D117), one ordinary exit through `contraction` takes the circulating supply to wei.
        // `Termination.t.sol`'s state. A one-day `tau` keeps the warp inside the gate's `tauStale`.
        hookTau = 1 days;
        bytes32 drained = _openCurrency(ZETA_HALF, "WFX");
        _exitGenesisBook(meta, drained);
        DataTypes.Currency memory a = meta.currency(drained);
        // The holder keeps back the residue the exit refunded before D111 swept it to `Z_F`
        // (`Termination.t.sol`'s `DRAINED_KEEP`); a full exit would now leave exactly zero.
        _contraction(drained, issuer, a.ft.balanceOf(issuer) - 449_146, issuer);
        assertLt(a.ft.balanceOf(issuer), 1e6, "not vacuous: W_F really is wei now, not the 1.4e25 it started at");
        assertGt(a.ft.balanceOf(issuer), 0, "and it is a real state rather than a contrived zero");
        uint256 narrow = _assertArmsConverged(drained, "W_F all but gone");

        assertLt(narrow, wide / 1e15, "the two arms converge as W_F does, which is Lemma 3's boundary");
    }

    /*  stage 3a -- the driver  */
    /// @dev `S_R` for one VFE, WAD -- the ONE quantity that says what a realization actually took
    /// out of THIS entry, whichever leg it came from. `_removeDepth` burns `rExercised` off the
    /// redemption supply whether the R came from the parked book alone or from a balanced pull
    /// first, so a `Z_R` reading alone would miss the pool leg and an `X_R` reading would miss
    /// the parked one. Divided by `USDC_TO_WAD` it is exactly the dollars that entry raised.
    function _sR(bytes32 id) internal view returns (uint256) {
        return meta.currency(id).rt.totalSupply();
    }

    /// @dev The two buckets the write-down must and must not touch, summed over the registry:
    /// canon's `H_U` stage row `(0,0,0,0,-y | 0,-y)` and the convergence purse the `C_U` stage
    /// row spends LAST (`:429`).
    function _hubAndPurse(bytes32[] memory ids) internal view returns (uint256 hub, uint256 purse) {
        for (uint256 i = 0; i < ids.length; i++) {
            hub += meta.currency(ids[i]).hU;
            purse += _cU(meta, ids[i]);
        }
    }

    /// @dev Two funded VFEs with DELIBERATELY unequal gauges, registered in this order. `NGN`
    /// takes `MINT_IN` and `GHS` `MINT_IN_2`, and the mint lands in the parked books, so the two
    /// differ by exactly `10,000 - 4,000` USD of `Z_R` and by nothing else -- see `GAUGE_B`.
    function _twoLive() internal returns (bytes32 a, bytes32 b, bytes32[] memory ids) {
        a = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        b = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        ids = new bytes32[](2);
        ids[0] = a;
        ids[1] = b;
    }

    /// @dev Three funded VFEs, the same recipe with a third mint. Registration order is
    /// `NGN, GHS, KES`, which matters: the sweep places what pass 0's floors left in exactly
    /// that order, so the FIRST entry carries it and the other two do not.
    function _threeLive() internal returns (bytes32 a, bytes32 b, bytes32 c, bytes32[] memory ids) {
        a = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        b = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        c = _fundedCurrency(ZETA_HALF, "KES", MINT_IN_3);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        ids = _ids(a, b, c);
    }

    /// @dev THE PRIMARY TEST, AND EVERY NUMBER IN IT IS DERIVED BEFORE IT IS ASSERTED. The two
    /// gauges come off the file header's derivation with one input changed -- `GHS` is minted
    /// `MINT_IN_2` instead of `MINT_IN`, so its parked book is `3,988` R against `9,970`, while
    /// the surplus parked fiat is the SAME `37,000` R on both (it comes from the genesis
    /// provision, which is `PROVISION` for both). So `GAUGE_B = 3,988 + 37,000/0.95` on the
    /// header's own three round numbers, and the denominator is the sum. The impairment is then
    /// sized to leave EXACTLY `UNMET` past the whole Vault claim, and the two shares are
    /// `UNMET * gauge_i / total` floored -- computed by hand, asserted as literals.
    /// @dev THE DRAWS ARE ASSERTED EXACTLY, INCLUDING THE ROUNDING, RATHER THAN WITHIN A BAND.
    /// `GHS`'s share is larger than its parked book, so its pull reaches the pool and v4 rounds
    /// a removal DOWN: it raises one wei under the request, which floors to one 6-dp unit less,
    /// hence `SHARE_B - 1`. Pass 0 therefore ends one unit short of that plus the one unit the
    /// two floored shares already left, and the sweep places BOTH on `NGN`, first in
    /// registration order, hence `SHARE_A + 2`. Every term of that is a named mechanism, so it
    /// is written as an equality; a tolerance here would be a two-unit hole in the one assertion
    /// that says the driver demanded what the view published.
    /// @dev Killed by: swapping pass 0 for a first-come drain, which gives `NGN` the whole
    /// `10,000` and `GHS` nothing; by weighting on anything but the gauge; and by any change to
    /// `liquidCapacity` itself, which moves the two anchored literals.
    function test_realizeForLoss_splitsTheResidualProRataAcrossUnequalCapacities() public {
        (bytes32 a, bytes32 b, bytes32[] memory ids) = _twoLive();

        // The derivation's inputs for the SECOND VFE, anchored exactly as the header anchors the
        // first: a parked book of 3,988 R against parked fiat that exercises 40,988 R, so the
        // surplus is the same 37,000 R and only `z*` differs.
        DataTypes.Currency memory cb = meta.currency(b);
        assertApproxEqAbs(cb.zR, 3_988e18, 1e6, "GHS's Z_R is 3,988 R");
        assertApproxEqAbs(
            Math.mulDiv(cb.zF, 1e18, _pR(meta, b)), 40_988e18, 1e6, "and its Z_F exercises 40,988 R at P_R"
        );
        assertEq(lens.liquidCapacity(a), GAUGE, "so NGN's gauge is the header's 9,970 + 37,000/0.95");
        assertEq(lens.liquidCapacity(b), GAUGE_B, "and GHS's is 3,988 + the same 37,000/0.95");
        assertEq(lens.liquidCapacityTotal(), GAUGE + GAUGE_B, "and the denominator is their sum");

        _impairTo(_vaultClaim(ids) + UNMET, ids);
        assertEq(lens.realizationShare(a), SHARE_A, "10,000 * 48,917.368421 / 91,852.736842");
        assertEq(lens.realizationShare(b), SHARE_B, "and 10,000 * 42,935.368421 / 91,852.736842");

        uint256 sA = _sR(a);
        uint256 sB = _sR(b);
        (uint256 realized, uint256 unrealized) = keeper.realizeForLoss();

        assertEq(realized, UNMET, "the whole residual past the Vault claim, and to the unit");
        assertEq(unrealized, 0, "with nothing left for a terminating door to make up");
        uint256 tookA = (sA - _sR(a)) / USDC_TO_WAD_T;
        uint256 tookB = (sB - _sR(b)) / USDC_TO_WAD_T;
        assertEq(tookA + tookB, UNMET, "the two draws are the residual exactly, summed");
        assertEq(tookB, SHARE_B - 1, "GHS: its share, less the one unit v4's floor cost its pool leg");
        assertEq(tookA, SHARE_A + 2, "NGN: its share, plus the two units the sweep placed on it");
        _assertRLocation(a, "NGN");
        _assertRLocation(b, "GHS");
    }

    /// @dev CANON'S R-LOCATION INVARIANT `S_R = X_R + Z_R` (`:150`), asserted from OUTSIDE the
    /// primitive on every entry the driver touched. `_removeDepth` checks it at its own FRE-PI P
    /// step per call; this is what fails if that check is ever removed, and it is the only place
    /// the property is asserted after a MULTI-VFE transaction rather than a single removal.
    function _assertRLocation(bytes32 id, string memory at) internal view {
        DataTypes.Currency memory c = meta.currency(id);
        assertEq(
            c.rt.totalSupply(),
            c.rt.balanceOf(Addresses.POOL_MANAGER) + c.zR,
            string.concat(at, ": S_R = X_R + Z_R after the driver")
        );
        assertEq(c.xR, c.rt.balanceOf(Addresses.POOL_MANAGER), string.concat(at, ": '+L+'"));
    }

    /// @dev OVER-REALIZING IS THE FAILURE MODE THIS STAGE EXISTS TO AVOID, so the test measures
    /// what was SPARED and not only what was taken. Canon stops stage 3a "at the residual"
    /// (`:429`): every dollar past `unmet` would convert pool depth users redeem against into hub
    /// dollars that nothing books. Here the registry can raise 91,852.736842 and the impairment
    /// asks for 10,000, so 89% of the capacity must still be standing afterwards.
    /// @dev AND `M_U` FALLS BY EXACTLY `realized`, WHICH IS THE OTHER HALF OF THE SAME CLAIM. The
    /// pulls themselves are `E_U`-neutral -- `_removeDepth` moves `S_U` into `H_U` -- so the only
    /// thing that can move the bound is the `H_U` write-down row, and it must move it by the
    /// realized amount and no more. A driver that absorbed twice, or absorbed a figure it did not
    /// raise, breaks this line and not the one above it.
    /// @dev AND WHICH BUCKET IS PINNED SEPARATELY FROM HOW MUCH, BECAUSE `M_U` CANNOT TELL THEM
    /// APART. Every stage of the Vault claim carries `Delta E_U = -y`, so absorbing the proceeds
    /// through the `C_U` row instead of the `H_U` one moves `M_U` by exactly the same amount --
    /// MEASURED, that substitution left the whole suite green before these two lines were added.
    /// It is not a harmless equivalence: canon spends the purse LAST because "a collateral event
    /// degrades repricing capacity only as a final resort" (`:429`), and it names the `H_U` row
    /// for stage 3a's proceeds outright. So the hub is asserted to end exactly where it started
    /// -- it received `realized` and gave `realized` back -- and the purse to be untouched.
    /// @dev THE EVENT IS PINNED HERE AND NOT ELSEWHERE, because this is the one fixture where
    /// all three of its fields are exact: a gross residual the fixture SIZED, a registry that
    /// covers the post-claim remainder in full, and therefore a zero shortfall. Pinning it
    /// against a state with rounding would weaken the assertion to an approximation, and an
    /// event that reports an approximate `realized` is worth less than no event.
    /// @dev Killed by: `need = total` in place of the residual, which drains the whole registry
    /// for a 10,000-dollar loss; by dropping the `_absorbStage` call, which leaves `M_U` flat; by
    /// absorbing through the `Q_U` or `C_U` stage, which spends the wrong bucket; and by emitting
    /// the post-claim remainder as `residual`, which is the field's easiest wrong reading.
    function test_realizeForLoss_stopsAtTheResidualAndSparesTheRest() public {
        (bytes32 a, bytes32 b, bytes32[] memory ids) = _twoLive();
        uint256 totalBefore = lens.liquidCapacityTotal();
        uint256 claim = _vaultClaim(ids);
        _impairTo(claim + UNMET, ids);
        uint256 mBefore = BackingBound.mU(meta, ids);

        (uint256 hubBefore, uint256 purseBefore) = _hubAndPurse(ids);
        assertGt(hubBefore, 0, "not vacuous: there is a hub to land in");
        assertGt(purseBefore, 0, "and a purse a wrong row could reach");

        // All three fields are known exactly here, which is why the event is pinned in THIS
        // test: `_impairTo` sized the gross residual, the registry covers it, and nothing is
        // left over. `residual` is the GROSS impairment and not the post-claim remainder --
        // the same scale `markYield` and `terminate` report on, and strictly larger than
        // `realized + unrealized`.
        vm.expectEmit(address(meta));
        emit IRealizer.Realized(claim + UNMET, UNMET, 0);
        (uint256 realized,) = keeper.realizeForLoss();

        assertEq(realized, UNMET, "it raised the residual");
        assertEq(mBefore - BackingBound.mU(meta, ids), realized, "and M_U fell by exactly that, through the H_U row");
        (uint256 hubAfter, uint256 purseAfter) = _hubAndPurse(ids);
        assertEq(hubAfter, hubBefore, "the hub took the proceeds in and the H_U row took them straight out");
        assertApproxEqAbs(
            purseAfter, purseBefore, 4, "and the purse is untouched, bar P8's own favour-the-protocol dust"
        );
        assertApproxEqAbs(
            lens.liquidCapacityTotal(), totalBefore - realized, 4, "so the capacity spent is the capacity needed"
        );
        assertGt(lens.liquidCapacity(a), 38_000e6, "NGN is still a deep venue");
        assertGt(lens.liquidCapacity(b), 38_000e6, "and so is GHS");
    }

    /// @dev THE STAGE IS THE ONE THAT SPARES VENUES, SO A VFE WITH NOTHING LEFT MUST BE ASKED FOR
    /// NOTHING. `GHS` is taken to its `Delta^max_R` floor first, through the one door that can do
    /// it -- a maximal `removeDepth`, the maximal-pull state -- and the impairment then
    /// arrives. Its share is zero because the DENOMINATOR already excludes it, and `NGN` carries
    /// the whole need in consequence.
    /// @dev THE SHARP CLAIM IS THAT `GHS` IS UNTOUCHED TO THE WEI, and it is sharp because
    /// Definition 8's bound still reports real depth there: `residualDepth` reads over 2,400 R
    /// (measured) while the gauge reads zero. A driver weighted on the superseded
    /// `residualDepth + Z_R` would apportion a share to it and `_removeDepth` would answer
    /// `Core__ParkedFiatShortfall` -- so this test fails by REVERTING under that mutation, not by an
    /// assertion.
    /// @dev Killed by: weighting on anything that reports capacity for a spent VFE; by dropping
    /// the per-VFE cap, which lets the sweep reach into a book that cannot fund an exercise.
    function test_realizeForLoss_leavesAVfeAtItsFloorUntouched() public {
        (bytes32 a, bytes32 b, bytes32[] memory ids) = _twoLive();
        meta.exposed_forcedRemoveDepth(b, lens.liquidCapacity(b) * USDC_TO_WAD_T);

        assertEq(lens.liquidCapacity(b), 0, "GHS can raise nothing more");
        assertGt(meta.residualDepth(b), 2_400e18, "while Definition 8's bound still admits over 2,400 R");
        assertGt(lens.liquidCapacity(a), 0, "not vacuous: NGN can still carry the whole need");

        _impairTo(_vaultClaim(ids) + UNMET, ids);
        assertEq(lens.realizationShare(b), 0, "so stage 3a asks the spent venue for nothing");
        assertEq(lens.realizationShare(a), UNMET, "and the live one for all of it");

        uint256 sB = _sR(b);
        uint256 zB = meta.currency(b).zR;
        uint256 sA = _sR(a);
        (uint256 realized,) = keeper.realizeForLoss();

        assertEq(_sR(b), sB, "GHS's redemption supply did not move by a wei");
        assertEq(meta.currency(b).zR, zB, "nor did its parked book");
        assertApproxEqAbs((sA - _sR(a)) / USDC_TO_WAD_T, UNMET, 1, "NGN raised the whole residual alone");
        assertApproxEqAbs(realized, UNMET, 1, "which is what the driver reports");
    }

    /// @dev AN ESCALATING MARK RUNS ONLY UNDER THE KEEPER'S FRESH LOCK (D114). The raise it fires
    /// unwinds depth and prices the collateral door off live reserves, so the core refuses the mark
    /// from anyone but the bound keeper, and the permissionless keeper entry opens a lock that
    /// nothing can precede in the same lock. Driven through the escalation, which is the case that touches the pool.
    function test_markYield_escalatesOnlyUnderTheKeepersLock() public {
        (,, bytes32[] memory ids) = _twoLive();
        _impairTo(_vaultClaim(ids) + UNMET, ids);
        address nobody = makeAddr("nobody");

        vm.prank(nobody);
        vm.expectRevert(Errors.Core__NotKeeper.selector);
        meta.markYield();

        vm.prank(nobody);
        keeper.markYield();
        assertLe(BackingBound.mU(meta, ids), BackingBound.valueAum(meta), "the escalation ran and closed the gap");
    }

    /// @dev THE BACKING BOUND IS RESTORED BY THIS FUNCTION FOLLOWED BY THE MARK, AND NOT BY
    /// EITHER ALONE -- which is the sequencing canon's five stages imply once stage 3 is a
    /// separate door. `markYield` runs stages 1 and 2 and REVERTS at stage 3, so its debits
    /// unwind and the Vault claim is intact when this is called; the driver raises only what sits
    /// PAST that claim; the second mark then books the claim itself. `M_U <= value(AUM)` (`:154`)
    /// is what the pair is for, and canon says the bound "is maintained through *both* directions
    /// of the mark".
    /// @dev THE THREE-TRANSACTION DANCE IS NOW ONE CALL, AND THIS TEST IS WHERE IT SHOWS.
    /// It used to pin the refusal with its full payload and then run the recovery by hand -- mark,
    /// raise, mark -- which was the defect written down as a procedure: between the first two the
    /// bound stayed violated with nothing booked. The mark books what the ladder can take, reports
    /// the shortfall and runs the raise itself, so the bound is restored inside the first call.
    /// @dev THE HAND-RUN SEQUENCE IS STILL ASSERTED TO BE A NO-OP AFTERWARDS, because a keeper who
    /// runs it out of habit must not move anything: the raise finds nothing due and the mark finds
    /// the books square.
    /// @dev Killed by: dropping the escalation, which leaves the bound violated after the first
    /// call; by the driver taking from a stage other than `H_U`, which double-spends a bucket
    /// stage 2 is about to need.
    function test_markYield_restoresTheBackingBoundInOneCall() public {
        (,, bytes32[] memory ids) = _twoLive();
        uint256 claim = _vaultClaim(ids);
        _impairTo(claim + UNMET, ids);

        assertGt(BackingBound.mU(meta, ids), BackingBound.valueAum(meta), "not vacuous: the bound really is violated");
        // The escalation unwinds depth, so the mark needs a lock (D104): the keeper opens one.
        keeper.markYield();

        assertLe(BackingBound.mU(meta, ids), BackingBound.valueAum(meta), "M_U <= value(AUM), both directions closed");

        // The old sequence, run by hand afterwards, has nothing left to do: the raise refuses
        // BY NAME because nothing is due -- the payload's `residual` is zero -- and the mark is a
        // no-op. That refusal is the raise's own door speaking, not the mark's old one.
        vm.expectPartialRevert(Errors.Core__ForcedRealizationNotRequired.selector);
        keeper.realizeForLoss();
        assertEq(keeper.markYield(), 0, "and the mark finds the books square");
    }

    /// @dev THE RAISE MOVES THE WATERMARK BY WHAT IT WROTE DOWN (2026-10-08 audit finding 7). Stage 3a
    /// writes `H_U` down by `realized` while custody stands still, so `idle + aycMarked == M_U`
    /// (`WaterfallLib`'s identity) holds only if the watermark falls by the same amount. And the
    /// reason it matters is the recovery: once the venue returns to its old value, canon's mark
    /// books the whole loss back (`:429`), which it can only do against a watermark that fell with it.
    /// @dev Killed by: leaving `aycMarked` alone in `_raise`, which leaves the identity off by
    /// `realized` and the recovery short by the same.
    function test_markYield_raiseLowersTheWatermarkByWhatItRealized() public {
        (,, bytes32[] memory ids) = _twoLive();
        uint256 mBefore = BackingBound.mU(meta, ids);
        assertEq(_idle() + meta.aycMarked(address(adapter)), mBefore, "fixture: the identity holds going in");

        uint256 claim = _vaultClaim(ids);
        uint256 shortfall = lens.liquidCapacityTotal() / 2;
        uint256 residual = claim + shortfall;
        _impairTo(residual, ids);
        keeper.markYield();
        assertLt(BackingBound.mU(meta, ids), mBefore - claim, "not vacuous: the raise wrote down past the Vault claim");
        assertEq(
            _idle() + meta.aycMarked(address(adapter)), BackingBound.mU(meta, ids), "the identity holds after the raise"
        );

        vm.clearMockedCalls(); // the venue recovers to its old value
        // The recovery is a gain like any other: no time has passed since the last mark, so none of it books yet
        assertEq(keeper.markYield(), 0, "a recovery in the block of the loss waits for time to pass");
        vm.warp(vm.getBlockTimestamp() + 7 days);
        uint256 allowance = _weekAllowance();
        uint256 y = keeper.markYield();
        assertApproxEqAbs(y, allowance, ids.length, "the mark books one week's allowance of the recovery");
        assertLt(y, residual, "and the rest of the loss waits for later marks");
        assertApproxEqAbs(
            BackingBound.mU(meta, ids), mBefore - residual + y, ids.length, "the books carry what was booked back"
        );
    }

    /// @dev What one mark after a week may book for the impaired venue: its base, the larger of its watermark and
    /// principal, at the listed rate for seven days
    function _weekAllowance() internal view returns (uint256) {
        uint256 base = Math.max(meta.aycMarked(address(adapter)), adapter.principal());
        return Math.mulDiv(base, TEST_GAIN_RATE_BPS * 7 days, 10_000 * 365 days);
    }

    function test_markYield_raiseLowersOnlyTheImpairedVenueWatermark() public {
        (,, bytes32[] memory ids) = _twoLive();
        FaultyAYCAdapter healthy = new FaultyAYCAdapter(address(meta), Addresses.USDC);
        _listAboveTheRamp(
            meta,
            address(healthy),
            DataTypes.AdmissionParams(
                OPEN_CAP, MAX_GAIN_BPS, TEST_GAIN_RATE_BPS, 21 days, 7 days, TEST_READ_GAS, TEST_WRITE_GAS
            )
        );
        _fillFloat(10_000e6);
        meta.deployIdle(address(healthy), 9_000e6); // the extra float raises the buffer floor, so 1,000 stay idle

        uint256 healthyMark = meta.aycMarked(address(healthy));
        uint256 impairedMark = meta.aycMarked(address(adapter));
        uint256 mBefore = BackingBound.mU(meta, ids);
        uint256 residual = _vaultClaim(ids) + lens.liquidCapacityTotal() / 2;
        _repriceVenue(mBefore - _idle() - healthyMark - residual);

        keeper.markYield();
        assertEq(meta.aycMarked(address(healthy)), healthyMark, "the healthy venue keeps its mark");
        assertLt(meta.aycMarked(address(adapter)), impairedMark, "stage 3 lowers the impaired venue mark");
        assertEq(
            _idle() + meta.aycMarked(address(adapter)) + meta.aycMarked(address(healthy)),
            BackingBound.mU(meta, ids),
            "the aggregate watermark follows the booked loss"
        );

        vm.clearMockedCalls();
        vm.warp(vm.getBlockTimestamp() + 7 days);
        uint256 allowance = _weekAllowance();
        uint256 y = keeper.markYield();
        assertApproxEqAbs(y, allowance, ids.length, "the recovery books one week's allowance of the impaired venue");
        assertLt(y, residual, "and the rest of the loss waits for later marks");
        assertEq(meta.aycMarked(address(healthy)), healthyMark, "recovery leaves the healthy venue unchanged");
    }

    /// @dev WHAT STAGE 3a CANNOT RAISE IS NAMED RATHER THAN SWALLOWED, because it is the number
    /// that tells an operator a VFE has to close. The impairment here asks for the whole
    /// registry's capacity plus 5,000 dollars: every live VFE goes to its `Delta^max_R` floor,
    /// which is canon's own trigger -- a VFE that "must dip past its liquid capacity into the
    /// `Delta^max_R` reserve ... is no longer a functioning venue and terminates" (`:429`) -- and
    /// `unrealized` is what `terminate` then has to make up.
    /// @dev AND PAST STAGE 3 THE RESIDUAL BELONGS TO CANON'S STAGE 4 (Beta) AND STAGE 5 (the fiat
    /// write-down). The same raise writes the rent off whole, then the rest off the holders' claims,
    /// which it books as a cut they are paid net of -- so `unrealized`, the part past both, is zero,
    /// and the bound is closed once the mark has spent the Vault's take.
    /// @dev IT IS ALSO WHERE THE SHORT REGIME'S PER-VFE DEMAND IS PINNED, since
    /// `test_realizationShare_isWhatTheDriverDemandsToTheUnit` can only reach the covering one --
    /// see the comment on the assertions below for why the two regimes need different forms of
    /// the same claim.
    /// @dev Killed by: capping `need` at `unmet` without the `total` arm, which would make the
    /// driver claim it raised 96,852 dollars; by reporting what the positions could not raise as
    /// `unrealized` while the rent and the holders' claims still stand behind it.
    function test_realizeForLoss_namesTheResidualNoLiveVfeCanCarry() public {
        (bytes32 a, bytes32 b, bytes32[] memory ids) = _twoLive();
        uint256 total = lens.liquidCapacityTotal();
        assertGt(total, 0, "not vacuous: there is capacity to exhaust");
        _impairTo(_vaultClaim(ids) + total + SHORTFALL, ids);

        // The SHORT regime's demand, stated exactly rather than through the draws. Past `total`
        // every pass-0 share exceeds its own capacity, so `min(share, capacity)` resolves to the
        // capacity for EVERY VFE at once -- there is no mixed regime, since `share_i <= cap_i`
        // iff `need <= total` and that is one condition for the whole registry. What the driver
        // demanded is therefore "all of it", and the exact form of that claim is that no
        // capacity is left behind. The draws themselves cannot be exact here: draining a VFE
        // flat necessarily reaches its pool, and v4 floors that removal by a wei.
        assertGt(lens.realizationShare(a), lens.liquidCapacity(a), "NGN is asked past its capacity");
        assertGt(lens.realizationShare(b), lens.liquidCapacity(b), "and so is GHS");

        (uint256 realized, uint256 unrealized) = keeper.realizeForLoss();

        assertEq(lens.liquidCapacity(a), 0, "NGN was drained flat: the driver demanded the whole cap");
        assertEq(lens.liquidCapacity(b), 0, "and so was GHS");
        assertLe(realized, total, "and never more than the registry could raise");
        assertGe(realized, total - 2, "less at most the one wei each pool leg's floor cost");
        assertEq(meta.currency(a).bU + meta.currency(b).bU, 0, "what they could not raise took the rent whole");
        assertEq(unrealized, 0, "and the holders' claims stand behind the rest, so nothing is unmet");

        assertGt(meta.currency(a).sLossU + meta.currency(b).sLossU, 0, "the rest was written off the holders' claims");
        keeper.markYield();
        assertApproxEqAbs(
            BackingBound.mU(meta, ids),
            BackingBound.valueAum(meta),
            2,
            "and nothing stands unbooked once the mark has spent the Vault's take"
        );
    }

    /// @dev THE DOOR IS SHUT WHILE THE VAULT CLAIM STILL COVERS, AND THE BOUNDARY IS EXACT.
    /// Canon's stage 3 opens only past stages 1 and 2, so the refusal is `terminate`'s own
    /// `Core__ForcedRealizationNotRequired` with the same two numbers -- one error for one boundary,
    /// whichever door asks about it.
    /// @dev THE SECOND HALF IS WHAT MAKES THE FIRST NON-VACUOUS: one raw 6-dp unit past the claim
    /// the same call succeeds, so the refusal is a boundary and not a blanket.
    /// @dev Killed by: `<` in place of `<=`, which opens the door on a residual the claim covers
    /// exactly; by measuring the residual against anything but `aU + _vaultClaimTotal()`.
    function test_realizeForLoss_refusesWhileTheVaultClaimStillCoversTheLoss() public {
        (,, bytes32[] memory ids) = _twoLive();
        uint256 claim = _vaultClaim(ids);
        assertGt(claim, 0, "not vacuous: there is a Vault claim to be covered by");
        _impairTo(claim, ids);

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__ForcedRealizationNotRequired.selector, claim, claim));
        keeper.realizeForLoss();

        _impairTo(claim + 1, ids);
        (uint256 realized,) = keeper.realizeForLoss();
        assertEq(realized, 1, "one unit past it, the stage raises exactly that unit");
    }

    /// @dev THE FAR END OF THE STAGE, AND IT IS A DIFFERENT STATEMENT FROM `LiquidCapacityCovers`.
    /// Every live VFE is at its floor, so canon's gauge sums to zero across the registry and there
    /// is no denominator to apportion by -- the residual belongs to the doors past 3a. The state
    /// is reached the only way it can be, by spending both gauges through `removeDepth`.
    /// @dev NON-VACUOUS BECAUSE DEFINITION 8's BOUND IS STILL POSITIVE ON BOTH. The registry is
    /// not empty and the books are not empty; it is the EFFECTIVE gauge that is zero, which is
    /// exactly the distinction the effective gauge draws.
    /// @dev Killed by: dropping the zero-gauge refusal, which divides by zero in the pass-0
    /// `mulDiv`; by refusing on `residualDepth` instead, which is still positive here.
    /// @dev THE REFUSAL MOVED TO THE VIEW, AND THE DRIVER NOW RUNS HERE ANYWAY. `realizationShare`
    /// still answers `Core__NoLiquidCapacity` -- a caller asking for a share that cannot be published
    /// must hear so rather than read a zero -- but `realizeForLoss` skips the passes instead of
    /// forwarding it, because the collateral door it fires is the only way to close a VFE now
    /// (D93). Forwarding would leave an impairment that deepens after stage 3a exhausted every
    /// gauge with no door at all. So the raise raises nothing, closes what canon says is no longer
    /// a functioning venue, and hands the demand to the rent and then the holders' claims.
    function test_realizeForLoss_skipsTheSweepWhenTheWholeLiveRegistryIsAtItsFloor() public {
        (bytes32 a, bytes32 b, bytes32[] memory ids) = _twoLive();
        meta.exposed_forcedRemoveDepth(a, lens.liquidCapacity(a) * USDC_TO_WAD_T);
        meta.exposed_forcedRemoveDepth(b, lens.liquidCapacity(b) * USDC_TO_WAD_T);

        assertEq(lens.liquidCapacityTotal(), 0, "the registry can raise nothing");
        assertGt(meta.residualDepth(a), 0, "not vacuous: Definition 8's bound still reports depth on NGN");
        assertGt(meta.residualDepth(b), 0, "and on GHS");

        _impairTo(_vaultClaim(ids) + SHORTFALL, ids);

        vm.expectRevert(abi.encodeWithSelector(Errors.Core__NoLiquidCapacity.selector, SHORTFALL));
        lens.realizationShare(a);

        (uint256 realized, uint256 unrealized) = keeper.realizeForLoss();
        assertEq(realized, 0, "there was nothing to raise");
        assertEq(meta.currency(a).bU + meta.currency(b).bU, 0, "the rent took the demand first");
        assertEq(unrealized, 0, "and the holders' claims stand behind the rest");
        assertTrue(meta.currency(a).terminated, "but the door still opened on NGN");
        assertTrue(meta.currency(b).terminated, "and on GHS");
    }

    /// @dev THE VIEW AND THE DRIVER MUST NOT DRIFT, AND THIS IS WHAT HOLDS THEM TOGETHER --
    /// PER VFE, TO THE UNIT, WITH NO TOLERANCE. `realizationShare(id)` is the predicate a `view`
    /// caller -- and canon's stage-3b door -- reads to decide whether a VFE can carry what stage
    /// 3a will ask of it; the driver evaluates the same `mulDiv` inline rather than calling the
    /// view, because calling it once per VFE would make a permissionless mutating path quadratic
    /// in the registry. That is a deliberate duplication of ONE expression, and an approximate
    /// test is not a licence for it: a band of `k` units is a licence to perturb the driver's
    /// rounding by `k`. So there is no band.
    /// @dev THE FIXTURE IS BUILT SO THAT EXACTNESS IS REACHABLE, AND THE TWO OBSTACLES ARE NAMED.
    /// (1) v4 rounds a pool removal DOWN, so any pull that reaches the pool raises a wei less
    /// than it demanded and the outcome stops equalling the demand. `UNMET_3` is sized so every
    /// share stays under its own parked book -- `GHS` binds first at `3,309 < 3,988` -- and a
    /// parked-only pull exercises the request exactly, with `_pullvpAMM` never called.
    /// (2) The sweep adds pass 0's flooring remainder to ONE VFE, and `_absorbStage`'s rule puts
    /// it on the first in registration order. So `NGN`'s draw is its share PLUS that remainder,
    /// and the remainder is computed here from the view's own three figures rather than
    /// tolerated -- while `GHS` and `KES`, which the sweep never reaches, are equalities on
    /// the bare share.
    /// @dev THREE VFEs AND NOT TWO, WHICH IS LOAD-BEARING RATHER THAN THOROUGHNESS. With two, a
    /// driver rounding UP has its second demand clamped by `remaining` back onto the floored
    /// value -- `need - ceil(A) == floor(B)` when the pair leaves exactly one unit -- and the
    /// mutation passes. A third entry puts a whole share between the clamp and the assertion, so
    /// `GHS` and `KES` are measured on what the driver asked for and not on what was left.
    /// @dev Killed by, MEASURED at zero tolerance: `ceilDiv` in place of the driver's `mulDiv`;
    /// `+1` and `+2` on the driver's `want`; any change to the view's rounding; a `need` or a
    /// denominator that is not the same one.
    function test_realizationShare_isWhatTheDriverDemandsToTheUnit() public {
        (bytes32 a, bytes32 b, bytes32 c, bytes32[] memory ids) = _threeLive();
        _impairTo(_vaultClaim(ids) + UNMET_3, ids);

        uint256 shareA = lens.realizationShare(a);
        vm.snapshotGasLastCall("ViFiLens.realizationShare");
        uint256 shareB = lens.realizationShare(b);
        uint256 shareC = lens.realizationShare(c);
        assertGt(shareB, 0, "not vacuous: every share is a real draw");
        assertTrue(shareA != shareB && shareB != shareC, "and the three are distinguishable");

        // The parked-only precondition, asserted rather than assumed: with every share inside
        // its own parked book no pull reaches the pool, so no v4 rounding enters the numbers.
        assertLt(shareA * USDC_TO_WAD_T, meta.currency(a).zR, "NGN's pull is parked-only");
        assertLt(shareB * USDC_TO_WAD_T, meta.currency(b).zR, "GHS's too");
        assertLt(shareC * USDC_TO_WAD_T, meta.currency(c).zR, "and KES's");

        // What pass 0's three floors leave for the sweep -- derived from the view, not tolerated.
        uint256 sweep = UNMET_3 - shareA - shareB - shareC;
        assertLt(sweep, 3, "and it really is flooring dust rather than a shortfall");

        uint256 sA = _sR(a);
        uint256 sB = _sR(b);
        uint256 sC = _sR(c);
        (uint256 realized, uint256 unrealized) = keeper.realizeForLoss();

        assertEq(realized, UNMET_3, "the residual, exactly");
        assertEq(unrealized, 0, "with nothing the registry could not place");
        assertEq((sB - _sR(b)) / USDC_TO_WAD_T, shareB, "GHS was asked for its published share, to the unit");
        assertEq((sC - _sR(c)) / USDC_TO_WAD_T, shareC, "and KES likewise, to the unit");
        assertEq((sA - _sR(a)) / USDC_TO_WAD_T, shareA + sweep, "and NGN for its share plus the whole of the sweep");
    }

    /// @dev A CLOSED VENUE IS NOT A SHARE OF STAGE 3a IN EITHER DIRECTION, which is
    /// `_liveEscrowTotal`'s rule (`:848`) reaching the other half of the vault's claim. Theorem 2
    /// has already realized that entry's position equity, so there is none for an apportionment to
    /// find -- and the driver must not call `_removeDepth` on it, which carries no `notTerminated`
    /// gate of its own.
    /// @dev Killed by: a driver that enumerated the registry without the gauge's own `terminated`
    /// early return, which would drive P8 into a closed book.
    function test_realizeForLoss_stepsOverATerminatedVfe() public {
        (bytes32 dead, bytes32 liveA, bytes32 liveB) = _terminatedAmongTwoLive();
        bytes32[] memory ids = _ids(dead, liveA, liveB);
        DataTypes.Currency memory before = meta.currency(dead);
        assertGe(before.sU, 10_000e6, "not vacuous: the closed entry still holds a 10,000-dollar user claim");

        _impairTo(_vaultClaim(ids) + UNMET, ids);
        assertEq(lens.realizationShare(dead), 0, "and stage 3a asks it for none of it");

        uint256 sDead = _sR(dead);
        (uint256 realized,) = keeper.realizeForLoss();

        assertEq(realized, UNMET, "the live pair carried the whole residual");
        assertEq(_sR(dead), sDead, "and the closed entry's redemption supply did not move");
        assertEq(meta.currency(dead).sU, before.sU, "nor its escrow");
    }

    /// @dev A pause does not stop the forced raise, so this is what a pause leaves of `P_R` and `rho` while it
    /// runs. The raise burns fiat and redemption tokens in the live supply ratio and pulls depth at the live
    /// price. Both currencies draw, and the second one draws from its pool. `rho` and `P_R` are unchanged to the wei.
    /// The burn floors the fiat it takes, so in another state `P_R` can only rise, and only by rounding.
    function test_realizeForLoss_underAGlobalPauseLeavesRhoAndTheProtocolRateInPlace() public {
        (bytes32 a, bytes32 b, bytes32[] memory ids) = _twoLive();
        uint256 pRA = _pR(meta, a);
        uint256 pRB = _pR(meta, b);
        uint256 rhoA = _rho(meta, a);
        uint256 rhoB = _rho(meta, b);
        uint256 sRA = _sR(a);
        uint256 sRB = _sR(b);
        uint256 poolRB = meta.currency(b).xR;

        _impairTo(_vaultClaim(ids) + UNMET, ids);
        meta.pause(true, bytes32(0), 1 days);
        (uint256 realized,) = keeper.realizeForLoss();

        assertEq(realized, UNMET, "the raise ran under the pause and placed the residual");
        assertLt(_sR(a), sRA, "it burned redemption tokens of the first currency");
        assertLt(_sR(b), sRB, "and of the second");
        assertLt(meta.currency(b).xR, poolRB, "the second currency's pool gave up depth");
        assertEq(_rho(meta, a), rhoA, "rho of the first currency did not move");
        assertEq(_rho(meta, b), rhoB, "rho of the second did not move");
        assertEq(_pR(meta, a), pRA, "P_R of the first currency did not move");
        assertEq(_pR(meta, b), pRB, "P_R of the second did not move");
    }

    /// @dev THE DENOMINATOR IS TOTALLED IN ITS OWN PASS, AND THIS IS WHAT SAYS SO FROM OUTSIDE.
    /// `_absorbStage`'s docblock names the trap: a split that divided by a RUNNING total would
    /// apportion each VFE against the VFEs before it, so the first registered would be weighted
    /// against itself alone and take everything. The fixture here is
    /// `test_realizeForLoss_splitsTheResidualProRataAcrossUnequalCapacities`' with the two
    /// registrations SWAPPED, and every published number is asserted to be the same literal.
    /// @dev IT IS NOT A RESTATEMENT OF THAT TEST. That one pins the shares against a hand
    /// derivation; this one pins that the derivation does not depend on which VFE `currencyIds`
    /// happens to hold first -- a property no single-order fixture can see, and the one canon's
    /// "pro-rata across ALL VFEs" (`:429`) actually asserts.
    /// @dev WHAT IS ORDER-INDEPENDENT IS THE SHARE, AND THE SWEEP DELIBERATELY IS NOT -- so the
    /// draws below are NOT the same literals as the forward-order run and must not be read as a
    /// weaker assertion of the same thing. Pass 0's apportionment divides by a total taken in its
    /// own pass, so `realizationShare` returns the same two figures whichever entry
    /// `currencyIds` holds first, and those are asserted as the same literals. Pass 1 then places
    /// what the floors left in REGISTRATION ORDER, which is `_absorbStage`'s rule and the reason
    /// the stage is exhausted before the next is touched; a sweep that tried to be
    /// order-independent would have to apportion a remainder of one or two raw units, which is
    /// not a thing a proportional split can do. The two runs therefore agree on the shares to
    /// the unit and differ on the draws by exactly where the sweep landed -- which is the
    /// clearest available statement of which half is which.
    /// @dev THE SHORT REGIME IS NOT COVERED HERE AND DOES NOT NEED TO BE: past `total` every
    /// pass-0 share exceeds its own capacity, so every VFE is clamped to `liquidCapacity(id)`
    /// and the apportionment plays no part -- `test_realizeForLoss_namesTheResidualNoLiveVfeCanCarry`
    /// is where that regime's demand is pinned.
    /// @dev Killed by: any running-total denominator, which would hand `GHS` -- now first --
    /// `mulDiv(need, GAUGE_B, GAUGE_B)`, the entire residual.
    function test_realizeForLoss_isIndependentOfRegistrationOrder() public {
        bytes32 b = _fundedCurrency(ZETA_HALF, "GHS", MINT_IN_2);
        bytes32 a = _fundedCurrency(ZETA_HALF, "NGN", MINT_IN);
        meta.deployIdle(meta.adapters(0), deployableIdleOf(meta));
        bytes32[] memory ids = new bytes32[](2);
        ids[0] = b;
        ids[1] = a;

        assertEq(lens.liquidCapacity(a), GAUGE, "the gauges are the registration order's business either way");
        assertEq(lens.liquidCapacity(b), GAUGE_B, "for both entries");

        _impairTo(_vaultClaim(ids) + UNMET, ids);
        assertEq(lens.realizationShare(b), SHARE_B, "GHS registered FIRST still takes its proportional share");
        assertEq(lens.realizationShare(a), SHARE_A, "and NGN registered second takes the larger one");

        uint256 sA = _sR(a);
        uint256 sB = _sR(b);
        (uint256 realized,) = keeper.realizeForLoss();

        assertEq(realized, UNMET, "the residual, whichever order the registry holds");
        // The SHARES above are the order-independent part and were asserted as the same two
        // literals. These are the DRAWS, and they differ from the forward-order run by exactly
        // the sweep's placement: there it put both leftover units on `NGN` (`SHARE_A + 2`,
        // `SHARE_B - 1`), here `GHS` is first and takes the two -- losing one to v4's floor on
        // the way, since its book is now pool-only -- leaving one for `NGN`.
        assertEq((sB - _sR(b)) / USDC_TO_WAD_T, SHARE_B + 1, "GHS: its share, plus what the sweep put on it first");
        assertEq((sA - _sR(a)) / USDC_TO_WAD_T, SHARE_A + 1, "NGN: its share, plus the unit the sweep had left");
    }

    /// @dev THE PREDICATE CANON'S STAGE 3b TURNS ON, IN BOTH OF ITS REGIMES -- and the reason
    /// `_realizationNeed` does NOT cap `need` at the registry's capacity. Canon terminates the
    /// VFE that "must dip past its liquid capacity into the `Delta^max_R` reserve" (`:429`),
    /// which as a comparison is `realizationShare(id) > liquidCapacity(id)`. It has to be false
    /// when the live registry can cover the residual between them, and true for every VFE when
    /// it cannot; both are asserted, on the same fixture, one impairment apart.
    /// @dev IT IS WHAT MAKES THE UNCAPPED `need` LOAD-BEARING RATHER THAN COSMETIC. Under
    /// `need = min(unmet, total)` the shortfall regime publishes `share_i == liquidCapacity(i)`
    /// EXACTLY for every VFE -- `mulDiv(total, cap_i, total)` -- so the predicate reads
    /// "covered" for all of them in the one state where all of them must close. The driver
    /// cannot see that difference (both forms drain the registry flat and report the same
    /// `realized`), which is why the cap measured as a 0-kill mutation until this test existed.
    /// @dev Killed by: capping `need` at `liquidCapacityTotal()`, at the first two assertions;
    /// by capping the share at the VFE's own capacity, at the same two.
    function test_realizationShare_exceedsCapacityOnlyWhenTheRegistryIsShort() public {
        (bytes32 a, bytes32 b, bytes32[] memory ids) = _twoLive();
        uint256 total = lens.liquidCapacityTotal();

        // Short: the residual past the Vault claim is the whole registry's capacity and more.
        _impairTo(_vaultClaim(ids) + total + SHORTFALL, ids);
        assertGt(lens.realizationShare(a), lens.liquidCapacity(a), "NGN must dip past its reserve");
        assertGt(lens.realizationShare(b), lens.liquidCapacity(b), "and so must GHS");

        // Covered: the same registry against a residual it can carry between them.
        _impairTo(_vaultClaim(ids) + UNMET, ids);
        assertLt(lens.realizationShare(a), lens.liquidCapacity(a), "under a residual it covers, NGN need not");
        assertLt(lens.realizationShare(b), lens.liquidCapacity(b), "nor GHS");
    }

    function test_liquidCapacity_revertsForAnUnknownCurrency() public {
        bytes32 id = keccak256("NOPE");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        lens.liquidCapacity(id);
    }

    /*  executable capacity  */

    /// @dev What `liquidCapacity` promised before it priced the pull at the position's own ratio, WAD:
    /// the parked arm plus the fiat budget arm at the spot price `rho`, read as the core read it then (the
    /// floored price, so it reads high in the currency0 order). Rebuilt here, from reported quantities, as
    /// the figure the executable capacity is compared against.
    function _spotPricedCapacity(bytes32 id) internal view returns (uint256) {
        uint256 sRes = meta.residualDepth(id);
        uint256 legacyRho = _legacyRho(id);
        if (_pR(meta, id) <= legacyRho) return _zStar(id) + sRes;
        return _zStar(id) + Math.min(_budgetArmAt(id, legacyRho), sRes);
    }

    /// @dev rho as the core read it before the fiat-first reciprocal was taken from the sqrt price: the price
    /// floored to a WAD, then `1e36 / raw`. It sits above the exact reciprocal by up to `1e36 / raw^2`. Only for
    /// the model of the superseded capacity above; the core no longer reads it, and it divides by zero once the
    /// price is under one WAD quantum.
    function _legacyRho(bytes32 id) internal view returns (uint256) {
        DataTypes.Currency memory c = meta.currency(id);
        (uint160 sqrtPriceX96,,,) = StateLibrary.getSlot0(meta.poolManager(), PoolIdLibrary.toId(c.vpammKey));
        uint256 priceX96 = Math.mulDiv(sqrtPriceX96, sqrtPriceX96, 1 << 96);
        uint256 raw = Math.mulDiv(priceX96, 1e18, 1 << 96);
        return c.ftIsCurrency0 ? (1e36 / raw) : raw;
    }

    /// @dev Whether the forced removal of `rOut` redemption tokens reverts at the current state. The
    /// state is restored afterwards.
    function _forcedRemovalReverts(bytes32 id, uint256 rOut) internal returns (bool reverted) {
        uint256 snap = vm.snapshotState();
        try meta.exposed_forcedRemoveDepth(id, rOut) {}
        catch {
            reverted = true;
        }
        vm.revertToState(snap);
    }

    /// @dev The most redemption tokens (WAD) a forced removal accepts, by bisection: `lo` is accepted and
    /// `hi` is refused.
    function _maxRemovable(bytes32 id, uint256 lo, uint256 hi) internal returns (uint256) {
        while (hi - lo > 1) {
            uint256 mid = lo + (hi - lo) / 2;
            if (_forcedRemovalReverts(id, mid)) hi = mid;
            else lo = mid;
        }
        return lo;
    }

    /// @dev The most a forced removal accepts now, searched within a dollar either side of the capacity.
    function _maxRemovableNearCapacity(bytes32 id) internal returns (uint256) {
        uint256 cap = lens.liquidCapacity(id);
        return _maxRemovable(id, (cap - 1) * USDC_TO_WAD_T, (cap + 2) * USDC_TO_WAD_T);
    }

    /// @dev The most a forced removal accepts after `user` contracts `ftIn` fiat; the state is restored
    /// afterwards.
    function _maxRemovableAfterContraction(bytes32 id, address user, uint256 ftIn) internal returns (uint256 e) {
        uint256 snap = vm.snapshotState();
        _contraction(id, user, ftIn, user);
        e = _maxRemovableNearCapacity(id);
        vm.revertToState(snap);
    }

    /// @dev Whether `maxRemovable` sits where the picker aims: just below a 6 dp boundary, where a
    /// capacity that overstates crosses it, or just above one, where a capacity that holds back more than
    /// the slack drops a whole dollar.
    function _inWindow(uint256 maxRemovable, bool justAbove) internal pure returns (bool) {
        uint256 rem = maxRemovable % USDC_TO_WAD_T;
        return justAbove ? rem < WINDOW_ABOVE_WEI : rem >= USDC_TO_WAD_T - WINDOW_BELOW_WEI;
    }

    /// @dev Moves a contraction size, by Newton steps on the measured slope, until the most a removal
    /// accepts sits in the chosen window. Every step is a quote. It stops early on a flat slope and
    /// returns the last size tried otherwise; the caller's assertions hold at any size, and the window is
    /// what makes them bite.
    function _contractionIntoWindow(bytes32 id, address user, uint256 ftStart, uint256 ftMax, bool justAbove)
        internal
        returns (uint256 ftIn)
    {
        ftIn = ftStart;
        uint256 step = ftStart / 8 + 1e18;
        if (ftIn + step > ftMax) return ftIn;
        uint256 e = _maxRemovableAfterContraction(id, user, ftIn);
        int256 slopePerFt =
            (int256(_maxRemovableAfterContraction(id, user, ftIn + step)) - int256(e)) / int256(step / 1e18);
        if (slopePerFt == 0) return ftIn;
        int256 target = justAbove ? int256(WINDOW_ABOVE_WEI / 2) : int256(USDC_TO_WAD_T - WINDOW_BELOW_WEI / 2);
        for (uint256 i = 0; i < PICKER_STEPS; i++) {
            if (_inWindow(e, justAbove)) return ftIn;
            // The shortest signed distance to the target remainder, within half a dollar either way.
            int256 move = target - int256(e % USDC_TO_WAD_T);
            if (move > int256(USDC_TO_WAD_T / 2)) move -= int256(USDC_TO_WAD_T);
            else if (move <= -int256(USDC_TO_WAD_T / 2)) move += int256(USDC_TO_WAD_T);
            int256 next = int256(ftIn) + (move * 1e18) / slopePerFt;
            if (next < 1e18 || next > int256(ftMax)) return ftIn;
            ftIn = uint256(next);
            e = _maxRemovableAfterContraction(id, user, ftIn);
        }
    }

    /// @dev A funded currency whose FT is `currency0` (or not, per the flag). Which token sorts first is
    /// a property of the factory's deployment nonce, so this opens currencies until one has the order.
    function _fundedWithOrder(bool ftIsCurrency0) internal returns (bytes32 id) {
        for (uint256 i = 0; i < 16; i++) {
            id = _openCurrency(ZETA_HALF, string.concat("ORD", vm.toString(i)));
            if (meta.currency(id).ftIsCurrency0 == ftIsCurrency0) break;
        }
        assertEq(meta.currency(id).ftIsCurrency0, ftIsCurrency0, "the requested token order was reached");
        _mintWithFee(id, MINT_IN);
        meta.pushToHub(id, HUB_PUSH);
    }

    /// @dev One expansion, then a contraction picked to leave the most a removal accepts in the chosen
    /// window, then the property: a forced removal of exactly `liquidCapacity` executes and raises it to
    /// the unit, the capacity never exceeds what a removal accepts, and it sits no more than the slack
    /// below it once the 6 dp floor is set aside.
    function _assertCapacityIsExecutable(bytes32 id, uint256 usdcSeed, uint256 ftSeed, bool justAbove) internal {
        address user = makeAddr("user");
        uint256 usdcIn = bound(usdcSeed, MIN_TRADE_USDC, MAX_TRADE_USDC);
        fundUSDC(address(router), usdcIn);
        router.expansion(id, usdcIn, user);

        uint256 ftBalance = meta.currency(id).ft.balanceOf(user);
        uint256 ftStart = bound(ftSeed, 1e18, ftBalance / 2);
        _contraction(id, user, _contractionIntoWindow(id, user, ftStart, ftBalance, justAbove), user);

        uint256 cap = lens.liquidCapacity(id);
        assertGt(cap, 0, "not vacuous: there is capacity to raise");
        uint256 maxRemovable = _maxRemovableNearCapacity(id);
        assertGe(maxRemovable, cap * USDC_TO_WAD_T, "a removal of the capacity is accepted");
        assertLt(
            maxRemovable - cap * USDC_TO_WAD_T,
            USDC_TO_WAD_T + CAPACITY_SLACK_WEI,
            "and what it leaves unused is under a dollar plus the slack"
        );

        (, uint256 usdcToHub) = meta.exposed_forcedRemoveDepth(id, cap * USDC_TO_WAD_T);
        assertLe(usdcToHub, cap, "the removal never raises more than the capacity");
        assertApproxEqAbs(usdcToHub, cap, 1, "and raises it to the unit, less the pull's own wei");
    }

    /// @dev A removal of exactly `liquidCapacity` must execute in every reachable state, so a loss past
    /// the vault claim plus every live capacity cannot revert the raise. This is the state where the
    /// spot-priced capacity overstated by 47,984 wei and the contraction left the most a removal accepts
    /// 20,000 wei under a 6 dp boundary.
    function test_liquidCapacity_fullCapacityRemovalSucceedsAfterAnExpansionAndAContraction() public {
        bytes32 id = _funded();
        address user = makeAddr("user");
        assertTrue(meta.currency(id).ftIsCurrency0, "the fixture is the currency0 order, where rho reads high");

        fundUSDC(address(router), WINDOW_EXPANSION_USDC);
        router.expansion(id, WINDOW_EXPANSION_USDC, user);
        _contraction(id, user, WINDOW_CONTRACTION_FT, user);

        // Not vacuous: a removal of what the spot price promised is refused in this state.
        uint256 spotRequest = (_spotPricedCapacity(id) / USDC_TO_WAD_T) * USDC_TO_WAD_T;
        assertTrue(_forcedRemovalReverts(id, spotRequest), "the spot-priced capacity cannot be removed here");

        uint256 cap = lens.liquidCapacity(id);
        assertGe(_maxRemovableNearCapacity(id), cap * USDC_TO_WAD_T, "the capacity is within what a removal takes");
        (, uint256 usdcToHub) = meta.exposed_forcedRemoveDepth(id, cap * USDC_TO_WAD_T);
        assertApproxEqAbs(usdcToHub, cap, 1, "and a removal of exactly the capacity raises it to the unit");
    }

    function test_realizeForLoss_succeedsWhenTheLossPassesEveryCapacityInTheWindow() public {
        bytes32 id = _funded();
        address user = makeAddr("user");
        fundUSDC(address(router), WINDOW_EXPANSION_USDC);
        router.expansion(id, WINDOW_EXPANSION_USDC, user);
        _contraction(id, user, WINDOW_CONTRACTION_FT, user);
        assertTrue(
            _forcedRemovalReverts(id, (_spotPricedCapacity(id) / USDC_TO_WAD_T) * USDC_TO_WAD_T),
            "not vacuous: the spot-priced capacity cannot be removed here"
        );

        bytes32[] memory ids = new bytes32[](1);
        ids[0] = id;
        uint256 total = lens.liquidCapacityTotal();
        _impairTo(_vaultClaim(ids) + total + 1e6, ids);

        uint256 snap = vm.snapshotState();
        (uint256 realized, uint256 unmet) = keeper.realizeForLoss();
        assertApproxEqAbs(realized, total, 1, "the raise took the whole capacity");
        assertApproxEqAbs(unmet, 1e6, 1, "and left only the loss past it");
        vm.revertToState(snap);

        keeper.markYield();
    }

    /// @dev Each case deploys and trades live Base-fork currencies and quotes the picker's contractions.
    /// A 64-case run of this test took 48 seconds with its setup, so the 100,000 cases of the nightly
    /// profile would take hours; nightly runs twice the CI count.
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 128
    /// forge-config: nightly.fuzz.runs = 256
    function test_fuzz_liquidCapacity_isExecutableWhenFtIsCurrency0(uint256 usdcSeed, uint256 ftSeed, bool justAbove)
        public
    {
        _assertCapacityIsExecutable(_funded(), usdcSeed, ftSeed, justAbove);
    }

    /// @dev The other token order, where the spot price reads low instead of high. A 64-case run took 37
    /// seconds with its setup.
    /// forge-config: pr.fuzz.runs = 64
    /// forge-config: ci.fuzz.runs = 128
    /// forge-config: nightly.fuzz.runs = 256
    function test_fuzz_liquidCapacity_isExecutableWhenFtIsCurrency1(uint256 usdcSeed, uint256 ftSeed, bool justAbove)
        public
    {
        _assertCapacityIsExecutable(_fundedWithOrder(false), usdcSeed, ftSeed, justAbove);
    }
}
