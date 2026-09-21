// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {ERC4626Adapter} from "src/ERC4626Adapter.sol";
import {SsammMath} from "src/SsammMath.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {HookMiner} from "v4-periphery/test/shared/HookMiner.sol";

/// @notice `ViFiRouter.usdcToFiat`/`fiatToUsdc`, the whole USDC <-> fiat round trip
/// -- the protocol's only PERMISSIONLESS entry points. `usdcToFiat` composes `MetaVifi.expansion`
/// with a forward ssAMM hop; `fiatToUsdc` the mirror, an ssAMM hop into
/// `MetaVifi.contraction`.
/// @dev The fixture is `Contraction.t.sol`'s, extended one step further: a route needs the ssAMM
/// actually priceable, which none of `Router.t.sol`/`Expansion.t.sol`/`Contraction.t.sol` ever seed
/// (their vpAMM-only tests do not need it). `_seed` runs the Issuer's real `seedCurrencyStableLeg`
/// (`Factory.t.sol`'s own pattern) so every currency this file registers opens its ssAMM with
/// the genesis `W_F` paired against `rwaFiat`.
/// @dev `ROUTE_IN` is deliberately far under `EXPAND_IN` (the vpAMM-only fixtures' 10,000
/// USDC): the genesis ssAMM seed here is worth only the Issuer's 10% leg
/// (`GenesisMath.Genesis.wF`, ~251,939,534 NGN paired 1:1 against ~251,939,534 cNGN -- roughly
/// $189,000 a side at the genesis rate, measured off `hook.reserves`), and `usdcToFiat` sells
/// the WHOLE of `expansion`'s output into it in one exact-input trade. Measured on this fixture
/// by bisection: 7,519,531 USDC still prices, 7,539,062 does not --
/// `test_usdcToFiat_letsAnUnpriceableLegBubble` is deliberately sized past that line;
/// `ROUTE_IN` is sized four orders of magnitude under it.
/// @dev THE CEILING IS THE SEED'S, NOT THE CURVE'S. At `PROVISION = 100_000e6` the seed was
/// ~13,996,640 a side and the same bisection sat near 100,000 USDC; an 18x provision bought
/// ~75x ceiling. `SSAMM_A` shifts this line but does not set it -- raising A from 100 to 1_000
/// improved execution near balance (+3.33% on a 10,000 USDC trade) while LOWERING the ceiling,
/// because amplification flattens the curve near parity and steepens it away from parity.
contract RouteTest is ForkFixture {
    MetaVifi internal meta;
    ERC4626Adapter internal adapter;
    ViFiFactory internal factory;
    SSAMMHook internal hook;
    ViFiRouter internal router;
    address internal rateSource;

    // Mirrors Expansion.t.sol / Contraction.t.sol's genesis sizing exactly -- the fixture that
    // proved this currency's registration, mint and swap paths, reused rather than re-derived.
    /// @dev ABOVE `PROVISION` BY THE BUFFER FLOOR, which is what makes this genesis fundable at
    /// all. `MetaVifi.deployableFloat()` holds back `navL() / 100` (canon's OQ-4 hardcoded
    /// minimum, `mechanism-mechanics/vault.md` Layer 2), and before any currency exists `navL()`
    /// IS this float -- so a float seeded at exactly the provision refuses its own genesis.
    /// `p + p / 99` is the smallest seed whose deployable slice is exactly `p`.
    uint256 internal constant GENESIS_FLOAT = PROVISION + PROVISION / 99;
    uint256 internal constant PROVISION = 1_800_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 1_000;

    // The venue plausibility ceiling, matching `Contraction.t.sol` so the two suites agree.
    uint256 internal constant MAX_GAIN_BPS = 2_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    // Sized against the genesis-only ssAMM seed this fixture opens with -- see the file
    // docblock's measurement. Comfortably below the point where the ssAMM leg stops pricing.
    uint256 internal constant ROUTE_IN = 500e6;

    // Past the point the same seed stops pricing (measured: 200,000 succeeds, 500,000 does
    // not) -- what `test_usdcToFiat_letsAnUnpriceableLegBubble` drives.
    uint256 internal constant UNPRICEABLE_IN = 20_000_000e6;

    function setUp() public override {
        super.setUp();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED, ORACLE_MAX_AGE));
        meta = _deployGovernedCore(RR_MAX);
        router = new ViFiRouter(Addresses.POOL_MANAGER, address(meta));
        meta.setVault(lp);
        meta.setRouter(address(router));
        factory = new ViFiFactory(meta, MAX_GAMMA);
        meta.setFactory(address(factory));
        adapter = new ERC4626Adapter(address(meta), Addresses.USDC, MAX_GAIN_BPS, Addresses.MORPHO_PRIME_USDC);
        meta.setAdapter(address(adapter));
    }

    /// @dev The hook's permissions are the bottom 14 bits of its address, so it can only be
    /// deployed at a mined CREATE2 salt -- `Contraction.t.sol`'s own routine.
    /// @dev Fills the float through the bound strategy, the only route into aU.
    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    /// @dev Registers NGN AND seeds its ssAMM -- unlike the vpAMM-only fixtures this one is
    /// based on, every test here drives a real ssAMM hop, so a currency with an unpriceable
    /// (empty) ssAMM is not a fixture any test below could use.
    /// @dev One mined hook per currency: `BaseCustomCurve` binds a single `PoolKey`, so a
    /// second currency cannot reuse the first's. `hook` keeps the most recent.
    function _createNgn() internal returns (bytes32 id) {
        return _createNgnWith(GENESIS_FLOAT, PROVISION);
    }

    /// @dev Sized variant. `test_fiatToUsdc_paysByLiquidatingTheVenue` needs a currency small
    /// enough that Sky's PSM3 can absorb the whole float -- it holds 967,666 sUSDS at the pinned
    /// block, roughly 1.07M USDC of capacity, against this suite's 1.8M default.
    function _createNgnWith(uint256 float, uint256 provision) internal returns (bytes32 id) {
        _fillFloat(float);
        hook = _deployHookFor(SSAMM_A);
        id = factory.createCurrency(
            ViFiFactory.CurrencyParams({
                code: "NGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: provision,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                thetaMin: THETA_MIN,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
        _seed(id);
    }

    /// @dev The Issuer's genesis Guarantor leg, `Factory.t.sol`'s own
    /// `test_seedCurrencyStableLeg_givesTheIssuerGenesisGuarantorShares` pattern: fund the Issuer's
    /// counter leg, approve the factory for both, call `seedCurrencyStableLeg`.
    function _seed(bytes32 id) internal {
        MetaVifi.Currency memory c = meta.currency(id);
        uint256 wF = c.ft.balanceOf(issuer);
        fundCNGN(issuer, wF / 1e12);
        vm.startPrank(issuer);
        c.ft.approve(address(factory), wF);
        IERC20(Addresses.CNGN).approve(address(factory), wF / 1e12);
        factory.seedCurrencyStableLeg(id);
        vm.stopPrank();
    }

    /// @dev Drives `usdcToFiat` exactly as an end user would -- funded and approved as the
    /// CALLER, never as the router, unlike every vpAMM-only fixture's `_expansion`. This IS the
    /// permissionless door; there is no privileged setup step to mirror.
    /// @notice THE EXIT FUNDED BY LIQUIDATING THE AYC, driven through the PUBLIC ROUTE rather
    /// than through custody directly. `Contraction.t.sol` already proves
    /// `contraction -> _fund -> adapter.withdrawExact`; what this adds is that the composed
    /// `fiatToUsdc` reaches it unchanged, which was previously assumed rather than shown -- this
    /// suite bound no adapter at all until now.
    /// @dev NO PRODUCTION CODE WAS NEEDED FOR THIS. `poolManager.unlock` is called at exactly one
    /// site (`ViFiRouter._swap`), so every swap opens and closes its own lock: the ssAMM hop
    /// settles, then `contraction`'s vpAMM hop settles, and only then does `_fund` run -- with no
    /// lock open, exactly as in the custody-level test. The route adds a hop, a call frame and an
    /// FT approval, none of which touch `_fund`.
    /// @dev THE DEPLOYMENT IS SIZED OFF THE LIVE IDLE BALANCE, NOT A LITERAL. Every expansion
    /// above books its USDC into the core as `sU` escrow, so a fixed figure would leave idle
    /// dollars behind, `_fund` would early-return at `if (idle >= amount)`, and this test would
    /// pass while exercising nothing. That exact defect has shipped in this repo before; the
    /// `_idle() == 0` assertion below is what makes the venue the only place the money can
    /// come from.
    function test_fiatToUsdc_paysByLiquidatingTheVenue() public {
        // Sized for two independent limits. PSM3 holds 967,666 sUSDS at the pinned block --
        // roughly 1.07M USDC of capacity -- so this suite's 1.8M default could never be deployed
        // in full, and the venue could never become the only source of the payment. And the float
        // must exceed the provision: `registerCurrency` draws `X_R` and moves the buffer to `hU`,
        // so at `float == provision` the post-genesis `aU` is exactly zero and the venue's
        // rounding has nothing to be charged against -- `FrictionExceedsFloat(2, 0)`.
        bytes32 id = _createNgnWith(250_000e6, 200_000e6);
        address holder = makeAddr("holder");
        address to = makeAddr("payee");

        uint256 fiatIn = _usdcToFiat(id, holder, ROUTE_IN, 0, holder);

        meta.deployIdle(_idle());
        assertEq(_idle(), 0, "every idle dollar is in sUSDS before the exit is asked for");
        uint256 venueBefore = meta.aycValue();
        assertGt(venueBefore, 0, "the venue really holds the float");

        uint256 usdcOut = _fiatToUsdc(id, holder, fiatIn, 0, to);

        assertGt(usdcOut, 0, "the route produced a real payment");
        assertEq(IERC20(Addresses.USDC).balanceOf(to), usdcOut, "and it reached the recipient");
        assertLt(meta.aycValue(), venueBefore, "the venue position was drawn down to pay it");
    }

    /// @dev The core's idle USDC -- what `_fund` measures before reaching for the venue.
    function _idle() internal view returns (uint256) {
        return IERC20(Addresses.USDC).balanceOf(address(meta));
    }

    function _usdcToFiat(bytes32 id, address caller, uint256 usdcIn, uint256 minFiatOut, address to)
        internal
        returns (uint256 fiatOut)
    {
        fundUSDC(caller, usdcIn);
        vm.startPrank(caller);
        IERC20(Addresses.USDC).approve(address(router), usdcIn);
        fiatOut = router.usdcToFiat(id, usdcIn, minFiatOut, to);
        vm.stopPrank();
    }

    /// @dev The mirror of `_usdcToFiat` for the exit leg -- funds the caller with `rwaFiat`
    /// rather than USDC.
    function _fiatToUsdc(bytes32 id, address caller, uint256 fiatIn, uint256 minUsdcOut, address to)
        internal
        returns (uint256 usdcOut)
    {
        fundCNGN(caller, fiatIn);
        vm.startPrank(caller);
        IERC20(Addresses.CNGN).approve(address(router), fiatIn);
        usdcOut = router.fiatToUsdc(id, fiatIn, minUsdcOut, to);
        vm.stopPrank();
    }

    /// @notice The recipient's `rwaFiat` balance rises by exactly the returned `fiatOut`, and
    /// `fiatOut > 0` -- the route actually delivered something, to the address it was told to.
    /// @dev Production change this catches: paying `address(this)` instead of `to` at the end
    /// of `usdcToFiat` (proven by mutation, Step 5) leaves the recipient's balance at zero
    /// while `fiatOut` stays nonzero.
    function test_usdcToFiat_deliversFiatToTheRecipient() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        MetaVifi.Currency memory c = meta.currency(id);

        uint256 fiatOut = _usdcToFiat(id, user, ROUTE_IN, 0, user);

        assertGt(fiatOut, 0, "the route actually delivered fiat, not a zero-value no-op");
        assertEq(IERC20(c.rwaFiat).balanceOf(user), fiatOut, "the recipient's fiat balance equals the returned fiatOut");
    }

    /// @notice The mirror: the recipient's USDC balance rises by exactly the returned
    /// `usdcOut`, and `usdcOut > 0`.
    /// @dev A holder needs fiat to exit with, and the only way this file produces fiat is
    /// `usdcToFiat` itself -- so this test's setup is the round trip's first leg, run for a
    /// DIFFERENT user than the one exiting, which is also what proves `fiatToUsdc` is
    /// permissionless: `holder` earns the fiat, `user` (never having touched `usdcToFiat`)
    /// is the one who calls `fiatToUsdc` and receives the USDC.
    /// @dev Production change this catches: passing `address(this)` instead of `to` into
    /// `MetaVifi.contraction` leaves the recipient's USDC balance at zero -- `contraction` pays
    /// `to` directly, so a wrong argument here is invisible to any assertion that only reads
    /// `usdcOut`'s return value.
    function test_fiatToUsdc_deliversUsdcToTheRecipient() public {
        bytes32 id = _createNgn();
        address holder = makeAddr("holder");
        address user = makeAddr("user");
        uint256 fiatIn = _usdcToFiat(id, holder, ROUTE_IN, 0, holder);

        vm.prank(holder);
        IERC20(Addresses.CNGN).transfer(user, fiatIn);

        vm.startPrank(user);
        IERC20(Addresses.CNGN).approve(address(router), fiatIn);
        uint256 usdcOut = router.fiatToUsdc(id, fiatIn, 0, user);
        vm.stopPrank();

        assertGt(usdcOut, 0, "the route actually delivered USDC, not a zero-value no-op");
        assertEq(
            IERC20(Addresses.USDC).balanceOf(user), usdcOut, "the recipient's USDC balance equals the returned usdcOut"
        );
    }

    /// @notice THE HEADLINE TEST. USDC in, then the whole fiat balance straight back out: the
    /// user ends with LESS USDC than they started with, and the shortfall is the two pools'
    /// curves, not a leak.
    /// @dev `usdcOut < routeIn` is asserted BEFORE the subtraction below computes `loss`, by
    /// design (per the brief): a route that returned MORE than it took is free money and this
    /// assertion is what makes that fail loudly, with a named message, rather than as an
    /// unsigned-underflow panic on the next line.
    /// @dev THE BOUND IS MEASURED, NOT DERIVED. Both pools carry zero fee in this fixture
    /// (`VPAMM_FEE`/`SSAMM_FEE = 0`), so the whole of `loss` is fixed-point rounding plus the
    /// curvature of a `ROUTE_IN`-sized trade against reserves worth roughly $189,000 on each
    /// side of the ssAMM (378x `ROUTE_IN`) and a vpAMM that scales with `PROVISION` alongside
    /// it -- both very deep relative to this trade. Measured on this fixture: exactly 1 raw USDC unit
    /// (1e-6 USD) of loss on 500 USDC round-tripped, a fraction of 2e-9. The bound below is
    /// 1000x that measured value (0.001 USDC) -- enough margin to survive a change in genesis
    /// sizing without being wide enough to hide a real leak, which -- since `Z_F` silently
    /// absorbs a wrong burn -- would plausibly cost a meaningful fraction of
    /// the principal, not a few thousand raw units.
    /// @dev MEASURES THE USDC LEG ONLY, not the user's whole position. `contraction` also
    /// refunds `Delta^ref_F` (`MetaVifi.sol:1191`) straight to `to` -- measured on this
    /// fixture: 15,510 wei of NGN (~1e-14 USD), economically nil, but real value this
    /// assertion does not count. The test's conclusion ("the user ends with LESS") still
    /// holds regardless, since 15,510 wei of FT is not going to reverse a 1-raw-unit USDC
    /// shortfall, but the claim is over one asset, not the whole round trip.
    function test_roundTrip_returnsLessThanItTook() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        MetaVifi.Currency memory c = meta.currency(id);

        uint256 fiatOut = _usdcToFiat(id, user, ROUTE_IN, 0, user);

        vm.startPrank(user);
        IERC20(c.rwaFiat).approve(address(router), fiatOut);
        uint256 usdcOut = router.fiatToUsdc(id, fiatOut, 0, user);
        vm.stopPrank();

        assertLt(usdcOut, ROUTE_IN, "a round trip must return less than it took -- MORE would be free money");
        uint256 loss = ROUTE_IN - usdcOut;
        assertGt(loss, 0, "the round trip loses something");
        assertLt(loss, 1000, "and loses less than 0.001 USDC -- 1000x the measured 1-unit loss on this fixture");
    }

    /// @notice THE PROPERTY `test_roundTrip_returnsLessThanItTook` DOES NOT ASSERT: that the
    /// user's 1-raw-unit loss came out of the USER's own position (the two pools' curves),
    /// never out of the PROTOCOL's. `navL()` -- the float, plus every currency's vpAMM
    /// position and both parked books (`MetaVifi.sol:2836-2837`) -- is unchanged after a full
    /// round trip, and stays unchanged over 10 consecutive ones, so a per-trip subsidy too
    /// small to see once would still accumulate to something an `assertEq` catches.
    /// @dev MEASURED, both ends: `navL()` dips mid-route (after `usdcToFiat`, before
    /// `fiatToUsdc`) by ~9,625,268 -- NOT a leak, `navL()` deliberately excludes circulating
    /// FT as a liability (`MetaVifi.sol:2881-2884`), so between the two legs the protocol has
    /// booked the user's USDC but written off the FT it handed out; `fiatToUsdc` reverses it
    /// to the raw unit. Ten round trips move `navL()` by exactly the over-collateralization
    /// the exits left behind and by nothing else, at every single one, not a small constant
    /// and not a drift that only shows up cumulatively.
    /// @dev IT WAS A FLAT `assertEq` UNTIL `C_U` ENTERED `navL()`, AND THE IDENTITY IS THE
    /// STRONGER FORM RATHER THAN A LOOSENED ONE. `contraction` floors the dollar leg
    /// (`usdcOut = optR / 1e12`) while burning the full WAD `optR`, so `C_U = S_U - S_R`
    /// (`core-maths.md:72`) rises by under one raw unit per exit -- real over-collateral the
    /// protocol keeps, which `navL()` simply did not count before the purse had a term. A
    /// tolerance of one unit would have been the loose repair and would have swallowed the
    /// `Z_F` mutation below; equating the `navL()` move to the `C_U` move is exact, and a
    /// `Z_F` error moves the first without moving the second.
    /// @dev NOT MUTATABLE AT THE ROUTER LEVEL — measured, not assumed. A router-level bug
    /// that shortchanges what one route hands to `expansion`/`contraction` strands the difference
    /// ON THE ROUTER instead (caught by `holdNothingAtRest`, not this test): measured by
    /// approving/calling `contraction` on `ftIn - 1000` rather than the full `ftIn`, which
    /// strands 1000 wei of FT on the router and moves `navL()` by exactly zero, because
    /// `navL()` only reflects what MetaVifi's OWN gated functions are actually TOLD and
    /// actually PAID, which this contract always keeps in lockstep — it cannot see a router
    /// that quietly keeps some of what it collected. This test's job is guarding the
    /// INVARIANT ITSELF: that `expansion`'s mint-and-swap and `contraction`'s buy-and-burn stay
    /// `navL`-neutral as a composed pair, against a future change to the marking convention
    /// or to either function's own internal accounting — exactly where a real subsidy could
    /// enter, and exactly what `Expansion.t.sol`/`Contraction.t.sol`'s own `navL`-based tests
    /// already watch on each half individually.
    /// @dev PROVEN WITH TEETH AT THAT LEVEL, temporarily, restored byte-identically after —
    /// `git diff --stat src/MetaVifi.sol` reports nothing, confirming it is untouched in the
    /// committed diff. Changing `expansion`'s `c.zF -= ftOut` to `c.zF -= (ftOut - 1e13)`
    /// — 1e13 wei left unbacked in `Z_F`, the "`Z_F` silently
    /// absorbs it" failure mode — fails this test on the very first trip, by moving `navL()`
    /// a unit that `C_U` did not move. (The line number and the 90,000,000,000/89,999,999,999
    /// figures are the measurement as taken before the purse joined `navL()`; the mutation
    /// still fails, now against the identity rather than against a flat equality.) THE SAME CHANGE AT ONE WEI DOES NOT FAIL
    /// IT — also measured — because `navL()` itself floors WAD marks to 6dp
    /// (`Math.mulDiv(..., 1e18, d) / USDC_TO_WAD`, `MetaVifi.sol:2918`) before comparing, so
    /// an error under roughly `1e12` wei of `Z_F` is invisible to `navL()` by construction,
    /// not by a gap in this test. That floor is `navL()`'s own granularity, present on every
    /// mark it takes, not something specific to the round trip.
    function test_roundTrip_doesNotDrainTheProtocol() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        MetaVifi.Currency memory c = meta.currency(id);
        uint256 navBefore = meta.navL();
        uint256 purseBefore = _cU(meta, id);

        uint256 rounds = 10;
        for (uint256 i = 0; i < rounds; i++) {
            uint256 fiatOut = _usdcToFiat(id, user, ROUTE_IN, 0, user);

            vm.startPrank(user);
            IERC20(c.rwaFiat).approve(address(router), fiatOut);
            router.fiatToUsdc(id, fiatOut, 0, user);
            vm.stopPrank();

            assertGe(meta.navL(), navBefore, "a round trip never drains the protocol");
            assertEq(
                meta.navL() - navBefore,
                _cU(meta, id) - purseBefore,
                "and moves navL by exactly the over-collateralization the exit's floored dollar leg left behind"
            );
        }
    }

    /// @notice Setting `minFiatOut` one unit above the achievable result refuses the whole
    /// route by the named selector, with the achieved amount and the bound both pinned.
    /// @dev The achievable amount is discovered by executing the route once against a
    /// snapshot and reverting the state, then replaying it for real against a bound pinned to
    /// that result -- `Router.t.sol`'s own `test_swapFForRExactOut_refusesAboveMaxFIn`
    /// pattern, so the assertion is the pool's own number, not one hardcoded here.
    /// @dev Production change this catches: deleting the `fiatOut < minFiatOut` check (proven
    /// by mutation, Step 5) -- the call would succeed and return `achieved` instead of
    /// reverting.
    function test_usdcToFiat_refusesBelowMinimum() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        fundUSDC(user, ROUTE_IN);
        vm.prank(user);
        IERC20(Addresses.USDC).approve(address(router), ROUTE_IN);

        uint256 snapshot = vm.snapshotState();
        vm.prank(user);
        uint256 achieved = router.usdcToFiat(id, ROUTE_IN, 0, user);
        vm.revertToState(snapshot);

        uint256 tooHigh = achieved + 1;
        vm.prank(user);
        vm.expectRevert(abi.encodeWithSelector(ViFiRouter.SlippageExceeded.selector, achieved, tooHigh));
        router.usdcToFiat(id, ROUTE_IN, tooHigh, user);
    }

    /// @notice The mirror on the exit leg.
    /// @dev Production change this catches: deleting the `usdcOut < minUsdcOut` check in
    /// `fiatToUsdc` -- the call would succeed and return `achieved` instead of reverting.
    function test_fiatToUsdc_refusesBelowMinimum() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        uint256 fiatIn = _usdcToFiat(id, user, ROUTE_IN, 0, user);
        vm.prank(user);
        IERC20(Addresses.CNGN).approve(address(router), fiatIn);

        uint256 snapshot = vm.snapshotState();
        vm.prank(user);
        uint256 achieved = router.fiatToUsdc(id, fiatIn, 0, user);
        vm.revertToState(snapshot);

        uint256 tooHigh = achieved + 1;
        vm.prank(user);
        vm.expectRevert(abi.encodeWithSelector(ViFiRouter.SlippageExceeded.selector, achieved, tooHigh));
        router.fiatToUsdc(id, fiatIn, tooHigh, user);
    }

    /// @notice FRE-PI's R step: a zero `usdcIn` is refused by name rather than left to
    /// whatever `expansion`'s own internal vpAMM swap would have said about it.
    /// @dev Production change this catches: deleting the `usdcIn == 0` check surfaces v4's
    /// generic `SwapAmountCannotBeZero` instead (measured, guard removed) -- deep inside
    /// `expansion`'s own vpAMM leg, after this function's pull-and-approve has already run.
    function test_usdcToFiat_refusesZeroAmountIn() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        vm.expectRevert(ViFiRouter.ZeroAmountIn.selector);
        vm.prank(user);
        router.usdcToFiat(id, 0, 0, user);
    }

    /// @notice FRE-PI's R step: a zero recipient is refused by name up front rather than
    /// surfacing as `rwaFiat`'s own zero-address revert on the final transfer.
    /// @dev Production change this catches: deleting the `to == address(0)` check surfaces
    /// cNGN's own string revert instead (measured, guard removed) -- after the USDC pull,
    /// the mint and the ssAMM swap have already run.
    function test_usdcToFiat_refusesZeroRecipient() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        fundUSDC(user, ROUTE_IN);
        vm.prank(user);
        IERC20(Addresses.USDC).approve(address(router), ROUTE_IN);
        vm.expectRevert(ViFiRouter.ZeroRecipient.selector);
        vm.prank(user);
        router.usdcToFiat(id, ROUTE_IN, 0, address(0));
    }

    /// @notice The mirror on the exit leg.
    /// @dev Production change this catches: deleting the `fiatIn == 0` check surfaces v4's
    /// generic `SwapAmountCannotBeZero` instead (measured, guard removed), from this
    /// function's OWN ssAMM swap.
    function test_fiatToUsdc_refusesZeroAmountIn() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        vm.expectRevert(ViFiRouter.ZeroAmountIn.selector);
        vm.prank(user);
        router.fiatToUsdc(id, 0, 0, user);
    }

    /// @notice The mirror on the exit leg.
    /// @dev Production change this catches: deleting the `to == address(0)` check surfaces
    /// `contraction`'s own `ERC20InvalidReceiver` instead (measured, guard removed), after the
    /// fiat pull and the ssAMM swap have already run.
    function test_fiatToUsdc_refusesZeroRecipient() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        uint256 fiatIn = _usdcToFiat(id, user, ROUTE_IN, 0, user);
        vm.prank(user);
        IERC20(Addresses.CNGN).approve(address(router), fiatIn);
        vm.expectRevert(ViFiRouter.ZeroRecipient.selector);
        vm.prank(user);
        router.fiatToUsdc(id, fiatIn, 0, address(0));
    }

    /// @notice THE ROUTER HOLDS NOTHING AT REST, over the full route: after EACH direction, the
    /// router's balances of RT, FT, rwaFiat and USDC are all zero. This is the test that catches
    /// value stranded mid-route -- a wrong burn in `contraction` does NOT
    /// revert, the core's `Z_F` silently absorbs it, so a route that left a token behind on
    /// the router would pass every other test in this file and still be leaking value.
    function test_routes_holdNothingAtRest() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        MetaVifi.Currency memory c = meta.currency(id);

        uint256 fiatOut = _usdcToFiat(id, user, ROUTE_IN, 0, user);
        _assertRouterHoldsNothing(c);

        vm.startPrank(user);
        IERC20(c.rwaFiat).approve(address(router), fiatOut);
        router.fiatToUsdc(id, fiatOut, 0, user);
        vm.stopPrank();
        _assertRouterHoldsNothing(c);
    }

    function _assertRouterHoldsNothing(MetaVifi.Currency memory c) internal view {
        // RT never transits the router's balance on EITHER current route -- it moves only
        // core<->PoolManager, inside expansion/contraction's own gated vpAMM swaps, via
        // `_take(leg, metaVifi)`. This arm cannot fail against today's two routes; it is a guard
        // against a future one that does hand the router RT, kept live (checked by forcing a
        // stray unit onto the router in a throwaway probe -- it fires) rather than dropped.
        assertEq(c.rt.balanceOf(address(router)), 0, "no RT left behind");
        assertEq(c.ft.balanceOf(address(router)), 0, "no FT left behind");
        assertEq(IERC20(c.rwaFiat).balanceOf(address(router)), 0, "no rwaFiat left behind");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(router)), 0, "no USDC left behind");
    }

    /// @notice A trade the ssAMM cannot price reverts `DidNotConverge`, wrapped in v4's own
    /// `WrappedError`, and this route does NOT catch it into a generic failure -- the inner
    /// selector survives intact.
    /// @dev `UNPRICEABLE_IN` sizes `expansion`'s `ftOut` past what the genesis-only ssAMM seed
    /// can price in one exact-input trade -- measured on this fixture (file docblock): 7,519,531
    /// USDC still prices, 7,539,062 does not. It carries ~2.65x headroom over that boundary so a
    /// change in genesis sizing does not silently make this test vacuous. `SsammMath.DidNotConverge` (extreme skew) is the
    /// error that actually fires here, verified by decoding the real revert data on this
    /// fixture rather than assumed from the two the hook's own docblock names.
    /// @dev Production change this catches: wrapping the ssAMM `_swap` call in a try/catch
    /// that rethrows a generic router error -- this test pins the exact inner selector, so
    /// a swallowed or re-labelled revert fails the `vm.expectRevert` match rather than
    /// passing on "it reverted, some way or another."
    function test_usdcToFiat_letsAnUnpriceableLegBubble() public {
        bytes32 id = _createNgn();
        address user = makeAddr("user");
        fundUSDC(user, UNPRICEABLE_IN);
        vm.prank(user);
        IERC20(Addresses.USDC).approve(address(router), UNPRICEABLE_IN);

        vm.expectRevert(_wrapped(abi.encodeWithSelector(SsammMath.DidNotConverge.selector)));
        vm.prank(user);
        router.usdcToFiat(id, UNPRICEABLE_IN, 0, user);
    }

    /// @dev v4 re-throws a reverting hook wrapped in `WrappedError`, so the inner selector has
    /// to be named or an unrelated failure inside the PoolManager would satisfy the
    /// expectation just as well -- `SsammHook.t.sol`'s own helper, reused here rather than
    /// re-derived.
    function _wrapped(bytes memory inner) internal view returns (bytes memory) {
        return abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            address(hook),
            IHooks.beforeSwap.selector,
            inner,
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
    }
}
