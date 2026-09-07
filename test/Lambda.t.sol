// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {ControlledRateSource} from "./Factory.t.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Canon's funding rule `lambda` (Definition 6, `core-maths.md:236`) at its active
/// instance `lambda = FR^n`, `n = 1` -- the repricing dial this POC had pinned at WAD from
/// milestone 1 until M3 built the purse `C_U` for its premium to land in.
/// @dev THE RULE IS ONE MULTIPLICATION AND THE TESTS ARE ABOUT WHERE IT IS *NOT* APPLIED.
/// Theorem 1's P1 row (`:597`) reads `+Delta_U | +Delta_U*lambda | ...` and P7's (`:603`)
/// `+u | +u*lambda | ...`: `lambda` sits on `Delta S_R` ALONE and `Delta S_F` is `Delta_U*O_R`
/// at every lambda. Scaling both legs is the obvious wrong turn, and it is a QUIET one --
/// it preserves the convergence direction and the whole `C_U` column, and degrades only the
/// strength of the repricing -- so
/// `test_mint_scalesTheRedemptionLegAndLeavesTheFiatLegAtTheOracle` pins both legs of one
/// mint against independently derived numbers rather than asserting a ratio. That test is
/// the only one in this file the mutation kills; see its own note for the measurement.
/// @dev THE SECOND THING THAT COULD HAVE GONE WRONG IS AN ACCOUNTING ENTRY, and the tests
/// prove none was needed. `C_U = S_U - S_R` is derived (`MetaVifi._headroom`), so
/// `Delta S_U = +Delta_U` against `Delta S_R = +Delta_U*lambda` IS canon's
/// `Delta C_U = +Delta_U(1-lambda)` by construction. The two purse tests below measure that
/// delta across a real P1 and a real P7 against the row's own formula; a `cU` credit written
/// anywhere would double it.
/// @dev THE FIXTURE IS `Depth.t.sol`'s CONTROLLED SOURCE, not the pinned Chainlink feed.
/// `FR` is `P_R/O_R` and genesis opens at `P_R = O_R` (`GenesisMath.f0 = X_R*O_R`), so a
/// fixed-block feed can only ever express `FR = 1` -- every interesting state of this rule
/// needs `O_R` to MOVE after registration, which is what `ControlledRateSource` is for.
/// @dev I2 (`:231`), THE BUDGET, IS NOT IN THIS TASK AND IS DELIBERATELY NOT TESTED HERE.
/// `lambda(id)` returns the raw rule, so at `FR > 1` it mints more R than dollars in with no
/// floor under the spend. Measured against this fixture while writing these tests: an
/// expansion of exactly `C_U/(lambda-1)` lands the purse on zero to the unit -- canon's
/// `Delta^cap_U` -- and one raw USDC unit more COMMITS, then reverts `cU(id)` and `navL()`
/// forever after with `HeadroomNegative`. Asserting that would be pinning a bug as a spec,
/// so the `FR > 1` tests below read the VIEW and never issue against it.
contract LambdaTest is ForkFixture {
    MetaVifiHarness internal meta;
    ViFiFactory internal factory;
    ViFiRouter internal router;
    SSAMMHook internal hook;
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
    // Canon's s3 -- read-only here, for I2's absence.
    uint256 internal constant STRENGTHENED_RATE = 500e18;

    // What the P1 and P7 tests issue. Deliberately unequal so a purse assertion that
    // happened to read the wrong operation's row would not land on the right number.
    uint256 internal constant EXPAND_IN = 10_000e6;
    uint256 internal constant ADD = 6_000e6;
    uint256 internal constant GENESIS_HUB = 50_000e6;

    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public override {
        super.setUp();
        src = new ControlledRateSource(INIT_RATE);
        meta = new MetaVifiHarness(Addresses.USDC, Addresses.POOL_MANAGER, Addresses.POSITION_MANAGER, RR_MAX);
        router = new ViFiRouter(Addresses.POOL_MANAGER, address(meta));
        meta.setFloatStrategy(lp);
        meta.setRouter(address(router));
        factory = new ViFiFactory(meta);
        meta.setFactory(address(factory));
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
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        id = factory.createCurrency(
            ViFiFactory.CurrencyParams({
                name: "ViFi vCTL",
                symbol: "vCTL",
                rwaFiat: Addresses.CNGN,
                rateSource: address(src),
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
        meta.pushToHub(id, GENESIS_HUB);
    }

    /// @dev Drives `expansion` as the bound router would -- `Expansion.t.sol`'s helper.
    function _expansion(bytes32 id, uint256 usdcIn, address to) internal returns (uint256 ftOut) {
        fundUSDC(address(router), usdcIn);
        vm.startPrank(address(router));
        IERC20(Addresses.USDC).approve(address(meta), usdcIn);
        ftOut = meta.expansion(id, usdcIn, to);
        vm.stopPrank();
    }

    /// @dev Canon's `FR = P_R/O_R` (Definition 5, `:224`) computed OUTSIDE the contract, off
    /// the two public views the contract publishes separately. Every assertion on `lambda`
    /// below compares against this rather than against a second copy of `lambda`'s own
    /// arithmetic, so the tests cross two code paths instead of restating one.
    function _fr(bytes32 id) internal view returns (uint256) {
        return Math.mulDiv(meta.pR(id), 1e18, meta.oR(id));
    }

    /// @notice I1's equality case (`core-maths.md:229`): `lambda = 1` EXACTLY at `FR = 1`.
    /// @dev THE EXACTNESS IS THE ASSERTION, and it is why this suite uses a round rate.
    /// Genesis mints `S_F = mulDiv(X_R, O_R, WAD)` against `S_R = X_R` (`GenesisMath:60-61`),
    /// so `P_R` is `O_R` to the wei and `FR` is `1e18` with no rounding slack at all. An
    /// `assertApproxEqAbs` here would let a rule that merely passes NEAR par through, and
    /// the whole reason `lambda = 1` had to hold at `FR = 1` before this task could ship is
    /// that it makes the pinned build a special case of the live one rather than a
    /// contradiction of it.
    /// @dev Production change this catches: any funding rule that is not `1` at parity --
    /// an off-by-one in either `mulDiv`, or a rule expressed as `O_R/P_R` (which is also 1
    /// here, and is caught by the two directional tests instead).
    function test_lambda_isOneAtParity() public {
        bytes32 id = _genesis();

        assertEq(meta.pR(id), INIT_RATE, "genesis opens the protocol rate exactly on the oracle");
        assertEq(meta.oR(id), INIT_RATE, "and the oracle has not moved");
        assertEq(_fr(id), 1e18, "so FR is exactly one");
        assertEq(meta.lambda(id), 1e18, "and lambda with it (I1's equality case)");
    }

    /// @notice Canon's s1, a devaluation (`:612`): `O_R > P_R`, so `FR < 1` and issuance is
    /// throttled -- fewer R per dollar, and the above-par slice fills `C_U`.
    /// @dev THE DIRECTION IS THE POINT, not the magnitude. `FR = P_R/O_R` and the inverted
    /// `O_R/P_R` are indistinguishable at parity and give 2 vs 0.5 here, so this test and
    /// its mirror below are what actually pin which way up the ratio is written.
    function test_lambda_fallsBelowParWhenTheOracleRisesAboveTheProtocolRate() public {
        bytes32 id = _genesis();
        src.setRate(DEVALUED_RATE);

        assertGt(meta.oR(id), meta.pR(id), "the fixture is devaluing: the oracle is above the protocol rate");
        assertEq(meta.lambda(id), 0.5e18, "lambda is FR = P_R/O_R = 1/2");
        assertEq(meta.lambda(id), _fr(id), "and it is FR, computed off the two views independently");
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

        assertLt(meta.oR(id), meta.pR(id), "the fixture is strengthening: the oracle is below the protocol rate");
        assertEq(meta.lambda(id), 2e18, "lambda is FR = P_R/O_R = 2");
        assertEq(meta.lambda(id), _fr(id), "and it is FR, computed off the two views independently");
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
        uint256 protocolRate = meta.pR(id);
        rate = bound(rate, protocolRate / 1_000, protocolRate * 1_000);
        src.setRate(rate);

        uint256 lam = meta.lambda(id);
        uint256 fr = _fr(id);

        assertEq(lam, fr, "the active rule is lambda = FR^n at n = 1, so lambda IS FR");
        assertGe((int256(lam) - 1e18) * (int256(fr) - 1e18), 0, "I1: (lambda - 1)(FR - 1) >= 0");
        assertEq(fr == 1e18, lam == 1e18, "I1's equality case: lambda is one exactly when FR is");
    }

    /// @notice Ruling D1, and the single most load-bearing assertion in this file: `lambda`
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
    /// @dev Production change this catches: `ftOut = mulDiv(wad, rate, 1e18)` growing a
    /// `lambda` factor. It fails the fiat assertion while leaving the R one green.
    function test_mint_scalesTheRedemptionLegAndLeavesTheFiatLegAtTheOracle() public {
        bytes32 id = _genesis();
        src.setRate(DEVALUED_RATE);
        uint256 lam = meta.lambda(id);
        assertEq(lam, 0.5e18, "the fixture is throttled to half an R per dollar");

        fundUSDC(address(this), EXPAND_IN);
        IERC20(Addresses.USDC).approve(address(meta), EXPAND_IN);
        (uint256 ftOut, uint256 rtOut) = meta.exposed_mint(id, EXPAND_IN);

        uint256 wad = EXPAND_IN * 1e12;
        assertEq(ftOut, Math.mulDiv(wad, DEVALUED_RATE, 1e18), "Delta_F = Delta_U * O_R, unscaled by lambda");
        assertEq(rtOut, Math.mulDiv(wad, lam, 1e18), "Delta_R = Delta_U * lambda");
        assertEq(rtOut, wad / 2, "and at FR = 1/2 that is half of par, stated as a number");
    }

    /// @notice Canon's P1 row's `C_U` column (`core-maths.md:597`): an expansion moves the
    /// convergence purse by exactly `Delta_U(1 - lambda)`. This is the property the whole
    /// funding rule exists for.
    /// @dev NOTHING IN THE SOURCE BOOKS THIS, AND THAT IS THE FINDING. `C_U = S_U - S_R` is
    /// derived (`MetaVifi._headroom`), so `_mint`'s `c.sU += usdcIn` against `_mintLegs`'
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
        uint256 lam = meta.lambda(id);
        uint256 purseBefore = meta.cU(id);

        _expansion(id, EXPAND_IN, makeAddr("user"));

        uint256 predicted = EXPAND_IN - Math.mulDiv(EXPAND_IN, lam, 1e18); // Delta_U(1 - lambda)
        emit log_named_uint("lambda                 ", lam);
        emit log_named_uint("C_U before             ", purseBefore);
        emit log_named_uint("C_U after              ", meta.cU(id));
        emit log_named_uint("canon's Delta_U(1-lambda)", predicted);

        assertGt(meta.cU(id), purseBefore, "a devaluation GROWS the purse (I1's whole point)");
        assertApproxEqAbs(meta.cU(id) - purseBefore, predicted, 1, "P1's C_U column, to the 6dp floor");
    }

    /// @notice The pinned build as a special case of the live one: at `FR = 1` the premium
    /// is identically zero, so an expansion leaves `C_U` exactly where it found it.
    /// @dev WHY THIS IS NOT A TRIVIAL TEST. `lambda = 1` made the slice identically zero for
    /// four milestones, so every purse assertion written before this task passes vacuously;
    /// this one says the parity case survived unpinning rather than merely that it once held.
    /// It is also the regression that would fire if `lambda` were ever wired to a rule that
    /// misses par -- the same failure `test_lambda_isOneAtParity` catches in the view, caught
    /// here in the money.
    function test_expansion_leavesTheConvergencePurseUnmovedAtParity() public {
        bytes32 id = _genesis();
        assertEq(meta.lambda(id), 1e18, "the fixture is at parity");
        uint256 purseBefore = meta.cU(id);

        _expansion(id, EXPAND_IN, makeAddr("user"));

        assertEq(meta.cU(id), purseBefore, "Delta_U(1 - 1) = 0, exactly");
    }

    /// @notice Canon's P7 row (`core-maths.md:603`) carries the SAME `C_U` term as P1, and
    /// `addDepth` inherits it from the one shared `_mintLegs` rather than repeating it.
    /// @dev THE PAIR IS THE POINT. Canon `:236` says the rule governs "all lambda-paying
    /// issuance -- P1 expansions and P7 deploys alike", and `_mintLegs` has exactly those two
    /// callers (`_mint` for P1, `addDepth` for P7), so one multiplication covers both rows.
    /// Testing only `expansion` would leave the allocator-driven path -- where the sizes are
    /// LARGER, not smaller -- unproven.
    /// @dev `ADD` IS NOT `EXPAND_IN`, deliberately: with the two equal, a P7 assertion that
    /// had accidentally been handed P1's number would still pass.
    function test_addDepth_movesTheConvergencePurseByTheAbovePariSlice() public {
        bytes32 id = _genesis();
        src.setRate(DEVALUED_RATE);
        uint256 lam = meta.lambda(id);
        uint256 purseBefore = meta.cU(id);

        meta.addDepth(id, ADD);

        uint256 predicted = ADD - Math.mulDiv(ADD, lam, 1e18); // u(1 - lambda)
        assertApproxEqAbs(meta.cU(id) - purseBefore, predicted, 1, "P7's C_U column, to the 6dp floor");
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
        uint256 before = meta.pR(id);

        _expansion(id, EXPAND_IN, makeAddr("user"));

        assertGt(meta.pR(id), before, "P_R rose toward the oracle");
        assertLt(meta.pR(id), meta.oR(id), "and did not overshoot it");
        assertLt(meta.lambda(id), 1e18, "lambda is still below par, having only partly closed the gap");
        assertGt(meta.lambda(id), 0.5e18, "but nearer to it than the 1/2 it started at");
    }

    /// @notice Ruling D3, discharged directly: Proposition 8 (`core-maths.md:669`) is
    /// lambda-INDEPENDENT, and `navL()` still rises by the dollars in less the rise in the
    /// user's liability when `lambda = 1/2`.
    /// @dev THE M2D TEST COULD NOT ANSWER THIS AND IT IS NOT ITS FAULT.
    /// `ExpansionTest.test_expansion_raisesNavLByTheDollarsLessTheUserLiability` runs against
    /// the Chainlink feed at a pinned block, and genesis opens at `P_R = O_R`, so that
    /// fixture can only ever express `FR = 1`. It passes untouched after this task, which
    /// says the identity survives at parity -- not that it survives the funding rule. This
    /// test is the same assertion on the same identity, moved onto a source that can leave
    /// par, and it is where D3 actually gets settled.
    /// @dev THE ASSERTION IS COPIED, NOT REDERIVED, so a divergence between the two is a
    /// divergence in the SOURCE and not in two authors' algebra: `V_F(W_F)` is the
    /// circulating fiat marked at `1/D`, and the claim is
    /// `Delta navL == Delta_U - Delta V_F(W_F)`. Two raw units of tolerance, as there.
    function test_expansion_raisesNavLByTheDollarsLessTheUserLiabilityAtLambdaBelowPar() public {
        bytes32 id = _genesis();
        src.setRate(DEVALUED_RATE);
        assertEq(meta.lambda(id), 0.5e18, "the identity is being tested away from par");

        MetaVifi.Currency memory before = meta.currency(id);
        uint256 wFBefore = before.ft.totalSupply() - before.ft.balanceOf(Addresses.POOL_MANAGER) - before.zF;
        uint256 navUBefore = Math.mulDiv(wFBefore, 1e18, meta.dMark(id)) / 1e12;
        uint256 navBefore = meta.navL();

        _expansion(id, EXPAND_IN, makeAddr("user"));

        MetaVifi.Currency memory c = meta.currency(id);
        uint256 wFAfter = c.ft.totalSupply() - c.ft.balanceOf(Addresses.POOL_MANAGER) - c.zF;
        uint256 navUAfter = Math.mulDiv(wFAfter, 1e18, meta.dMark(id)) / 1e12;

        emit log_named_uint("lambda            ", meta.lambda(id));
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
        bytes32 id = keccak256("vNOPE");
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.UnknownCurrency.selector, id));
        meta.lambda(id);
    }
}
