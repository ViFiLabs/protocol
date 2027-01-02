// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {ControlledRateSource} from "./Factory.t.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi, EPSILON, USDC_TO_WAD} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {TestSwapper} from "./TestSwapper.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Canon's funding rule `lambda` (Definition 6, `core-maths.md:236`) at its active
/// instance `lambda = FR^n`, `n = 1` -- the repricing dial this POC pinned at WAD until the
/// purse `C_U` existed for its premium to land in.
/// @dev These tests cover the distinct fiat and redemption legs and the limits on funding.
/// Theorem 1's P1 row (`:597`) reads `+Delta_U | +Delta_U*lambda | ...` and P7's (`:603`)
/// `+u | +u*lambda | ...`: `lambda` sits on `Delta S_R` ALONE and `Delta S_F` is `Delta_U*O_R`
/// at every lambda. Scaling both legs is the obvious wrong turn, and it is a QUIET one --
/// it preserves the convergence direction and the whole `C_U` column, and degrades only the
/// strength of the repricing -- so
/// `test_mint_scalesTheRedemptionLegAndLeavesTheFiatLegAtTheOracle` pins both legs of one
/// mint against independently derived numbers rather than asserting a ratio. That test is
/// the only one in this file the mutation kills; see its own note for the measurement.
/// @dev THE SECOND THING THAT COULD HAVE GONE WRONG IS AN ACCOUNTING ENTRY, and the tests
/// prove none was needed. `C_U = S_U - S_R` is derived (`CoreLib.headroom`), so
/// `Delta S_U = +Delta_U` against `Delta S_R = +Delta_U*lambda` IS canon's
/// `Delta C_U = +Delta_U(1-lambda)` by construction. The two purse tests below measure that
/// delta across a real P1 and a real P7 against the row's own formula; a `cU` credit written
/// anywhere would double it.
/// @dev THE FIXTURE IS `Depth.t.sol`'s CONTROLLED SOURCE, not the fixture's NGN gate.
/// `FR` is `P_R/O_R` and genesis opens at `P_R = O_R` (`GenesisMath.f0 = X_R*O_R`), so a
/// gate that never accepts a new print can only ever express `FR = 1` -- every interesting state of this rule
/// needs `O_R` to MOVE after registration, which is what `ControlledRateSource` is for.
/// @dev I2 (`:231`), THE BUDGET, IS THE SECOND HALF OF THIS FILE, AND IT CLOSED A LIVENESS
/// BUG RATHER THAN TIGHTENING A RULE. `_headroom` is reached only from `navL()` and `cU(id)`,
/// both views, so nothing on the issuance path ever asserted it: while the rule was
/// unbudgeted, an expansion one raw USDC unit past `C_U/(lambda-1)` COMMITTED, left
/// `S_R > S_U`, and reverted `Core__HeadroomNegative` out of both views permanently -- `navL()`
/// included, and `nav()` with it, which is what `VifiUSDC` prices against, so the vifiUSDC
/// valuation bricked with it and no un-mint existed. The budget tests below are written as
/// LIVENESS tests for that reason: each one reads `navL()` after the trade it makes.
abstract contract LambdaFixture is ForkFixture {
    MetaVifiHarness internal meta;
    /// @dev `lambda` is a lens read since it moved off the core for EIP-170; every quote below is
    /// still checked against what the core really mints.
    ViFiLens internal lens;
    ViFiFactory internal factory;
    TestSwapper internal router;
    ssAMMHook internal hook;
    ControlledRateSource internal src;

    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;

    // `Depth.t.sol`'s controlled-source pair, reused rather than re-derived: `O_R = 1000`
    // with `I_R = O_R/20`, the same 5% parallel premium every other suite declares. The
    // round rate is load-bearing for once -- genesis makes `S_F = X_R*O_R` exactly, so
    // `P_R` lands on `INIT_RATE` to the wei and the multiples below are exact, not
    // approximate. See `test_lambda_isOneAtParity`.
    uint256 internal constant INIT_RATE = 1_000e18;
    uint256 internal constant PREMIUM = 50e18;

    // `O_R` doubled: the currency has DEVALUED, `O_R > P_R`, so `FR = 1/2` and issuance is
    // throttled to half an R per dollar. Canon's s1.
    uint256 internal constant DEVALUED_RATE = 2_000e18;

    // `O_R` halved: a STRENGTHENING, `O_R < P_R`, so `FR = 2` and issuance is subsidized.
    // Canon's s3.
    uint256 internal constant STRENGTHENED_RATE = 500e18;

    // `O_R` at a fifth: a HARD strengthening, `FR = 5`, so a dollar buys five R and four of
    // them are subsidy. The budget tests use this rather than `STRENGTHENED_RATE` because it
    // puts canon's cap `Delta^cap_U = C_U/(lambda-1)` at a quarter of the purse -- 12_500
    // USDC against this fixture's 50_000 -- so a trade can sit either side of the boundary,
    // and three times the cap still fits inside both the hub and what a P7 may deploy. At
    // `FR = 2` the cap IS the whole purse and equals `GENESIS_HUB` exactly, which would
    // leave the P7 arm unable to cross its own boundary at all.
    uint256 internal constant SUBSIDY_RATE = 200e18;

    // What the P1 and P7 tests issue. Deliberately unequal so a purse assertion that
    // happened to read the wrong operation's row would not land on the right number.
    uint256 internal constant EXPAND_IN = 10_000e6;
    uint256 internal constant ADD = 6_000e6;
    uint256 internal constant GENESIS_HUB = 50_000e6;

    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public virtual override {
        super.setUp();
        src = new ControlledRateSource("CTL", INIT_RATE);
        meta = _deployGovernedHarness(RR_MAX);
        lens = new ViFiLens(meta);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        factory = _deployFactory(meta, address(src));
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
    }

    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    /// @dev Genesis against the controlled source, with the hub pre-funded by the float leg
    /// so the P7 tests have something to deploy -- `Depth.t.sol`'s `_genesis`, whose comment
    /// explains why the hub is filled that way rather than left behind by registration.
    function _genesis() internal returns (bytes32 id) {
        id = _genesis(PROVISION, PREMIUM);
        meta.pushToHub(id, GENESIS_HUB);
    }

    function _genesis(uint256 provision, uint256 premium) internal returns (bytes32 id) {
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        id = _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "CTL",
                rwaFiat: Addresses.CNGN,
                rateSource: address(src),
                issuer: issuer,
                provision: provision,
                premium: premium,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                varqHook: address(_deployVARQHookFor()),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev Drives `expansion` inside the swapper's lock: `Expansion.t.sol`'s helper.
    function _expansion(bytes32 id, uint256 usdcIn, address to) internal returns (uint256 ftOut) {
        fundUSDC(address(router), usdcIn);
        ftOut = router.expansion(id, usdcIn, to);
    }
}

contract LambdaTest is LambdaFixture {
    /// @dev Canon's `FR = P_R/O_R` (Definition 5, `:224`) computed OUTSIDE the contract, off
    /// the two public views the contract publishes separately. Every assertion on `lambda`
    /// below compares against this rather than against a second copy of `lambda`'s own
    /// arithmetic, so the tests cross two code paths instead of restating one.
    function _fr(bytes32 id) internal view returns (uint256) {
        return Math.mulDiv(_pR(meta, id), 1e18, _oR(meta, id));
    }

    /// @dev Canon's `Delta^cap_U = C_U/(lambda-1)` (`core-maths.md:231`), the trade size at
    /// which a subsidy spends the purse to exactly zero -- computed here off the two public
    /// views, never off `_fundedR`'s own arithmetic, so the boundary tests cross two code
    /// paths rather than restating one. Undefined (and reverting) at `lambda = 1`, which is
    /// the s4 state and where there is nothing left to cap.
    function _cap(bytes32 id) internal view returns (uint256) {
        return Math.mulDiv(_cU(meta, id), 1e18, lens.lambda(id) - 1e18);
    }

    /// @dev The purse at which I2's pause arms, in raw USDC units: `epsilon*S_R`, read off
    /// the contract's own constant rather than copied, because `epsilon` is RELATIVE and the
    /// boundary therefore moves with the book.
    function _pauseAt(bytes32 id) internal view returns (uint256) {
        uint256 sR = meta.currency(id).rt.totalSupply();
        return Math.mulDiv(sR, EPSILON, 1e18) / 1e12;
    }

    /// @notice I1's equality case (`core-maths.md:229`): `lambda = 1` EXACTLY at `FR = 1`.
    /// @dev THE EXACTNESS IS THE ASSERTION, and it is why this suite uses a round rate.
    /// Genesis mints `S_F = mulDiv(X_R, O_R, WAD)` against `S_R = X_R` (`GenesisMath:60-61`),
    /// so `P_R` is `O_R` to the wei and `FR` is `1e18` with no rounding slack at all. An
    /// `assertApproxEqAbs` here would let a rule that merely passes NEAR par through, and
    /// the whole reason `lambda = 1` has to hold at `FR = 1` is that it makes the pinned build
    /// a special case of the live one rather than a contradiction of it.
    /// @dev Production change this catches: any funding rule that is not `1` at parity --
    /// an off-by-one in either `mulDiv`, or a rule expressed as `O_R/P_R` (which is also 1
    /// here, and is caught by the two directional tests instead).
    function test_lambda_isOneAtParity() public {
        bytes32 id = _genesis();

        assertEq(_pR(meta, id), INIT_RATE, "genesis opens the protocol rate exactly on the oracle");
        assertEq(_oR(meta, id), INIT_RATE, "and the oracle has not moved");
        assertEq(_fr(id), 1e18, "so FR is exactly one");
        assertEq(lens.lambda(id), 1e18, "and lambda with it (I1's equality case)");
    }

    function test_lambda_keepsBelowParFundingWhileStaleInCoreAndLens() public {
        bytes32 id = _genesis();
        src.setRate(DEVALUED_RATE);
        src.setStale(true);

        assertLt(_fr(id), 1e18);
        assertEq(lens.lambda(id), _fr(id));
        uint256 supply = meta.currency(id).rt.totalSupply();
        uint256 snapshot = vm.snapshotState();
        _expansion(id, 100e6, address(this));
        uint256 staleMinted = meta.currency(id).rt.totalSupply() - supply;
        assertLt(staleMinted, 100e18);

        vm.revertToState(snapshot);
        src.setStale(false);
        assertEq(lens.lambda(id), _fr(id));
        _expansion(id, 100e6, address(this));
        assertEq(meta.currency(id).rt.totalSupply() - supply, staleMinted);
    }

    function test_lambda_keepsAboveParFundingWhileStaleInCoreAndLens() public {
        bytes32 id = _genesis();
        src.setRate(STRENGTHENED_RATE);
        src.setStale(true);

        assertGt(_fr(id), 1e18);
        assertEq(lens.lambda(id), _fr(id));
        uint256 supply = meta.currency(id).rt.totalSupply();
        uint256 headroom = _cU(meta, id);
        uint256 snapshot = vm.snapshotState();
        _expansion(id, 100e6, address(this));
        uint256 staleMinted = meta.currency(id).rt.totalSupply() - supply;
        uint256 staleHeadroom = _cU(meta, id);
        assertGt(staleMinted, 100e18);
        assertLt(staleHeadroom, headroom);

        vm.revertToState(snapshot);
        src.setStale(false);
        assertEq(lens.lambda(id), _fr(id));
        _expansion(id, 100e6, address(this));
        assertEq(meta.currency(id).rt.totalSupply() - supply, staleMinted);
        assertEq(_cU(meta, id), staleHeadroom);
    }

    /// @notice Canon's s1, a devaluation (`:612`): `O_R > P_R`, so `FR < 1` and issuance is
    /// throttled -- fewer R per dollar, and the above-par slice fills `C_U`.
    /// @dev THE DIRECTION IS THE POINT, not the magnitude. `FR = P_R/O_R` and the inverted
    /// `O_R/P_R` are indistinguishable at parity and give 2 vs 0.5 here, so this test and
    /// its mirror below are what actually pin which way up the ratio is written.
    function test_lambda_fallsBelowParWhenTheOracleRisesAboveTheProtocolRate() public {
        bytes32 id = _genesis();
        src.setRate(DEVALUED_RATE);

        assertGt(_oR(meta, id), _pR(meta, id), "the fixture is devaluing: the oracle is above the protocol rate");
        assertEq(lens.lambda(id), 0.5e18, "lambda is FR = P_R/O_R = 1/2");
        assertEq(lens.lambda(id), _fr(id), "and it is FR, computed off the two views independently");
    }

    /// @notice Canon's s3, a strengthening (`:612`): `O_R < P_R`, so `FR > 1` and issuance is
    /// subsidized -- extra R per dollar, paid out of `C_U`.
    /// @dev THIS SIDE IS READ AND NOT ISSUED AGAINST, DELIBERATELY. `lambda(id)` returns the
    /// RAW rule; canon's I2 budget (`:231`) -- the s4 clamp and the two-leg split that stop a
    /// subsidy spending past the purse -- is the NEXT task, so an expansion here would be
    /// exercising an unguarded path rather than a specified one, and a test of it would pin
    /// the gap as though it were the spec. What is assertable today is that the rule REPORTS
    /// the subsidy, which is exactly the number I2 will be handed to clamp.
    function test_lambda_risesAboveParWhenTheOracleFallsBelowTheProtocolRate() public {
        bytes32 id = _genesis();
        src.setRate(STRENGTHENED_RATE);

        assertLt(_oR(meta, id), _pR(meta, id), "the fixture is strengthening: the oracle is below the protocol rate");
        assertEq(lens.lambda(id), 2e18, "lambda is FR = P_R/O_R = 2");
        assertEq(lens.lambda(id), _fr(id), "and it is FR, computed off the two views independently");
    }

    /// @notice I1, same-side coupling (`core-maths.md:229`): `(lambda - 1)(FR - 1) >= 0`,
    /// with `lambda = 1` exactly at `FR = 1`.
    /// @dev THE INVARIANT THAT KEEPS DEVALUATION GROWING THE PURSE AND STRENGTHENING SPENDING
    /// IT, which is why it is fuzzed over the whole rate domain rather than sampled at the
    /// three points above. Canon `:236`: "no admissible rule can make `FR < 1` shrink the
    /// buffer" -- a rule that crossed par on the wrong side would invert `Delta C_U`'s sign
    /// and turn a devaluation into a drain.
    /// @dev `lambda = FR` SATISFIES IT IDENTICALLY -- both factors are the same number, so
    /// the product is a square -- and that is the reason the core carries no clamp (see
    /// `MetaVifi._lambda`). The assertion is written against the two-view `FR` anyway, so it
    /// is a cross-check of `lambda` against `pR`/`oR` and not a restatement of one line.
    /// @dev BOUNDED, NOT ASSUMED (AGENTS.md section 13), and bounded to a band around `P_R`
    /// rather than the full `uint256`: a 1000x move either way spans every state canon's FSM
    /// names, and it keeps the signed product below `int256`'s ceiling so the invariant can
    /// be asserted in the form canon writes it rather than as two inequalities.
    /// @dev RUN COUNT CUT FROM FOUNDRY'S DEFAULT 256, DELIBERATELY AND WITH A MEASUREMENT.
    /// `_genesis()` mines a CREATE2 hook salt and drives a full v4 genesis — about 0.76s — and
    /// it sits inside the fuzz body because each run needs a currency. At 256 runs that one
    /// test took the whole suite from 6.5s to 201s wall; at 1 run the suite is 1.18s. 32 runs
    /// still sweeps the rate across three orders of magnitude either side of parity, which is
    /// what I1 is being checked over, for about a tenth of the cost.
    /// forge-config: default.fuzz.runs = 32
    function test_fuzz_lambda_obeysI1SameSideCoupling(uint256 rate) public {
        bytes32 id = _genesis();
        uint256 protocolRate = _pR(meta, id);
        rate = bound(rate, protocolRate / 1_000, protocolRate * 1_000);
        src.setRate(rate);

        uint256 lam = lens.lambda(id);
        uint256 fr = _fr(id);

        assertEq(lam, fr, "the active rule is lambda = FR^n at n = 1, so lambda IS FR");
        assertGe((int256(lam) - 1e18) * (int256(fr) - 1e18), 0, "I1: (lambda - 1)(FR - 1) >= 0");
        assertEq(fr == 1e18, lam == 1e18, "I1's equality case: lambda is one exactly when FR is");
    }

    /// @notice THE SINGLE MOST LOAD-BEARING ASSERTION IN THIS FILE: `lambda`
    /// scales the R leg and the fiat leg mints at `O_R` regardless.
    /// @dev BOTH LEGS ARE PINNED AGAINST INDEPENDENTLY DERIVED NUMBERS, not against each
    /// other, and MEASUREMENT is why. Theorem 1's P1 row (`core-maths.md:597`) is
    /// `+Delta_U | +Delta_U*lambda | ... | +Delta_U(1-lambda) | ...`: the funding rate is on
    /// `Delta S_R` alone. Scaling the fiat leg as well was run as a mutation, and EVERY
    /// OTHER TEST IN THIS FILE SURVIVED IT -- the purse still moved by `Delta_U(1-lambda)`
    /// (that column reads `S_U` and `S_R`, neither of which the mutation touches) and `P_R`
    /// still converged toward `O_R` (the drift only weakens, from `(O_R^2-P_R^2)/(O_R*S_R)`
    /// to `lambda*(O_R-P_R)/S_R`; same sign, same zero). The mint's own fiat leg is the sole
    /// observable, so it is asserted as a number and not as a ratio.
    /// @dev DRIVEN THROUGH THE HARNESS'S `exposed_mint` RATHER THAN `expansion` because
    /// `expansion` returns `Delta_F + Delta^swap_F` and immediately swaps the R away; the
    /// bare mint leg is the only place both of canon's `Delta` terms are separately visible.
    /// @dev Production change this catches: `ftOut = mulDiv(deltaU, rate, 1e18)` growing a
    /// `lambda` factor. It fails the fiat assertion while leaving the R one green.
    function test_mint_scalesTheRedemptionLegAndLeavesTheFiatLegAtTheOracle() public {
        bytes32 id = _genesis();
        src.setRate(DEVALUED_RATE);
        uint256 lam = lens.lambda(id);
        assertEq(lam, 0.5e18, "the fixture is throttled to half an R per dollar");

        fundUSDC(address(this), EXPAND_IN);
        IERC20(Addresses.USDC).transfer(address(meta), EXPAND_IN);
        (uint256 ftOut, uint256 rtOut) = meta.exposed_mint(id, EXPAND_IN);

        uint256 deltaU = EXPAND_IN * 1e12;
        assertEq(ftOut, Math.mulDiv(deltaU, DEVALUED_RATE, 1e18), "Delta_F = Delta_U * O_R, unscaled by lambda");
        assertEq(rtOut, Math.mulDiv(deltaU, lam, 1e18), "Delta_R = Delta_U * lambda");
        assertEq(rtOut, deltaU / 2, "and at FR = 1/2 that is half of par, stated as a number");
    }

    /// @notice Canon's P1 row's `C_U` column (`core-maths.md:597`): an expansion moves the
    /// convergence purse by exactly `Delta_U(1 - lambda)`. This is the property the whole
    /// funding rule exists for.
    /// @dev NOTHING IN THE SOURCE BOOKS THIS, AND THAT IS THE FINDING. `C_U = S_U - S_R` is
    /// derived (`CoreLib.headroom`), so `_mint`'s `c.sU += usdcIn` against `_mintLegs`'
    /// `Delta S_R = usdcIn*lambda` IS the row's term. The measurement below is what proves
    /// the identity closes without an entry -- and a `cU` credit added "to implement P1"
    /// would double the delta and fail here.
    /// @dev THE TOLERANCE IS ONE RAW USDC UNIT and it is the 6dp/18dp floor in `_headroom`,
    /// not slack for a wrong formula: `C_U` reads `S_U - S_R/1e12` floored, so a mint whose
    /// R leg is not an exact multiple of `1e12` leaves up to a unit on the purse. It is
    /// exact at this fixture's `lambda = 1/2`; the tolerance is there so the assertion stays
    /// honest if the fixture's rate ever moves off a clean divisor.
    function test_expansion_movesTheConvergencePurseByTheAbovePariSlice() public {
        bytes32 id = _genesis();
        src.setRate(DEVALUED_RATE);
        uint256 lam = lens.lambda(id);
        uint256 purseBefore = _cU(meta, id);

        _expansion(id, EXPAND_IN, makeAddr("user"));

        uint256 predicted = EXPAND_IN - Math.mulDiv(EXPAND_IN, lam, 1e18); // Delta_U(1 - lambda)
        emit log_named_uint("lambda                 ", lam);
        emit log_named_uint("C_U before             ", purseBefore);
        emit log_named_uint("C_U after              ", _cU(meta, id));
        emit log_named_uint("canon's Delta_U(1-lambda)", predicted);

        assertGt(_cU(meta, id), purseBefore, "a devaluation GROWS the purse (I1's whole point)");
        assertApproxEqAbs(_cU(meta, id) - purseBefore, predicted, 1, "P1's C_U column, to the 6dp floor");
    }

    function test_expansion_stopsAtTheOracleCrossingWhenSubsidized() public {
        _assertExpansionAtTheCrossing(800e18);
    }

    function test_expansion_stopsAtTheOracleCrossingWhenThrottled() public {
        _assertExpansionAtTheCrossing(DEVALUED_RATE);
    }

    function test_expansion_landsAtTheExactHeadroomTie() public {
        bytes32 id = _expandAtHeadroomTie(2e18, 1e18, 1e18, 0);
        assertEq(_pR(meta, id), 1e18, "the tie lands at the oracle");
        assertEq(_cU(meta, id), 0, "the tie spends all headroom");
        assertEq(lens.lambda(id), 1e18, "the next mint issues at par");
    }

    function test_expansion_exhaustsHeadroomOneWadWeiBeforeTheCrossing() public {
        bytes32 id = _expandAtHeadroomTie(2e18 + 1, 1e18, 1e18 + 1, 0);
        assertGe(_pR(meta, id), 1e18, "the rate stays at or above the oracle");
        assertEq(_cU(meta, id), 0, "the budget binds first");
        assertEq(lens.lambda(id), 1e18, "the next mint issues at par");
    }

    function test_expansion_leavesOneWadWeiOfHeadroomAtTheCrossing() public {
        bytes32 id = _expandAtHeadroomTie(2e18 + 1, 1e18 + 1, 1e18 - 1, 1);
        assertEq(_pR(meta, id), 1e18 + 1, "the crossing lands at the oracle");
        assertGt(_cU(meta, id), 0, "the crossing leaves headroom");
    }

    function _expandAtHeadroomTie(
        uint256 genesisRate,
        uint256 oracleRate,
        uint256 crossingSubsidy,
        uint256 remainingHeadroom
    ) internal returns (bytes32 id) {
        // The genesis produces one RT and one dollar of headroom, so one wei of lambda changes the cap by one wei.
        src.setRate(genesisRate);
        id = _genesis(2e6, 0.1e18);
        src.setRate(oracleRate);

        uint256 supply = meta.currency(id).rt.totalSupply();
        uint256 lam = lens.lambda(id);
        assertEq(supply, 1e18, "pre-trade RT supply");
        assertEq(_cU(meta, id) * USDC_TO_WAD, 1e18, "pre-trade budget");
        assertGt(lam, 1e18, "strengthening currency");
        assertEq(Math.mulDiv(supply, lam - 1e18, 1e18), crossingSubsidy, "subsidy needed to reach the crossing");

        _expansion(id, 2e6, makeAddr("user"));

        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.sU * USDC_TO_WAD - c.rt.totalSupply(), remainingHeadroom, "post-trade WAD headroom");
    }

    function test_addDepth_refusesACrossingSizedCallAboveTheNavCap() public {
        bytes32 id = _genesis();
        uint256 supply = meta.currency(id).rt.totalSupply() / USDC_TO_WAD;
        uint256 usdcIn = supply + 1_000e6;
        meta.pushToHub(id, usdcIn - GENESIS_HUB);
        src.setRate(800e18);

        vm.expectPartialRevert(Errors.Core__DepthNavExceeded.selector);
        keeper.addDepth(id, usdcIn, 1, type(uint160).max);
    }

    function _assertExpansionAtTheCrossing(uint256 oracleRate) internal {
        bytes32 id = _genesis();
        src.setRate(oracleRate);
        uint256 supply = meta.currency(id).rt.totalSupply();
        uint256 purse = _cU(meta, id);

        _expansion(id, 2 * supply / USDC_TO_WAD, makeAddr("user"));

        assertApproxEqAbs(_pR(meta, id), oracleRate, 1, "expansion settles at the oracle");
        if (oracleRate < INIT_RATE) assertGt(_cU(meta, id), 0, "crossing leaves unused headroom");
        else assertGt(_cU(meta, id), purse, "throttle refills headroom");
    }

    /// @notice The pinned build as a special case of the live one: at `FR = 1` the premium
    /// is identically zero, so an expansion leaves `C_U` exactly where it found it.
    /// @dev WHY THIS IS NOT A TRIVIAL TEST. A `lambda` pinned at 1 makes the slice identically
    /// zero, so every purse assertion written against the pinned rule passes vacuously;
    /// this one says the parity case survives unpinning rather than merely that it once held.
    /// It is also the regression that would fire if `lambda` were ever wired to a rule that
    /// misses par -- the same failure `test_lambda_isOneAtParity` catches in the view, caught
    /// here in the money.
    function test_expansion_leavesTheConvergencePurseUnmovedAtParity() public {
        bytes32 id = _genesis();
        assertEq(lens.lambda(id), 1e18, "the fixture is at parity");
        uint256 purseBefore = _cU(meta, id);

        _expansion(id, EXPAND_IN, makeAddr("user"));

        assertEq(_cU(meta, id), purseBefore, "Delta_U(1 - 1) = 0, exactly");
    }

    /// @notice Canon's P7 row (`core-maths.md:603`) carries the SAME `C_U` term as P1, and
    /// `addDepth` inherits it from the one shared `_mintLegs` rather than repeating it.
    /// @dev THE PAIR IS THE POINT. Canon `:236` says the rule governs "all lambda-paying
    /// issuance -- P1 expansions and P7 deploys alike", and `_mintLegs` has exactly those two
    /// callers (`_mint` for P1, `addDepth` for P7), so one multiplication covers both rows.
    /// Testing only `expansion` would leave the allocator-driven path -- where the sizes are
    /// LARGER, not smaller -- unproven.
    /// @dev The call stays below the depth NAV cap so the funding rule can be checked directly.
    function test_addDepth_movesTheConvergencePurseByTheAbovePariSlice() public {
        bytes32 id = _genesis();
        src.setRate(DEVALUED_RATE);
        uint256 lam = lens.lambda(id);
        uint256 purseBefore = _cU(meta, id);

        uint256 amount = 500e6;
        keeper.addDepth(id, amount, 1, type(uint160).max);

        uint256 predicted = amount - Math.mulDiv(amount, lam, 1e18); // u(1 - lambda)
        assertApproxEqAbs(_cU(meta, id) - purseBefore, predicted, 1, "P7's C_U column, to the 6dp floor");
    }

    /// @notice Every expansion moves `P_R` toward `O_R` -- Proposition 2's convergence
    /// direction (`core-maths.md:239`) -- and, with it, walks `lambda` back toward par. The
    /// rule undoing its own reason to exist is the closed loop nothing else here asserts.
    /// @dev DIRECTION, NOT MAGNITUDE, AND THE DOCBLOCK SAYS SO BECAUSE THE MUTATIONS DID.
    /// Proposition 2's drift is the derivative at `Delta_U = 0` and this expansion is finite,
    /// so the claims asserted are the ones that survive that gap: `P_R` rises, does not
    /// overshoot `O_R`, and `lambda` ends strictly between where it started and one.
    /// @dev WHAT IT KILLS, MEASURED RATHER THAN CLAIMED: inverting `FR` to `O_R/P_R` (`P_R`
    /// then does not move at all, since the mint lands exactly on the protocol rate). What
    /// it does NOT kill, also measured: scaling the fiat leg by `lambda` as well, which
    /// weakens the drift to `lambda*(O_R - P_R)/S_R` without changing its sign, and
    /// re-pinning `lambda` at one, which converges faster rather than not at all. Those two
    /// die in `test_mint_scalesTheRedemptionLegAndLeavesTheFiatLegAtTheOracle` and the purse
    /// tests respectively; no assertion here is load-bearing for either.
    function test_expansion_movesTheProtocolRateTowardTheOracle() public {
        bytes32 id = _genesis();
        src.setRate(DEVALUED_RATE);
        uint256 before = _pR(meta, id);

        _expansion(id, EXPAND_IN, makeAddr("user"));

        assertGt(_pR(meta, id), before, "P_R rose toward the oracle");
        assertLt(_pR(meta, id), _oR(meta, id), "and did not overshoot it");
        assertLt(lens.lambda(id), 1e18, "lambda is still below par, having only partly closed the gap");
        assertGt(lens.lambda(id), 0.5e18, "but nearer to it than the 1/2 it started at");
    }

    /// @notice DISCHARGED DIRECTLY: Proposition 8 (`core-maths.md:669`) is
    /// lambda-INDEPENDENT, and `navL()` still rises by the dollars in less the rise in the
    /// user's liability when `lambda = 1/2`.
    /// @dev THE PARITY-ONLY FIXTURE COULD NOT ANSWER THIS AND IT IS NOT ITS FAULT.
    /// `ExpansionTest.test_expansion_raisesNavLByTheDollarsLessTheUserLiability` runs against
    /// the fixture's NGN gate at its genesis rate, and genesis opens at `P_R = O_R`, so that
    /// fixture can only ever express `FR = 1`. It passes untouched once `lambda` is live, which
    /// says the identity survives at parity -- not that it survives the funding rule. This
    /// test is the same assertion on the same identity, moved onto a source that can leave
    /// par, which is where lambda-independence actually gets settled.
    /// @dev THE ASSERTION IS COPIED, NOT REDERIVED, so a divergence between the two is a
    /// divergence in the SOURCE and not in two authors' algebra: `V_F(W_F)` is the
    /// circulating fiat marked at `1/D`, and the claim is
    /// `Delta navL == Delta_U - Delta V_F(W_F)`. Two raw units of tolerance, as there.
    function test_expansion_raisesNavLByTheDollarsLessTheUserLiabilityAtLambdaBelowPar() public {
        bytes32 id = _genesis();
        src.setRate(DEVALUED_RATE);
        assertEq(lens.lambda(id), 0.5e18, "the identity is being tested away from par");

        DataTypes.Currency memory before = meta.currency(id);
        uint256 wFBefore = before.ft.totalSupply() - _vpammFt(meta, id) - before.zF;
        uint256 navUBefore = Math.mulDiv(wFBefore, 1e18, _dMark(meta, id)) / 1e12;
        uint256 navBefore = meta.navL();

        _expansion(id, EXPAND_IN, makeAddr("user"));

        DataTypes.Currency memory c = meta.currency(id);
        uint256 wFAfter = c.ft.totalSupply() - _vpammFt(meta, id) - c.zF;
        uint256 navUAfter = Math.mulDiv(wFAfter, 1e18, _dMark(meta, id)) / 1e12;

        emit log_named_uint("lambda            ", lens.lambda(id));
        emit log_named_uint("navL() before     ", navBefore);
        emit log_named_uint("navL() after      ", meta.navL());
        emit log_named_uint("V_F(W_F) before   ", navUBefore);
        emit log_named_uint("V_F(W_F) after    ", navUAfter);

        int256 measuredDelta = int256(meta.navL()) - int256(navBefore);
        int256 predictedDelta = int256(EXPAND_IN) - (int256(navUAfter) - int256(navUBefore));
        assertApproxEqAbs(measuredDelta, predictedDelta, 2, "Proposition 8 holds at lambda != 1");
    }

    /// @dev Pinned by selector: a bare `expectRevert` would pass with `_currency`'s check
    /// deleted, since `lambda` would then divide by a zero supply and panic instead.
    function test_lambda_revertsForAnUnknownCurrency() public {
        _genesis();
        bytes32 id = keccak256("NOPE");
        vm.expectRevert(abi.encodeWithSelector(Errors.Core__UnknownCurrency.selector, id));
        lens.lambda(id);
    }

    /// @notice A zero reference rate is named rather than left to divide by zero: `FR` needs
    /// `O_R` in its denominator and the feed is the one input this contract does not control.
    /// @dev THE STATE IS NOT FABRICATED, IT IS AN EXTERNAL DEPENDENCY MISBEHAVING, which is
    /// the case AGENTS.md section 13 asks for a mock of rather than warns against. Nothing in
    /// `MetaVifi` constrains what `c.rateSource.rate(id)` returns, and `ControlledRateSource`
    /// is the same real `IRateSource` implementation four other suites drive genesis with.
    /// @dev PINNED BY SELECTOR. A bare `expectRevert` would pass with the guard deleted --
    /// `mulDiv` would panic on the zero denominator instead, and the test could not tell a
    /// named refusal from an arithmetic accident. `id` is hoisted for the same class of
    /// reason the file's other reverting tests hoist: the cheat applies to the NEXT call.
    function test_lambda_revertsWhenTheReferenceRateIsZero() public {
        bytes32 id = _genesis();
        src.setRate(0);

        vm.expectRevert(Errors.Core__ReferenceRateZero.selector);
        lens.lambda(id);
    }

    /// @notice A rate source that starts to read zero stops every entry by name, exact-in and exact-out. With no desk
    /// price posted a holder can still leave: the VARQ exit is sized off the protocol rate, not the oracle
    function test_expansion_revertsWhileTheReferenceRateReadsZeroAndHoldersStillExit() public {
        bytes32 id = _genesis();
        _expansion(id, EXPAND_IN, address(router));
        DataTypes.Currency memory c = meta.currency(id);
        uint256 held = c.ft.balanceOf(address(router));
        address alice = makeAddr("alice");

        src.setRate(0);

        fundUSDC(address(router), EXPAND_IN);
        bytes memory refusal = _viaVARQ(meta, id, abi.encodeWithSelector(Errors.Core__ReferenceRateZero.selector));
        vm.expectRevert(refusal);
        router.expansion(id, EXPAND_IN, alice);

        vm.expectRevert(refusal);
        router.expand(id, int256(1_000e18), alice);

        uint256 sR = c.rt.totalSupply();
        uint256 usdcOut = router.contraction(id, held / 2, alice);
        assertGt(usdcOut, 0, "the exit pays");
        assertEq(IERC20(Addresses.USDC).balanceOf(alice), usdcOut, "to the recipient");
        assertEq(c.ft.balanceOf(address(router)), held - held / 2, "for exactly the fiat it took");
        assertLt(c.rt.totalSupply(), sR, "and it exercised redemption tokens");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*              I2: the budget and the split                 */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Canon's `Delta^cap_U = C_U/(lambda-1)` (`core-maths.md:231`) through the real
    /// P1 route: an expansion of exactly the cap spends the convergence purse to EXACTLY
    /// zero, and every view that reads `C_U` still answers afterwards.
    /// @dev "EXACTLY ZERO" IS CANON'S WORD (`:236`) AND IT IS ASSERTED AS ONE, with no
    /// tolerance, unlike the two `Delta_U(1-lambda)` tests above. It survives the 6dp/18dp
    /// floor `_headroom` takes on `S_R` because the capped branch mints `Delta_U + C_U`
    /// worth of R and both terms are whole raw USDC units, so there is no residue left to
    /// truncate. A split written as canon's two literal legs -- floor `Delta^cap_U`, then
    /// multiply the floor back up by `lambda` -- would leave a raw unit here instead.
    /// @dev IT RUNS THROUGH `expansion` AND NOT THE HARNESS'S BARE MINT, deliberately. It is
    /// the only test in this section on the real production P1 route, so it is the one that
    /// says the budget survives everything `expansion` does after `_mintLegs` returns -- the
    /// forward swap of the whole subsidized R leg, the parked-book round trip, and the
    /// `S_R = X_R + Z_R` reassertion at the end. The rest of this section reads `rtOut`,
    /// which that route never exposes.
    function test_expansion_spendsThePurseToExactlyZeroAtTheCap() public {
        bytes32 id = _genesis();
        src.setRate(SUBSIDY_RATE);
        assertEq(lens.lambda(id), 5e18, "the fixture subsidizes five R per dollar");

        uint256 purseBefore = _cU(meta, id);
        uint256 cap = _cap(id);
        assertEq(cap, purseBefore / 4, "Delta^cap_U = C_U/(lambda-1) is a quarter of the purse at lambda = 5");

        _expansion(id, cap, makeAddr("user"));

        assertEq(_cU(meta, id), 0, "canon's cap spends C_U to exactly zero, not to a residue");
        assertGt(meta.navL(), 0, "and the valuation the float strategy reports still reads");
    }

    /// @notice The split itself (`core-maths.md:231`): a trade past the cap issues
    /// `Delta^cap_U` at the FROZEN `lambda` and the remainder at `lambda = 1`.
    /// @dev THE ASSERTION IS WRITTEN IN CANON'S TWO-LEG FORM AND THE SOURCE IS WRITTEN AS A
    /// CEILING; that they agree to the wei is the point of the test. `_fundedR` computes
    /// `Delta_U + min(Delta_U(lambda-1), C_U)` because the literal form floors a division and
    /// multiplies the floor back up, so the two coincide exactly only where the cap divides
    /// evenly -- which this fixture arranges (`C_U = 50_000`, `lambda - 1 = 4`) precisely so
    /// that the equality can be asserted rather than approximated.
    /// @dev DRIVEN THROUGH `exposed_mint` BECAUSE `rtOut` IS THE OBSERVABLE. `expansion`
    /// swaps the minted R away inside the same call and returns `Delta_F + Delta^swap_F`, so
    /// the R leg the split actually sizes is never visible on its return.
    function test_mint_issuesTheCapAtTheFrozenLambdaAndTheRemainderAtPar() public {
        bytes32 id = _genesis();
        src.setRate(SUBSIDY_RATE);
        uint256 lam = lens.lambda(id);
        uint256 cap = _cap(id);
        uint256 usdcIn = cap * 2;

        fundUSDC(address(this), usdcIn);
        IERC20(Addresses.USDC).transfer(address(meta), usdcIn);
        (, uint256 rtOut) = meta.exposed_mint(id, usdcIn);

        uint256 capDeltaU = cap * 1e12;
        uint256 deltaU = usdcIn * 1e12;
        uint256 twoLegs = Math.mulDiv(capDeltaU, lam, 1e18) + (deltaU - capDeltaU); // frozen lambda, then par
        assertEq(rtOut, twoLegs, "canon's split, leg for leg");
        assertLt(rtOut, Math.mulDiv(deltaU, lam, 1e18), "and strictly under what the unbudgeted rule would have minted");
        assertEq(_cU(meta, id), 0, "the first leg spent the purse to exactly zero");
    }

    /// @notice THE LIVENESS TEST, and the one the mutation kills: an over-budget issuance
    /// leaves `navL()` readable. Without the split it commits, leaves `S_R > S_U`, and takes
    /// `navL()` and `cU(id)` down with `Core__HeadroomNegative` for good.
    /// @dev `navL()` IS READ FIRST, BEFORE `cU(id)`, and the order is the whole design of
    /// this test. Both views reach `_headroom`, so either would die under the mutation; only
    /// this order makes the failure name the number `VifiUSDC` prices every share against,
    /// which is where the bug would actually have been felt.
    /// @dev THREE TIMES THE CAP, not one unit past it. One unit past is the minimum that
    /// breaks the unguarded build and would be the sharper regression test if the split were
    /// merely inexact; what is being defended here is that arbitrarily large trades are safe,
    /// so the size is chosen to be far outside the budget rather than adjacent to it.
    /// @dev BOTH MUTATIONS WERE RUN AND BOTH LAND HERE. `_fundedR` reduced to the raw
    /// `mulDiv(deltaU, lam, 1e18)` fails this test at
    /// `Core__HeadroomNegative(137_500, 237_500)` -- thrown out of `navL()`, on state the mint had
    /// already committed. Moving its budget read below `_mintLegs`' `c.sU += usdcIn` (so the
    /// cap is sized off the purse the trade has already grown) fails it at
    /// `Core__HeadroomNegative(137_500, 175_000)`: less wrong, equally bricked.
    function test_mint_pastTheCapLeavesTheValuationReadable() public {
        bytes32 id = _genesis();
        src.setRate(SUBSIDY_RATE);
        uint256 usdcIn = _cap(id) * 3;

        fundUSDC(address(this), usdcIn);
        IERC20(Addresses.USDC).transfer(address(meta), usdcIn);
        meta.exposed_mint(id, usdcIn);

        assertGt(meta.navL(), 0, "navL() still answers after an over-budget issuance");
        assertEq(_cU(meta, id), 0, "and the purse is spent, not overdrawn");
    }

    /// @notice A budget-exhausting depth addition is now refused by the tighter NAV cap.
    /// @dev The expansion tests above exercise the full subsidy budget independently.
    function test_addDepth_refusesABudgetExhaustingCallAboveTheNavCap() public {
        bytes32 id = _genesis();
        src.setRate(SUBSIDY_RATE);
        uint256 cap = _cap(id);

        vm.expectPartialRevert(Errors.Core__DepthNavExceeded.selector);
        keeper.addDepth(id, cap * 2, 1, type(uint160).max);
    }

    /// @notice The PROPERTY, fuzzed across the boundary rather than sampled at it: `C_U`
    /// never goes negative, is never increased by a subsidy, and is exactly zero on every
    /// trade at or past canon's cap.
    /// @dev THE MECHANISM IS DELIBERATELY NOT ASSERTED HERE. `test_mint_issuesTheCapAt...`
    /// pins the two legs; this one pins what the legs are FOR, so a future funding rule that
    /// spends the purse by some other arithmetic still has to satisfy it. `cU(id)` and
    /// `navL()` are called rather than merely compared -- both revert `Core__HeadroomNegative` on a
    /// negative purse, so reaching the assertion at all is half of what is being tested.
    /// @dev THE `== 0` IS AN IFF, AND IT IS EXACT ON BOTH SIDES because this fixture's
    /// arithmetic leaves no residue: `S_R` starts at a whole multiple of `1e12` and `lambda`
    /// is exactly `5`, so an under-cap trade moves the purse by exactly `4*Delta_U` and
    /// cannot floor onto zero early.
    /// @dev BOUNDED TO `[1, 3*cap]`, NOT ASSUMED (AGENTS.md section 13): the interesting
    /// region is the boundary, and three times the cap is deep enough into the split's
    /// second leg to catch a budget that was merely too generous rather than absent.
    /// @dev RUN COUNT CAPPED INLINE, for `test_fuzz_lambda_obeysI1SameSideCoupling`'s reason
    /// and by the same measurement: `_genesis()` sits in the fuzz body because each run needs
    /// its own currency, and it costs about 0.22s warm. 16 runs straddle a one-dimensional
    /// boundary amply; Foundry's default 256 would have cost more wall time than the other
    /// 24 suites in this repo put together.
    /// forge-config: default.fuzz.runs = 16
    function test_fuzz_mint_neverSpendsPastThePurse(uint256 usdcIn) public {
        bytes32 id = _genesis();
        src.setRate(SUBSIDY_RATE);
        uint256 cap = _cap(id);
        uint256 purseBefore = _cU(meta, id);
        usdcIn = bound(usdcIn, 1, cap * 3);

        fundUSDC(address(this), usdcIn);
        IERC20(Addresses.USDC).transfer(address(meta), usdcIn);
        meta.exposed_mint(id, usdcIn);

        uint256 purseAfter = _cU(meta, id); // reverts Core__HeadroomNegative if the subsidy overdrew
        assertGt(meta.navL(), 0, "the valuation still reads at every size");
        assertLe(purseAfter, purseBefore, "a strengthening spends the purse and never fills it");
        assertEq(purseAfter == 0, usdcIn >= cap, "empty exactly at and past canon's Delta^cap_U");
    }

    /// @notice I2's pause, canon's s4 (`core-maths.md:231`): `lambda = 1` whenever `FR > 1`
    /// and `C_U <= epsilon*S_R`. The state is reached honestly -- by spending the purse
    /// through the split -- rather than constructed.
    /// @dev `FR` IS ASSERTED TO BE ABOVE PAR AT THE POINT THE PAUSE IS READ, which is what
    /// separates s4 from parity. An expansion moves `P_R` toward `O_R` (Proposition 2), so a
    /// large enough subsidy would converge the currency out of the strengthening state
    /// entirely and `lambda = 1` would then be I1's equality case rather than the budget's
    /// clamp -- a test that skipped this assertion would pass for the wrong reason.
    /// @dev IT IS THE PAUSE AND NOT THE SPLIT THAT IS BEING READ. The purse is already at
    /// zero when this asserts, so `_fundedR` would issue at par regardless; what is pinned
    /// here is that the QUOTE says so, which is the half of I2 that lives in `lambda(id)`.
    function test_lambda_pausesTheSubsidyOnceThePurseIsSpent() public {
        bytes32 id = _genesis();
        src.setRate(SUBSIDY_RATE);
        uint256 usdcIn = _cap(id) * 2;

        fundUSDC(address(this), usdcIn);
        IERC20(Addresses.USDC).transfer(address(meta), usdcIn);
        meta.exposed_mint(id, usdcIn);

        assertEq(_cU(meta, id), 0, "the purse is spent");
        assertGt(_fr(id), 1e18, "and the currency is still strengthening, so this is s4 and not parity");
        assertEq(lens.lambda(id), 1e18, "I2: lambda = 1 whenever FR > 1 and C_U <= epsilon*S_R");
    }

    /// @notice `epsilon` is a rounding TOLERANCE and not a trigger (`core-maths.md:236`):
    /// a purse below `epsilon*S_R` leaves the pause armed, and one above it releases the
    /// subsidy again.
    /// @dev BOTH REFILLS ARE SIZED OFF THE CONTRACT'S OWN `epsilon`, not off raw units, so
    /// this straddles the real boundary at whatever `S_R` the fixture happens to reach. Each
    /// puts back half of what goes in, so the two purses land at about half the threshold
    /// and about four and a half times it -- deliberately not adjacent to the boundary,
    /// because `lambda` at the devaluation rate floors and a refill aimed exactly at it
    /// could land either side.
    /// @dev THE REFILL IS A DEVALUATION MINT, WHICH IS THE ONLY THING THAT FILLS `C_U` HERE.
    /// I1 is what makes that true rather than a fixture choice: `Delta C_U = Delta_U(1-lambda)`
    /// is non-negative exactly when `FR <= 1` (`:229`), so the purse can only be refilled from
    /// the side of par the subsidy does not spend. The rate is set to twice `P_R` for a clean
    /// `lambda = 1/2`, then back to `SUBSIDY_RATE` to read the pause.
    /// @dev IT DOES NOT PIN `epsilon`'s VALUE AND IS NOT TRYING TO -- MEASURED, NOT ASSUMED.
    /// Both sizes are read back through `_pauseAt`, so moving the constant moves the test
    /// with it: `EPSILON` at `4e8`, `2e9` and `5e9` were all run against this test and all
    /// three passed. That is the right shape for a number canon calls a rounding tolerance
    /// and whose value nothing's solvency rests on -- `_fundedR` caps the spend at `C_U`
    /// itself, so `epsilon` only decides at what dust the QUOTE stops advertising a subsidy.
    /// What this pins instead is the CONDITION: that the pause is a comparison against
    /// `epsilon*S_R` and not against `C_U == 0` (the `== 0` mutation releases on the dust
    /// refill and kills the middle assertion), and that it is gated on `FR > 1` (dropping
    /// that gate clamps the devaluation refill itself to `lambda = 1`, which puts nothing
    /// back and kills the first). `epsilon`'s upper bound is fenced elsewhere, by
    /// `test_lambda_risesAboveParWhenTheOracleFallsBelow...`: it reads `lambda = 2` against a
    /// genesis purse that is exactly `S_R` in matched units, so any `epsilon >= 1` fails.
    function test_lambda_pauseIsAToleranceAndNotATrigger() public {
        bytes32 id = _genesis();
        src.setRate(SUBSIDY_RATE);
        uint256 spend = _cap(id) * 2;
        fundUSDC(address(this), spend);
        IERC20(Addresses.USDC).transfer(address(meta), spend);
        meta.exposed_mint(id, spend);
        assertEq(_cU(meta, id), 0, "s4 reached through the split, not constructed");

        uint256 threshold = _pauseAt(id); // epsilon*S_R, in raw USDC units
        assertGt(threshold, 4, "the fixture's book is large enough for the boundary to have room either side");

        // A dust refill: `lambda = 1/2` at twice `P_R`, so half of what goes in stays.
        src.setRate(_pR(meta, id) * 2);
        _refill(id, threshold); // -> C_U ~ threshold/2, under the boundary
        src.setRate(SUBSIDY_RATE);
        assertGt(_cU(meta, id), 0, "the purse is no longer empty");
        assertLe(_cU(meta, id), threshold, "but it is still inside the rounding tolerance");
        assertEq(lens.lambda(id), 1e18, "so the pause is still armed -- a tolerance, not a trigger");

        // And a real one, four times the boundary.
        src.setRate(_pR(meta, id) * 2);
        _refill(id, threshold * 8);
        src.setRate(SUBSIDY_RATE);
        assertGt(_cU(meta, id), threshold, "the purse is funded again");
        assertGt(lens.lambda(id), 1e18, "and the subsidy is quoted again");
    }

    /// @dev A bare mint used only to move `C_U`, never to assert on: the two purse tests
    /// above own the `Delta_U(1-lambda)` claim.
    function _refill(bytes32 id, uint256 usdcIn) internal {
        fundUSDC(address(this), usdcIn);
        IERC20(Addresses.USDC).transfer(address(meta), usdcIn);
        meta.exposed_mint(id, usdcIn);
    }
}
