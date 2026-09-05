// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {SsammMath} from "src/SsammMath.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "v4-core/src/libraries/CustomRevert.sol";
import {HookMiner} from "v4-periphery/test/shared/HookMiner.sol";

/// @notice `ViFiRouter.usdcToFiat`/`fiatToUsdc` (task 4b), the whole USDC <-> fiat round trip
/// -- the protocol's only PERMISSIONLESS entry points. `usdcToFiat` composes `MetaVifi.expand`
/// (task 2) with a forward ssAMM hop; `fiatToUsdc` the mirror, an ssAMM hop into
/// `MetaVifi.contract_` (task 3).
/// @dev The fixture is `Contract.t.sol`'s, extended one step further: a route needs the ssAMM
/// actually priceable, which none of `Router.t.sol`/`Expand.t.sol`/`Contract.t.sol` ever seed
/// (their vpAMM-only tests do not need it). `_seed` runs the Issuer's real `seedCurrency` leg
/// (`Factory.t.sol`'s own pattern) so every currency this file registers opens its ssAMM with
/// the genesis `W_F` paired against `rwaFiat`.
/// @dev `ROUTE_IN` is deliberately far under `EXPAND_IN` (the vpAMM-only fixtures' 10,000
/// USDC): the genesis ssAMM seed here is worth only the Issuer's 10% leg
/// (`GenesisMath.Genesis.wF`, ~13,996,640 vNGN paired 1:1 against ~13,996,640 cNGN, measured
/// against this fixture's own numbers), and `usdcToFiat` sells the WHOLE of `expand`'s output
/// into it in one exact-input trade. Measured on this fixture: 200,000 USDC still prices
/// (draining ~100% of the seeded fiat reserve), 500,000 does not --
/// `test_usdcToFiat_letsAnUnpriceableLegBubble` is deliberately sized past that line;
/// `ROUTE_IN` is sized two orders of magnitude under it.
contract RouteTest is ForkFixture {
    MetaVifi internal meta;
    ViFiFactory internal factory;
    SSAMMHook internal hook;
    ViFiRouter internal router;
    address internal rateSource;

    // Mirrors Expand.t.sol / Contract.t.sol's genesis sizing exactly -- the fixture that
    // proved this currency's registration, mint and swap paths, reused rather than re-derived.
    uint256 internal constant GENESIS_FLOAT = 100_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;
    uint256 internal constant PREMIUM = 66650670505745287797;
    uint256 internal constant SSAMM_A = 100;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    // Sized against the genesis-only ssAMM seed this fixture opens with -- see the file
    // docblock's measurement. Comfortably below the point where the ssAMM leg stops pricing.
    uint256 internal constant ROUTE_IN = 500e6;

    // Past the point the same seed stops pricing (measured: 200,000 succeeds, 500,000 does
    // not) -- what `test_usdcToFiat_letsAnUnpriceableLegBubble` drives.
    uint256 internal constant UNPRICEABLE_IN = 500_000e6;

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
    /// deployed at a mined CREATE2 salt (D28) -- `Contract.t.sol`'s own routine.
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

    /// @dev Registers vNGN AND seeds its ssAMM -- unlike the vpAMM-only fixtures this one is
    /// based on, every test here drives a real ssAMM hop, so a currency with an unpriceable
    /// (empty) ssAMM is not a fixture any test below could use.
    function _createNgn() internal returns (bytes32 id) {
        _fillFloat(GENESIS_FLOAT);
        id = factory.createCurrency(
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
        _seed(id);
    }

    /// @dev The Issuer's genesis Guarantor leg, `Factory.t.sol`'s own
    /// `test_seedCurrency_givesTheIssuerGenesisGuarantorShares` pattern: fund the Issuer's
    /// counter leg, approve the factory for both, call `seedCurrency`.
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

    /// @dev Drives `usdcToFiat` exactly as an end user would -- funded and approved as the
    /// CALLER, never as the router, unlike every vpAMM-only fixture's `_expand`. This IS the
    /// permissionless door; there is no privileged setup step to mirror.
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
    /// `MetaVifi.contract_` leaves the recipient's USDC balance at zero -- `contract_` pays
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
    /// curvature of a `ROUTE_IN`-sized trade against reserves worth roughly $10,500 on each
    /// side of the ssAMM (28x `ROUTE_IN`) and $50,000/$66,000,000-ish worth on the vpAMM --
    /// both deep relative to this trade. Measured on this fixture: exactly 1 raw USDC unit
    /// (1e-6 USD) of loss on 500 USDC round-tripped, a fraction of 2e-9. The bound below is
    /// 1000x that measured value (0.001 USDC) -- enough margin to survive a change in genesis
    /// sizing without being wide enough to hide a real leak, which (per the plan's own warning
    /// that `Z_F` silently absorbs a wrong burn) would plausibly cost a meaningful fraction of
    /// the principal, not a few thousand raw units.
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

    /// @notice D5's promise, extended to the full route: after EACH direction, the router's
    /// balances of RT, FT, rwaFiat and USDC are all zero. This is the test that catches value
    /// stranded mid-route -- the plan's own warning that a wrong burn in `contract_` does NOT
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
        assertEq(c.rt.balanceOf(address(router)), 0, "no RT left behind");
        assertEq(c.ft.balanceOf(address(router)), 0, "no FT left behind");
        assertEq(IERC20(c.rwaFiat).balanceOf(address(router)), 0, "no rwaFiat left behind");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(router)), 0, "no USDC left behind");
    }

    /// @notice A trade the ssAMM cannot price reverts `DidNotConverge`, wrapped in v4's own
    /// `WrappedError`, and this route does NOT catch it into a generic failure -- the inner
    /// selector survives intact. Per the plan's Step 4.
    /// @dev `UNPRICEABLE_IN` sizes `expand`'s `ftOut` past what the genesis-only ssAMM seed
    /// can price in one exact-input trade -- measured on this fixture (file docblock): 200,000
    /// USDC still prices, 500,000 does not. `SsammMath.DidNotConverge` (extreme skew) is the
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
