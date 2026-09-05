// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {HookMiner} from "v4-periphery/test/shared/HookMiner.sol";

/// @notice `MetaVifi.expansion`, canon's P1 entry (task 2; `core-maths.md:294-299`) -- the
/// composed mint-and-swap route `Mint.t.sol` kept saying did not exist yet. Delivers the
/// user everything canon's expansion produces: the mint leg's fiat plus the forward-swap
/// proceeds of the mint leg's redemption tokens, in one call.
/// @dev The fixture is `Router.t.sol`'s: a REAL `ViFiRouter` bound where `Mint.t.sol` uses
/// `makeAddr("router")`, since `expansion` calls into it synchronously (D5, D27a). Every test
/// below drives `expansion` the way the real router will -- funded and approved as
/// `address(router)`, via `_expansion`.
contract ExpansionTest is ForkFixture {
    MetaVifi internal meta;
    ViFiFactory internal factory;
    SSAMMHook internal hook;
    ViFiRouter internal router;
    address internal rateSource;

    // Mirrors Mint.t.sol / Router.t.sol's genesis sizing exactly -- the fixture that
    // proved this currency's registration, mint and swap paths, reused rather than
    // re-derived.
    uint256 internal constant GENESIS_FLOAT = 100_000e6;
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
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED));
        meta = new MetaVifi(Addresses.USDC, Addresses.POOL_MANAGER, Addresses.POSITION_MANAGER);
        router = new ViFiRouter(Addresses.POOL_MANAGER, address(meta));
        meta.setFloatStrategy(lp);
        meta.setRouter(address(router));
        hook = _deployHook();
        factory = new ViFiFactory(meta, hook);
        meta.setFactory(address(factory));
        hook.setFactory(address(factory));
    }

    /// @dev The hook's permissions are the bottom 14 bits of its address, so it can only be
    /// deployed at a mined CREATE2 salt (D28) -- `Mint.t.sol`'s own routine.
    function _deployHook() internal returns (SSAMMHook fresh) {
        bytes memory args = abi.encode(Addresses.POOL_MANAGER, address(this));
        (address mined, bytes32 salt) = HookMiner.find(address(this), _flags(), type(SSAMMHook).creationCode, args);
        fresh = new SSAMMHook{salt: salt}(IPoolManager(Addresses.POOL_MANAGER), address(this));
        assertEq(address(fresh), mined, "the hook deployed at the mined salt");
    }

    function _flags() internal pure returns (uint160) {
        return uint160(Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG);
    }

    /// @dev Fills the float through the bound strategy, the only route into aU.
    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _createNgn() internal returns (bytes32) {
        _fillFloat(GENESIS_FLOAT);
        return factory.createCurrency(
            ViFiFactory.CurrencyParams({
                name: "ViFi vNGN",
                symbol: "vNGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: PROVISION,
                premium: PREMIUM,
                buffer: BUFFER,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev Drives `expansion` as the bound router would -- funded and approved as
    /// `address(router)`, the only address `onlyRouter` accepts, mirroring
    /// `RouterTest._mintOntoCore` / `MintTest._mint` exactly.
    function _expansion(bytes32 id, uint256 usdcIn, address to) internal returns (uint256 ftOut) {
        fundUSDC(address(router), usdcIn);
        vm.startPrank(address(router));
        IERC20(Addresses.USDC).approve(address(meta), usdcIn);
        ftOut = meta.expansion(id, usdcIn, to);
        vm.stopPrank();
    }

    /// @dev The mint leg alone, `Delta_F = usdcIn * O_R`, computed independently of
    /// `MetaVifi` -- `MintTest`'s own derivation of the value `_mint` produces before any
    /// swap runs.
    function _deltaF(bytes32 id, uint256 usdcIn) internal view returns (uint256) {
        return Math.mulDiv(usdcIn * 1e12, meta.oR(id), 1e18);
    }

    /// @notice The user receives everything `expansion` produced, and it is strictly more
    /// than the mint leg alone -- the assertion that proves the swap leg actually ran
    /// rather than `expansion` degenerating into a bare mint plus a transfer.
    /// @dev Production change this catches: deleting the `swapRForF` call (or having
    /// `expansion` pay only `mintedF`) collapses `ftOut` to `Delta_F`, failing the `assertGt`.
    function test_expansion_paysBothLegs() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        MetaVifi.Currency memory c = meta.currency(id);
        uint256 deltaF = _deltaF(id, EXPAND_IN);

        uint256 ftOut = _expansion(id, EXPAND_IN, user);

        assertEq(c.ft.balanceOf(user), ftOut, "the user's FT balance equals the returned ftOut");
        assertGt(ftOut, deltaF, "ftOut exceeds the mint leg alone -- the swap leg ran");
    }

    /// @notice Canon's own supply line for P1 (`core-maths.md:299`) mints `Delta_R` and
    /// `Delta_F` and nothing else -- the swap leg moves value, it does not park any.
    /// `_mint` credits both books and the swap-and-payout below debits them by exactly the
    /// same amounts, so a completed expansion is parked-book-neutral.
    /// @dev Production change this catches: crediting `zF` with `Delta^swap_F` and never
    /// debiting it on payout (the S_F-inflation bug canon's own trap warning names) leaves
    /// `zF` strictly higher than before, failing the equality.
    function test_expansion_leavesTheParkedBooksUnchanged() public {
        bytes32 id = _createNgn();
        MetaVifi.Currency memory before = meta.currency(id);

        _expansion(id, EXPAND_IN, makeAddr("user"));

        MetaVifi.Currency memory c = meta.currency(id);
        assertEq(c.zR, before.zR, "Z_R ends exactly where it started");
        assertEq(c.zF, before.zF, "Z_F ends exactly where it started");
    }

    /// @notice The R-location invariant, `S_R = X_R + Z_R` (`core-maths.md:150`), asserted
    /// over REAL balances rather than ledgers -- Proposition 9's partition-completeness
    /// (`:673`) rests on it, and `expansion` is the first operation that moves R between its
    /// two locations (ledger ruling D1). The third clause is D5's promise that the router
    /// holds nothing at rest.
    /// @dev Clause 1 (`totalSupply == pooled + zR`) is a BACKSTOP, not an independent
    /// check: with the production P step in place (`RLocationInvariantViolated`), any
    /// call that would fail this clause has already reverted inside `expansion` itself, so
    /// by the time this line runs it can only be reached in a state where it was always
    /// going to pass. It earns its place as insurance against someone deleting or
    /// weakening that P step, not as a live discriminator today. Clauses 2 and 3 are
    /// what keep this test worth running: `balanceOf(meta) == zR` and
    /// `balanceOf(router) == 0` (D5) are not restatements of anything `expansion` itself
    /// asserts.
    function test_expansion_holdsTheRLocationInvariant() public {
        bytes32 id = _createNgn();

        _expansion(id, EXPAND_IN, makeAddr("user"));

        MetaVifi.Currency memory c = meta.currency(id);
        uint256 pooled = c.rt.balanceOf(Addresses.POOL_MANAGER);
        assertEq(c.rt.totalSupply(), pooled + c.zR, "S_R = X_R + Z_R over real balances");
        assertEq(c.rt.balanceOf(address(meta)), c.zR, "the core holds exactly Z_R");
        assertEq(c.rt.balanceOf(address(router)), 0, "the router holds no R at rest (D5)");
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

        MetaVifi.Currency memory c = meta.currency(id);
        assertEq(c.rt.balanceOf(user), 0, "R is never user-held (core-maths.md:87)");
    }

    /// @notice Proposition 8 (`core-maths.md:667`), `E_U = NAV_LP + B_U + NAV_U`, holds
    /// identically at every state; `expansion` raises escrow (`E_U`, via `_mint`'s `sU`) by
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
    /// two entirely separate identities (this one off `navL()`+`_mint`'s escrow line, the
    /// other off `ft` balances and `dMark`) landed on the SAME number to the raw unit --
    /// see task-2-report.md's Decisions section.
    /// @dev PRODUCTION CHANGE THIS CATCHES, proven by mutation rather than argued (see
    /// task-2-report.md's Fix round 1): value entering or leaving the L-book that is NOT
    /// the user's liability -- concretely, `aU` credited alongside `sU` inside `expansion`,
    /// or inside the shared `_mint` (the exact double-count `_mint`'s own docblock warns
    /// against). Both mutations moved ONLY this assertion; the other five tests in this
    /// file stayed green.
    /// @dev WHAT IT DOES NOT CATCH, each verified by a surviving mutation rather than
    /// assumed:
    /// (1) An `sU` mis-booking. This assertion never reads `c.sU` -- `EXPAND_IN` on the
    /// right-hand side is the test's own literal, not a readback of storage -- so halving
    /// `_mint`'s `c.sU += usdcIn` leaves every test in this file, including this one,
    /// green. That class is caught in `Mint.t.sol` instead
    /// (`test_mint_booksTheDollarsAsEscrowNotFloat`), via the same shared `_mint`.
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
        MetaVifi.Currency memory before = meta.currency(id);
        uint256 wFBefore = before.ft.totalSupply() - before.ft.balanceOf(Addresses.POOL_MANAGER) - before.zF;
        uint256 navUBefore = Math.mulDiv(wFBefore, 1e18, meta.dMark(id)) / 1e12;
        uint256 navBefore = meta.navL();

        _expansion(id, EXPAND_IN, makeAddr("user"));

        MetaVifi.Currency memory c = meta.currency(id);
        uint256 wFAfter = c.ft.totalSupply() - c.ft.balanceOf(Addresses.POOL_MANAGER) - c.zF;
        uint256 navUAfter = Math.mulDiv(wFAfter, 1e18, meta.dMark(id)) / 1e12;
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

    /// @notice `onlyRouter` refuses a caller that is not the bound router, by the named
    /// selector -- this is now the only coverage of that case for the mint leg: the
    /// milestone-1/2 `test_split_revertsIfNotRouter` this used to mirror tested `split`
    /// itself, which M2d task 6 deleted; `Mint.t.sol`'s harness deliberately does not
    /// replicate the gate (it exists to reach `_mint`'s bare value math), so this is where
    /// the property lives now.
    function test_expansion_refusesANonRouterCaller() public {
        bytes32 id = _createNgn();
        fundUSDC(lp, EXPAND_IN);
        vm.startPrank(lp); // the float strategy, and not the router
        IERC20(Addresses.USDC).approve(address(meta), EXPAND_IN);
        vm.expectRevert(MetaVifi.NotRouter.selector);
        meta.expansion(id, EXPAND_IN, lp);
        vm.stopPrank();
    }
}
