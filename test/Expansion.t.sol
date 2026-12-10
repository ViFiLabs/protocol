// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "script/helpers/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {TestSwapper} from "./TestSwapper.sol";
import {ssAMMHook} from "src/hooks/ssAMMHook.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {HookMiner} from "v4-periphery/test/shared/HookMiner.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice `MetaVifi.expansion`, canon's P1 entry (`core-maths.md:294-299`) -- the
/// composed mint-and-swap route. Delivers the
/// user everything canon's expansion produces: the mint leg's fiat plus the forward-swap
/// proceeds of the mint leg's redemption tokens, in one call.
/// @dev Every test drives `expansion` through a `TestSwapper`, which holds the lock the core's
/// vpAMM swap needs and pays the USDC in `varqCallback`, via `_expansion`.
contract ExpansionTest is ForkFixture {
    MetaVifi internal meta;
    ViFiFactory internal factory;
    ssAMMHook internal hook;
    TestSwapper internal router;
    address internal rateSource;

    // Mirrors Mint.t.sol's genesis sizing exactly: the fixture that
    // proved this currency's registration, mint and swap paths, reused rather than
    // re-derived.
    /// @dev ABOVE `PROVISION` BY THE BUFFER FLOOR, which is what makes this genesis fundable at
    /// all. `MetaVifi.deployableFloat()` holds back `navL() / 100` (canon's OQ-4 hardcoded
    /// minimum, `mechanism-mechanics/vault.md` Layer 2), and before any currency exists `navL()`
    /// IS this float -- so a float seeded at exactly the provision refuses its own genesis.
    /// `p + p / 99` is the smallest seed whose deployable slice is exactly `p`, which keeps
    /// `PROVISION` below meaning what it meant before the floor landed.
    uint256 internal constant GENESIS_FLOAT = PROVISION + PROVISION / 99;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant EXPAND_IN = 10_000e6;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public override {
        super.setUp();
        rateSource = _gateFor("NGN");
        meta = _deployGovernedCore(RR_MAX);
        router = new TestSwapper(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        factory = _deployFactory(meta);
        meta.setFactory(address(factory));
        _deployKeeper(meta, factory);
    }

    /// @dev Fills the float through the bound strategy, the only route into aU.
    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    /// @dev One mined hook per currency: `BaseCustomCurve` binds a single `PoolKey`, so a
    /// second currency cannot reuse the first's. `hook` keeps the most recent.
    function _createNgn() internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        hook = _deployHookFor(SSAMM_A);
        return _admit(
            ViFiFactory.CurrencyParams({
                currencyName: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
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

    /// @dev Drives `expansion` inside the swapper's lock: the swapper holds `usdcIn` and pays it
    /// through the callback.
    function _expansion(bytes32 id, uint256 usdcIn, address to) internal returns (uint256 ftOut) {
        fundUSDC(address(router), usdcIn);
        ftOut = router.expansion(id, usdcIn, to);
    }

    /// @dev The mint leg alone, `Delta_F = usdcIn * O_R`, computed independently of
    /// `MetaVifi` -- `MintTest`'s own derivation of the value `MintLib.mint` produces before any
    /// swap runs.
    function _deltaF(bytes32 id, uint256 usdcIn) internal view returns (uint256) {
        return Math.mulDiv(usdcIn * 1e12, _oR(meta, id), 1e18);
    }

    /// @notice The user receives everything `expansion` produced, and it is strictly more
    /// than the mint leg alone -- the assertion that proves the swap leg actually ran
    /// rather than `expansion` degenerating into a bare mint plus a transfer.
    /// @dev Production change this catches: deleting the `swapRForF` call (or having
    /// `expansion` pay only `mintedF`) collapses `ftOut` to `Delta_F`, failing the `assertGt`.
    function test_expansion_paysBothLegs() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        DataTypes.Currency memory c = meta.currency(id);
        uint256 deltaF = _deltaF(id, EXPAND_IN);

        uint256 ftOut = _expansion(id, EXPAND_IN, user);

        assertEq(c.ft.balanceOf(user), ftOut, "the user's FT balance equals the returned ftOut");
        assertGt(ftOut, deltaF, "ftOut exceeds the mint leg alone -- the swap leg ran");
    }

    /// @notice Canon's own supply line for P1 (`core-maths.md:299`) mints `Delta_R` and
    /// `Delta_F` and nothing else -- the swap leg moves value, it does not park any.
    /// `MintLib.mint` credits both books and the swap-and-payout below debits them by exactly the
    /// same amounts, so a completed expansion is parked-book-neutral.
    /// @dev Production change this catches: crediting `zF` with `Delta^swap_F` and never
    /// debiting it on payout (the S_F-inflation bug canon's own trap warning names) leaves
    /// `zF` strictly higher than before, failing the equality.
    function test_expansion_leavesTheParkedBooksUnchanged() public {
        bytes32 id = _createNgn();
        DataTypes.Currency memory before = meta.currency(id);

        _expansion(id, EXPAND_IN, makeAddr("user"));

        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.zR, before.zR, "Z_R ends exactly where it started");
        assertEq(c.zF, before.zF, "Z_F ends exactly where it started");
    }

    /// @notice The R-location invariant, `S_R = X_R + Z_R` (`core-maths.md:150`), asserted
    /// over REAL balances rather than ledgers -- Proposition 9's partition-completeness
    /// (`:673`) rests on it, and `expansion` is the first operation that moves R between its
    /// two locations. The third clause is that the router holds nothing at rest.
    /// @dev Clause 1 (`totalSupply == pooled + zR`) is a BACKSTOP, not an independent
    /// check: with the production P step in place (`Core__RLocationInvariantViolated`), any
    /// call that would fail this clause has already reverted inside `expansion` itself, so
    /// by the time this line runs it can only be reached in a state where it was always
    /// going to pass. It earns its place as insurance against someone deleting or
    /// weakening that P step, not as a live discriminator today. Clauses 2 and 3 are
    /// what keep this test worth running: `balanceOf(meta) == zR` and
    /// `balanceOf(router) == 0` are not restatements of anything `expansion` itself
    /// asserts.
    function test_expansion_holdsTheRLocationInvariant() public {
        bytes32 id = _createNgn();

        _expansion(id, EXPAND_IN, makeAddr("user"));

        DataTypes.Currency memory c = meta.currency(id);
        uint256 pooled = c.rt.balanceOf(Addresses.POOL_MANAGER);
        assertEq(c.rt.totalSupply(), pooled + c.zR, "S_R = X_R + Z_R over real balances");
        assertEq(c.xR, pooled, "swapRForF: the X_R ledger is the pool's real holding");
        assertEq(c.rt.balanceOf(address(meta)), c.zR, "the core holds exactly Z_R");
        assertEq(c.rt.balanceOf(address(router)), 0, "the router holds no R at rest");
    }

    /// @notice Canon `:87`: redemption tokens are never user-held. `expansion` is the
    /// operation that would break it if the router's proceeds, rather than the swap's F
    /// output, were ever forwarded to the user.
    /// @dev Production change this catches: paying the user `mintedR` (or any R) instead
    /// of only F leaves `rt.balanceOf(user) > 0`.
    function test_expansion_givesTheUserNoR() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");

        _expansion(id, EXPAND_IN, user);

        DataTypes.Currency memory c = meta.currency(id);
        assertEq(c.rt.balanceOf(user), 0, "R is never user-held (core-maths.md:87)");
    }

    /// @notice Proposition 8 (`core-maths.md:667`), `E_U = NAV_LP + B_U + NAV_U`, holds
    /// identically at every state; `expansion` raises escrow (`E_U`, via `MintLib.mint`'s `sU`) by
    /// exactly `usdcIn`, so with `B_U = 0` the LP book (`navL`) must rise by exactly
    /// `usdcIn` less the RISE in `NAV_U = V_F(W_F)` -- the rise in the WHOLE circulating
    /// liability, not `V_F(ftOut)` alone. `W_F` is read off canon's own fiat-supply
    /// identity, `S_F = W_F + Y_F + Z_F` (invariants, §2) --
    /// `ft.totalSupply() - ft.balanceOf(poolManager) - c.zF` -- independent of `expansion`'s
    /// own bookkeeping.
    /// @dev THE DISTINCTION FROM `V_F(ftOut)` ALONE IS LOAD-BEARING HERE SPECIFICALLY,
    /// because this fixture's genesis already circulates the Issuer's `W_F`
    /// (`registerCurrency`'s `g.wF`), and `expansion`'s swap leg moves the pool's own `rho`
    /// (hence `D = pR + rho`) enough to REPRICE that pre-existing balance -- measured on
    /// this fixture at ~147.65 USDC of the ~214.77 total swing, an order of magnitude
    /// bigger than treating `V_F(ftOut)` alone as the whole liability would predict.
    /// The bare mint's equivalent test never hits this (`Mint.t.sol`'s
    /// `test_mint_raisesNavLByExactlyTheDollarsIn` pins `navLP` flat) because a bare mint
    /// never touches the pool, so `D` barely moves.
    /// Verified independently before writing this assertion: computing the two sides via
    /// two entirely separate identities (this one off `navL()`+`MintLib.mint`'s escrow line, the
    /// other off `ft` balances and `dMark`) landed on the SAME number to the raw unit.
    /// @dev PRODUCTION CHANGE THIS CATCHES, proven by mutation rather than argued: value
    /// entering or leaving the L-book that is NOT
    /// the user's liability -- concretely, `aU` credited alongside `sU` inside `expansion`,
    /// or inside the shared `MintLib.mint` (the exact double-count `MintLib.mint`'s own docblock warns
    /// against). Both mutations moved ONLY this assertion; the other five tests in this
    /// file stayed green.
    /// @dev WHAT IT DOES NOT CATCH, each verified by a surviving mutation rather than
    /// assumed:
    /// (1) An `sU` mis-booking. This assertion never reads `c.sU` -- `EXPAND_IN` on the
    /// right-hand side is the test's own literal, not a readback of storage -- so halving
    /// `MintLib.mint`'s `c.sU += usdcIn` leaves every test in this file, including this one,
    /// green. That class is caught in `Mint.t.sol` instead
    /// (`test_mint_booksTheDollarsAsEscrowNotFloat`), via the same shared `MintLib.mint`.
    /// (2) Any `Z_F`-only error. `zF` enters `navL()`'s parked mark as `+c.zF/D` and this
    /// test's own `W_F` proxy subtracts it as `-c.zF/D`, so it cancels exactly out of
    /// `measuredDelta - predictedDelta` regardless of what value it holds; only
    /// `test_expansion_leavesTheParkedBooksUnchanged` guards `zF` directly.
    /// (3) A `Z_R` marking-convention error (e.g. par instead of `rho/D` in `_marks`).
    /// `expansion` is parked-book-neutral, so `zR` holds the SAME value at both ends of the
    /// call, and any function of an unchanged input contributes zero to either side's
    /// delta. That convention is pinned in `Mint.t.sol` instead, where a bare mint (via the
    /// test harness's `exposed_mint`) leaves the whole minted R leg parked (so `zR` there is
    /// NOT unchanged across the call).
    /// (4) A skipped swap leg entirely -- Step 5 below found this the hard way.
    /// Proposition 8 is an algebraic identity of Definition 4's OWN valuation scheme,
    /// true for ANY state satisfying the location invariants (`S_R = X_R + Z_R`,
    /// `S_F = W_F + Y_F + Z_F`) regardless of which operation produced it; the skip-swap
    /// mutation still restores both parked books to a self-consistent (if wrong) state,
    /// so this assertion holds under it to the same raw-unit tolerance.
    /// `test_expansion_paysBothLegs` and `test_expansion_leavesTheParkedBooksUnchanged` are
    /// what actually prove the swap ran.
    function test_expansion_raisesNavLByTheDollarsLessTheUserLiability() public {
        bytes32 id = _createNgn();
        DataTypes.Currency memory before = meta.currency(id);
        uint256 wFBefore = before.ft.totalSupply() - _vpammFt(meta, id) - before.zF;
        uint256 navUBefore = Math.mulDiv(wFBefore, 1e18, _dMark(meta, id)) / 1e12;
        uint256 navBefore = meta.navL();

        _expansion(id, EXPAND_IN, makeAddr("user"));

        DataTypes.Currency memory c = meta.currency(id);
        uint256 wFAfter = c.ft.totalSupply() - _vpammFt(meta, id) - c.zF;
        uint256 navUAfter = Math.mulDiv(wFAfter, 1e18, _dMark(meta, id)) / 1e12;
        uint256 navAfter = meta.navL();

        emit log_named_uint("navL() before expansion", navBefore);
        emit log_named_uint("navL() after        ", navAfter);
        emit log_named_uint("dollars in          ", EXPAND_IN);
        emit log_named_uint("V_F(W_F) before (pre-existing circulating liability)", navUBefore);
        emit log_named_uint("V_F(W_F) after  (plus this call's ftOut)            ", navUAfter);

        int256 measuredDelta = int256(navAfter) - int256(navBefore);
        int256 predictedDelta = int256(EXPAND_IN) - (int256(navUAfter) - int256(navUBefore));
        assertApproxEqAbs(
            measuredDelta, predictedDelta, 2, "navL rises by exactly the dollars in less the rise in NAV_U (Prop 8)"
        );
    }
}
