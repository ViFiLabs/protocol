// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MetaVifiHarness} from "./MetaVifiHarness.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {GenesisMath} from "src/GenesisMath.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {AggregatorV3Interface} from "@chainlink/v0.8/shared/interfaces/AggregatorV3Interface.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {HookMiner} from "v4-periphery/test/shared/HookMiner.sol";

/// @notice The VARQ mint leg (`MetaVifi._mint`) against a registered currency, driven
/// through `MetaVifiHarness.exposed_mint` rather than a public entry point -- `split`, the
/// milestone-1/2 function that used to expose it, is gone now that `expansion` supersedes it
/// (M2d task 6); the harness keeps the bare leg reachable so its parked-book marking
/// convention (D26b) still has a test, since `expansion` immediately swaps the minted R
/// forward and can never leave it parked. Milestone 1 drove this on the singleton `ft`/`rt`
/// and handed both legs to a caller-chosen address; it is now currency-scoped and mints into
/// the parked books, so nothing leaves the protocol (CM section 1, `core-maths.md:87`).
/// @dev The fixture grew a factory and a hook because the mint leg is no longer callable
/// without a registered currency. The `O_R` tests below therefore read `oR(id)` off the
/// entry's own rate source rather than the singleton `oR()`, which M2b Task 3 deleted -- same
/// `ChainlinkRateSource`, reached through the surface that survives.
contract MintTest is ForkFixture {
    MetaVifiHarness internal meta;
    ViFiFactory internal factory;
    SSAMMHook internal hook;
    address internal rateSource;

    /// @dev A dedicated actor, and deliberately NOT `lp`: `lp` is this fixture's float
    /// strategy, and one address wearing both hats would blur which balance a mint funded
    /// through this harness actually came from. It is also the address `setRouter` binds
    /// below, which `test_setRouter_*` and `test_expansion_revertsWhileTheRouterIsUnbound`
    /// exercise against -- `exposed_mint` itself is deliberately ungated (see
    /// `MetaVifiHarness`), so calling it is not what proves the router gate here.
    address internal router = makeAddr("router");

    // The float the LP funds, and the provision the currency is constructed with. Sized so
    // the WHOLE provision fits with room for the mints below -- and for the second currency,
    // which the two-currency sums construct alongside the first.
    // @dev DOUBLED FROM 100k WHEN THE AIRLOCK SPLIT LANDED. Genesis commits `Delta^gen_U`
    // now, `(1-zeta)` to escrow and `zeta` to the hub, where it used to commit the mint leg
    // alone and leave the buffer in `A_U`. Raised rather than the provisions being cut,
    // because the parked-book residues this suite pins against the tokens' own supplies are
    // properties of the construction and would move with it.
    uint256 internal constant GENESIS_FLOAT = 200_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant BUFFER = 0.5e18;

    // The dollars each mint sends in, USDC 6 dp.
    uint256 internal constant MINT_IN = 10_000e6;

    // A second currency, for the summation. Its provision is deliberately NOT `PROVISION`
    // and the dollars minted into it are deliberately not `MINT_IN`: with two equal terms a
    // sum is indistinguishable from twice the first one.
    uint256 internal constant PROVISION_2 = 30_000e6;
    uint256 internal constant MINT_IN_2 = 4_000e6;

    // I_R, the declared parallel premium, WAD -- 5% of O_R at the pinned block, derived
    // off-chain from the feed's RAW answer exactly as `Factory.t.sol` and `Genesis.t.sol`
    // derive it: NGN/USD latestRoundData().answer = 75018 at 8 dp, so
    // O_R = 1e26 / 75018 = 1333013410114905755951 and I_R = O_R / 20.
    uint256 internal constant PREMIUM = 66650670505745287797;

    // Registration-fixed per DESIGN-createCurrency.md D17.
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    function setUp() public override {
        super.setUp();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED));
        meta = new MetaVifiHarness(Addresses.USDC, Addresses.POOL_MANAGER, Addresses.POSITION_MANAGER, RR_MAX);
        // `lp` stands in for the Task-9 float strategy, as `Genesis.t.sol` binds it: the
        // provision is drawn out of the float, so the float has to be fillable.
        meta.setFloatStrategy(lp);
        meta.setRouter(router);
        factory = new ViFiFactory(meta);
        meta.setFactory(address(factory));
    }

    /// @dev The hook's permissions are the bottom 14 bits of its address, so it can only be
    /// deployed at a mined CREATE2 salt (D28) -- the same routine `Genesis.t.sol` uses.
    /// @dev A fresh, unbound core -- what the pointer guards below need, since setUp's bind
    /// is once-only. Mirrors `Float.t.sol`'s `_deployCore`.
    function _deployCore() internal returns (MetaVifi) {
        return new MetaVifi(Addresses.USDC, Addresses.POOL_MANAGER, Addresses.POSITION_MANAGER, RR_MAX);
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
        return _createCurrency("vNGN", PROVISION);
    }

    /// @dev Constructs one currency against an already-filled float, so a test that wants
    /// two of them does not refill between the pair.
    /// @dev One mined hook per currency: `BaseCustomCurve` binds a single `PoolKey`, so a
    /// second currency cannot reuse the first's. `hook` keeps the most recent.
    function _createCurrency(string memory symbol, uint256 provision) internal returns (bytes32) {
        hook = _deployHookFor(SSAMM_A);
        return factory.createCurrency(
            ViFiFactory.CurrencyParams({
                name: string.concat("ViFi ", symbol),
                symbol: symbol,
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: provision,
                premium: PREMIUM,
                buffer: BUFFER,
                gamma: GAMMA,
                alphaBps: ALPHA_BPS,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                ssammHook: address(hook),
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    /// @dev Drives the harness's `exposed_mint` -- funded and approved as `router`, though
    /// `exposed_mint` itself does not check the caller (see `MetaVifiHarness`): the identity
    /// only matters here because `_mint` pulls USDC from `msg.sender`.
    function _mint(bytes32 id, uint256 usdcIn) internal returns (uint256 ftOut, uint256 rtOut) {
        fundUSDC(router, usdcIn);
        vm.startPrank(router);
        IERC20(Addresses.USDC).approve(address(meta), usdcIn);
        (ftOut, rtOut) = meta.exposed_mint(id, usdcIn);
        vm.stopPrank();
    }

    /// @dev The general ledger-vs-holding cross-check: the core HOLDS AT LEAST what each
    /// parked book claims. Asserted on every path below that moves either book.
    /// @dev An inequality rather than `balanceOf == z`, and the direction is the point.
    /// Equality is a per-path accident -- true right after a mint, FALSE the moment anyone
    /// donates a token to the core, which is a thing anyone may do at any time and which
    /// `test_mint_parkedBooksAreLedgersNotBalances` deliberately does. So an equality
    /// cannot be asserted generally; this can. And it catches exactly the dangerous
    /// direction: a book claiming MORE than the core holds is a mark on tokens that are
    /// not there, which is over-marking, which inflates the vault's share price. A book
    /// claiming less is a donation the protocol declines to count, and is safe.
    function _assertParkedBooksAreCovered(bytes32 id, string memory when) internal view {
        MetaVifi.Currency memory c = meta.currency(id);
        assertGe(c.ft.balanceOf(address(meta)), c.zF, string.concat("the core holds at least Z_F ", when));
        assertGe(c.rt.balanceOf(address(meta)), c.zR, string.concat("the core holds at least Z_R ", when));
    }

    /// @dev O_R, NGN per USD in WAD, read through the registry entry's own rate source.
    /// The feed publishes USD per NGN at 8 dp; at the pinned block it answers 75018, so
    /// O_R is 1e26/75018 ~= 1.333e21.
    function test_oR_isNgnPerUsdInWad() public {
        bytes32 id = _createNgn();
        uint256 oR = meta.oR(id);
        assertGt(oR, 1_000e18, "sane lower bound");
        assertLt(oR, 2_000e18, "sane upper bound");

        // Tightened beyond the sanity band: a hardcoded oR (e.g. a stub returning
        // 1500e18 regardless of the feed) would still pass the bounds above. Read the
        // feed's raw answer directly and invert it in the test, independent of the
        // call chain oR(id) itself uses, and require exact agreement.
        (, int256 answer,,,) = AggregatorV3Interface(Addresses.NGN_USD_FEED).latestRoundData();
        uint8 feedDecimals = AggregatorV3Interface(Addresses.NGN_USD_FEED).decimals();
        uint256 expectedOR = (1e18 * (10 ** feedDecimals)) / uint256(answer);
        assertEq(oR, expectedOR, "O_R matches independently-derived inversion of the raw feed answer");
    }

    /// @dev block.timestamp is frozen at Addresses.FORK_BLOCK by createSelectFork, and the
    /// feed's real updatedAt for that round is likewise a fixed historical fact, so the gap
    /// between them never crosses maxAge on a real call. Force it with vm.mockCall so the
    /// StaleRate branch is actually executed at least once. The currency is constructed
    /// BEFORE the mock, since its own genesis reads the same feed.
    function test_oR_revertsIfStale() public {
        bytes32 id = _createNgn();
        (, int256 answer,,,) = AggregatorV3Interface(Addresses.NGN_USD_FEED).latestRoundData();
        uint256 staleUpdatedAt = block.timestamp - 2 days - 1; // 1 second past maxAge
        vm.mockCall(
            Addresses.NGN_USD_FEED,
            abi.encodeWithSelector(AggregatorV3Interface.latestRoundData.selector),
            abi.encode(uint80(0), answer, uint256(0), staleUpdatedAt, uint80(0))
        );
        vm.expectRevert(ChainlinkRateSource.StaleRate.selector);
        meta.oR(id);
    }

    /// @dev No real round at the pinned block has a non-positive answer, so BadRate is
    /// likewise unreachable without forcing it.
    function test_oR_revertsIfAnswerNotPositive() public {
        bytes32 id = _createNgn();
        vm.mockCall(
            Addresses.NGN_USD_FEED,
            abi.encodeWithSelector(AggregatorV3Interface.latestRoundData.selector),
            abi.encode(uint80(0), int256(-1), uint256(0), block.timestamp, uint80(0))
        );
        vm.expectRevert(ChainlinkRateSource.BadRate.selector);
        meta.oR(id);
    }

    /// @dev The two returned amounts, unchanged from milestone 1 in VALUE and changed in
    /// LOCATION: fiat at the entry's own O_R, redemption tokens 1:1 with the dollars in
    /// (Definition 3 nominal par at lambda = 1), and both minted to the core rather than to
    /// a caller-chosen address. Its milestone-1 predecessor asserted the same two formulas
    /// and then that `lp` held both legs; the balance assertions now name the core, which
    /// is the whole content of this task.
    function test_mint_mintsFtAtTheRate() public {
        bytes32 id = _createNgn();
        MetaVifi.Currency memory c = meta.currency(id);
        // Snapshotted as numbers, not as a struct: `c.ft` is the live token, so reading a
        // balance off it after the mint would re-read the post-state and net to zero.
        uint256 ftHeld = c.ft.balanceOf(address(meta));
        uint256 rtHeld = c.rt.balanceOf(address(meta));
        (uint256 ftOut, uint256 rtOut) = _mint(id, MINT_IN);

        assertEq(ftOut, Math.mulDiv(MINT_IN * 1e12, meta.oR(id), 1e18), "FT out");

        // Independent derivation: read the feed's raw answer directly and invert it
        // ourselves, instead of going through meta.oR(id) a second time. This is the
        // assertion that would actually catch a wrong formula in MetaVifi._mint or in
        // ChainlinkRateSource.rate() -- the line above only proves the mint agrees with
        // oR(id), which would pass even if both computed the same wrong thing.
        (, int256 answer,,,) = AggregatorV3Interface(Addresses.NGN_USD_FEED).latestRoundData();
        uint8 feedDecimals = AggregatorV3Interface(Addresses.NGN_USD_FEED).decimals();
        // independentOR = NGN per USD in WAD, derived straight from the raw feed answer.
        uint256 independentOR = (1e18 * (10 ** feedDecimals)) / uint256(answer);
        assertEq(ftOut, Math.mulDiv(MINT_IN * 1e12, independentOR, 1e18), "FT out matches the independent rate");
        // Sanity: at the pinned block the feed answers 75018 at 8dp, so 10,000 USDC
        // should mint on the order of 13.33 million FT.
        assertApproxEqRel(ftOut, 13_330_000e18, 0.01e18, "FT out is ~13.33M at the pinned block");

        // rtOut is a straight WAD-scaling of usdcIn, no division involved, so this holds
        // exactly rather than approximately.
        assertEq(rtOut, MINT_IN * 1e12, "RT out is USDC in scaled to WAD");

        assertEq(c.ft.balanceOf(address(meta)) - ftHeld, ftOut, "FT credited to the core");
        assertEq(c.rt.balanceOf(address(meta)) - rtHeld, rtOut, "RT credited to the core");
        assertEq(c.ft.balanceOf(router), 0, "and none of it to the caller, router or not");
        assertEq(c.rt.balanceOf(router), 0, "nothing outside the protocol holds R");
    }

    /// @dev Both legs land in the parked books and nothing leaves the protocol. This pins
    /// the LOCATIONS; the value property that pairs with it --  that navL rises by exactly
    /// the dollars in -- is `test_mint_raisesNavLByExactlyTheDollarsIn` below.
    function test_mint_mintsIntoTheParkedBooks() public {
        bytes32 id = _createNgn();
        MetaVifi.Currency memory before = meta.currency(id);
        _mint(id, MINT_IN);
        MetaVifi.Currency memory c = meta.currency(id);
        assertEq(c.zR - before.zR, MINT_IN * 1e12, "the R leg parks, it does not leave");
        assertEq(c.zF - before.zF, Math.mulDiv(MINT_IN * 1e12, meta.oR(id), 1e18), "and so does the fiat leg");
        _assertParkedBooksAreCovered(id, "after a mint");
    }

    /// @dev The parked books are LEDGERS, not balances. A donation of FT or RT straight to
    /// the core must not move either one -- Task 4 marks them into navL, and a book that
    /// tracked `balanceOf` would let anyone inflate the vault's reported assets by sending
    /// the core tokens it never minted.
    function test_mint_parkedBooksAreLedgersNotBalances() public {
        bytes32 id = _createNgn();
        _mint(id, MINT_IN);
        MetaVifi.Currency memory before = meta.currency(id);
        // Not vacuous: both books are non-empty before the donation, so "unchanged" is a
        // real claim about a real number rather than about two zeroes.
        assertGt(before.zF, 0, "Z_F is booked before the donation");
        assertGt(before.zR, 0, "and so is Z_R");

        // The only holder of either token with a spare balance is the Issuer, who was
        // handed W_F at genesis. Donating it to the core is the cheapest possible inflation
        // attempt and moves nothing.
        vm.prank(issuer);
        IERC20(address(before.ft)).transfer(address(meta), 1_000e18);

        MetaVifi.Currency memory c = meta.currency(id);
        assertEq(c.zF, before.zF, "a donation does not move Z_F");
        assertEq(c.zR, before.zR, "nor Z_R");
        assertGt(c.ft.balanceOf(address(meta)), c.zF, "the balance moved and the ledger did not");
        // The general cross-check survives the donation, which is what an equality would
        // not have done -- this is the path that proves it had to be an inequality.
        _assertParkedBooksAreCovered(id, "after a donation");
    }

    /// @dev A mint moves the LOCATION of dollars, not their amount, so `navL()` must rise
    /// by exactly the dollars it takes in and by not one unit more. This is the property
    /// Task 2 could not state, because the marks it needs did not exist yet.
    ///
    /// It is also what makes `V_R(Z_R)` load-bearing. The pair a bare mint produces
    /// realizes par exactly under Definition 4 -- `V_R(z) + V_F(z*P_R) = z*(rho + P_R)/D = z`
    /// -- so BOTH legs have to be marked, each at its own mark, for the sum to land on the
    /// dollars in. A `navL()` that books `V_F(Z_F)` and drops `V_R(Z_R)` rises by the fiat
    /// leg alone, 9,523.809523 of the 10,000 paid; one that books `Z_R` at par instead of at
    /// `rho/D` rises by about 19,523, inventing value out of a location change. The
    /// `assertLt` is what makes the first of those two visible here rather than merely
    /// arithmetic: the fiat leg on its own provably does not reach the dollars in, so
    /// something must be marking the R leg.
    ///
    /// None of the rise comes through `A_U` -- a bare mint books its dollars as escrow,
    /// pinned by `test_mint_booksTheDollarsAsEscrowNotFloat` -- so the float is asserted flat
    /// here too rather than assumed. The POSITION is asserted flat for the same reason: the
    /// residue is only attributable to the parked R if `navLP(id)` did not move, and without
    /// that assertion the rise could have come from the pool mark instead.
    ///
    /// @dev THE EQUALITY IS A `P_R == O_R` SPECIAL CASE, NOT A GENERAL LAW. Canon mints the
    /// fiat leg at the ORACLE rate -- `Delta_F = Delta_U * O_R` (`core-maths.md:299`) --
    /// while the marks divide by `D = P_R + rho`, so the sum lands on the dollars in only
    /// while `P_R == O_R`, which is where genesis sits. Under drift it does not, and that is
    /// not a defect: canon's expansion mints both legs and *immediately swaps the R forward
    /// through the pool* (`:294`), so the minted R never rests in `Z_R` at all. A bare mint
    /// is half an operation, and value-neutrality belongs to the composed mint-and-swap
    /// route `expansion` performs -- not to the mint standing alone. Do not inherit this as
    /// an invariant of a bare mint.
    /// @dev REACHED THROUGH THE HARNESS BECAUSE PRODUCTION NO LONGER EXPOSES A BARE MINT.
    /// `expansion` supersedes `split` and swaps every minted R forward before anything can
    /// read it parked, so this and `test_mint_raisesNavLForEveryCurrencySeparately` are the
    /// only two tests in the suite that can still pin `Z_R`'s marking convention against a
    /// nonzero parked R -- verified by mutating `_marks` to mark `Z_R` at par (`c.zR +
    /// Math.mulDiv(c.zF, 1e18, d)`), which fails exactly these two, `navL` reading
    /// 19,523.809523 against 10,000.000000.
    function test_mint_raisesNavLByExactlyTheDollarsIn() public {
        bytes32 id = _createNgn();
        uint256 floatBefore = meta.aU();
        uint256 navBefore = meta.navL();
        uint256 navLPBefore = meta.navLP(id);

        (uint256 ftOut,) = _mint(id, MINT_IN);
        uint256 fiatLegAlone = Math.mulDiv(ftOut, 1e18, meta.dMark(id)) / 1e12;

        emit log_named_uint("navL() before the mint", navBefore);
        emit log_named_uint("navL() after       ", meta.navL());
        emit log_named_uint("dollars in         ", MINT_IN);
        emit log_named_uint("V_F of the fiat leg alone", fiatLegAlone);

        assertEq(meta.aU(), floatBefore, "the rise is not the float moving");
        assertApproxEqAbs(meta.navLP(id), navLPBefore, 1, "nor the position mark moving");
        assertApproxEqAbs(meta.navL() - navBefore, MINT_IN, 2, "navL rises by exactly the dollars in");
        assertLt(
            fiatLegAlone, MINT_IN, "and the fiat leg alone cannot account for them, so V_R(Z_R) is carrying the rest"
        );
    }

    /// @dev The same property over TWO currencies, with unequal mints. `navL()` sums the
    /// registry, and a one-currency test cannot tell a sum from a read of the first
    /// element: a parked mark that credited `currencyIds[0]` for every entry would raise
    /// navL correctly for the first mint and by nothing at all for the second, and would
    /// pass the test above. Each currency also has its own `D`, so a mark that reached for
    /// the wrong entry's denominator lands on a different number here.
    function test_mint_raisesNavLForEveryCurrencySeparately() public {
        _fillFloat(GENESIS_FLOAT);
        bytes32 a = _createCurrency("vNGN", PROVISION);
        bytes32 b = _createCurrency("vGHS", PROVISION_2);
        uint256 navBefore = meta.navL();

        _mint(a, MINT_IN);
        uint256 navMid = meta.navL();
        assertApproxEqAbs(navMid - navBefore, MINT_IN, 2, "the first currency's mint is booked");

        _mint(b, MINT_IN_2);
        emit log_named_uint("navL rise on vNGN (10k in)", navMid - navBefore);
        emit log_named_uint("navL rise on vGHS (4k in) ", meta.navL() - navMid);
        assertApproxEqAbs(meta.navL() - navMid, MINT_IN_2, 2, "and the second's, against its own entry and its own D");
        assertApproxEqAbs(
            meta.navL() - navBefore, MINT_IN + MINT_IN_2, 3, "the whole rise is the sum, not twice either term"
        );
    }

    /// @dev The dollars in are booked as this currency's escrow (`S_U`), NOT as float.
    /// `A_U` is the undeployed pot `drawFloat` is bounded by, so crediting the mint's escrow
    /// there would let the Yearn strategy withdraw the dollars standing behind newly minted
    /// R -- and Task 4's navL would count them twice, once raw and once through the marks
    /// on the R and F they back. Canon keeps them apart for the same reason:
    /// `M_U = A_U + Sum E_U(i)` (`core-maths.md:153`).
    function test_mint_booksTheDollarsAsEscrowNotFloat() public {
        bytes32 id = _createNgn();
        MetaVifi.Currency memory before = meta.currency(id);
        uint256 floatBefore = meta.aU();
        uint256 heldBefore = IERC20(Addresses.USDC).balanceOf(address(meta));

        _mint(id, MINT_IN);

        MetaVifi.Currency memory c = meta.currency(id);
        assertEq(c.sU - before.sU, MINT_IN, "S_U rises by exactly the dollars in");
        assertEq(meta.aU(), floatBefore, "the float is untouched");
        assertEq(meta.maxDraw(), floatBefore, "so the strategy cannot withdraw the escrow");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(meta)) - heldBefore, MINT_IN, "the core custodies them");

        // The singleton bound, `core-maths.md:153`: every dollar the core is accountable
        // for is a dollar it holds. Equality rather than `<=` on the registry path -- the
        // genesis draw moves A_U into S_U without the USDC moving at all, and a mint moves
        // both together.
        assertEq(
            meta.aU() + c.sU + c.hU,
            IERC20(Addresses.USDC).balanceOf(address(meta)),
            "M_U = A_U + S_U + H_U, all custodied"
        );
    }

    /// @dev The singleton bound is a SUM over currencies (`M_U = A_U + Sum E_U(i)`,
    /// `core-maths.md:153`), and the one-currency assertion above cannot tell a sum from a
    /// read of the first element. Two currencies, with unequal provisions and unequal
    /// mints, so neither term can stand in for the other and a doubled first term is not
    /// the right answer either.
    function test_mint_booksEveryCurrencysEscrowSeparately() public {
        _fillFloat(GENESIS_FLOAT);
        bytes32 a = _createCurrency("vNGN", PROVISION);
        bytes32 b = _createCurrency("vGHS", PROVISION_2);
        _mint(a, MINT_IN);
        _mint(b, MINT_IN_2);

        uint256 sA = meta.currency(a).sU;
        uint256 sB = meta.currency(b).sU;
        emit log_named_uint("S_U(vNGN)", sA);
        emit log_named_uint("S_U(vGHS)", sB);
        emit log_named_uint("A_U      ", meta.aU());

        // Each entry books its OWN dollars: its whole provision (mint leg plus the buffer
        // P6 deploys into its purse) plus its own mint, and nothing of the other's.
        assertEq(sA, PROVISION + MINT_IN, "vNGN's escrow is its whole provision plus its own mint");
        assertEq(sB, PROVISION_2 + MINT_IN_2, "vGHS's escrow is its whole provision plus its own mint");
        assertTrue(sA != sB, "the two terms are unequal, so neither can stand in for the sum");

        // The registry holds two entries, not one written twice -- which is also what makes
        // the sum below a sum over two currencies.
        assertEq(meta.currencyIds(0), a, "first id registered");
        assertEq(meta.currencyIds(1), b, "second id registered");

        assertEq(
            meta.aU() + sA + sB + meta.currency(a).hU + meta.currency(b).hU,
            IERC20(Addresses.USDC).balanceOf(address(meta)),
            "M_U = A_U + Sum (S_U(i) + H_U(i)), all custodied"
        );
    }

    /// @dev Genesis books the same two ledgers, so a mint is adding to a book rather than
    /// opening one. `S_U` is Definition 10's `S_U = E_U = Delta^gen_U` — the P0 mint-leg row
    /// `(1-zeta)*Delta^gen_U` (`core-maths.md:596`) plus the buffer the float leg and P6
    /// carry in after it; `Z_F` is Definition 10's parked fiat; `Z_R` is what the v4
    /// settlement did not take, which canon's `Z_R >= 0` has a term for and Proposition 7's
    /// exact arithmetic does not.
    function test_genesis_booksTheParkedLayer() public {
        bytes32 id = _createNgn();
        MetaVifi.Currency memory c = meta.currency(id);
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION * 1e12, c.genesisOr, PREMIUM, BUFFER);

        assertEq(c.sU, (g.xR + g.cU) / 1e12, "S_U is the whole provision: the mint leg and the buffer");
        assertEq(meta.cU(id), g.cU / 1e12, "C_U = S_U - S_R is the zeta buffer alone");
        assertEq(c.hU, 0, "H_U = 0: the float leg and P6 both ran (Definition 10)");
        assertEq(meta.aU(), GENESIS_FLOAT - c.sU - c.hU, "and the two together are exactly what left the float");

        // Both parked books are what the core physically holds, to the wei.
        assertEq(c.zF, c.ft.balanceOf(address(meta)), "Z_F is the fiat the core holds");
        assertEq(c.zR, c.rt.balanceOf(address(meta)), "Z_R is the R the core holds");

        // And Z_F is Definition 10's, up to the settlement residue: the vpAMM took a few
        // wei less FT than Y_F, and those wei are parked rather than pooled.
        _assertParkedBooksAreCovered(id, "at genesis");

        assertGe(c.zF, g.zF, "Z_F is at least Definition 10's parked fiat");
        assertLe(c.zF - g.zF, 1e6, "and over it only by the v4 settlement residue");
        emit log_named_uint("Z_F - g.zF (wei of FT the pool did not take)", c.zF - g.zF);
        emit log_named_uint("Z_R at genesis (wei of R the pool did not take)", c.zR);
    }

    /// @dev The R-location invariant, `S_R = X_R + Z_R` (`core-maths.md:150`), asserted over
    /// real balances: the token's own totalSupply against the PoolManager's holding plus the
    /// parked book. This is what Proposition 9's exhaustiveness rests on (`:673`) -- both
    /// locations protocol-internal and Vault-assigned, no user-held R for the partition to
    /// leave unassigned. It is asserted at genesis AND after a mint, because a mint is
    /// precisely the operation that used to open the third location.
    /// @dev Not a restatement of the ledger against itself. `totalSupply()` is the ERC20's,
    /// `balanceOf(POOL_MANAGER)` is v4's, and only `zR` is ours; a `zR` that drifted from
    /// the R the core actually holds fails here, as does R escaping to any address at all.
    function test_mint_rLivesOnlyInThePoolAndTheParkedBook() public {
        bytes32 id = _createNgn();
        _assertRLocation(id, "at genesis");
        _mint(id, MINT_IN);
        _assertRLocation(id, "after a mint");
        _mint(id, MINT_IN);
        _assertRLocation(id, "after a second mint");
    }

    function _assertRLocation(bytes32 id, string memory when) internal {
        MetaVifi.Currency memory c = meta.currency(id);
        uint256 pooled = c.rt.balanceOf(Addresses.POOL_MANAGER);
        emit log_named_string("--- S_R = X_R + Z_R", when);
        emit log_named_uint("S_R (totalSupply)", c.rt.totalSupply());
        emit log_named_uint("X_R (PoolManager)", pooled);
        emit log_named_uint("Z_R (parked book) ", c.zR);

        _assertParkedBooksAreCovered(id, when);
        assertEq(c.rt.totalSupply(), pooled + c.zR, string.concat("S_R = X_R + Z_R ", when));
        // The parked book is where the core's own R is, not merely equal in total: a zR
        // that matched the sum while the R sat somewhere else would pass the line above.
        assertEq(c.rt.balanceOf(address(meta)), c.zR, string.concat("the core holds exactly Z_R ", when));
        // Users hold no R, canon's other half of the same invariant.
        assertEq(c.rt.balanceOf(router), 0, string.concat("the router holds no R ", when));
        assertEq(c.rt.balanceOf(lp), 0, string.concat("the float strategy holds no R ", when));
        assertEq(c.rt.balanceOf(issuer), 0, string.concat("the Issuer holds no R ", when));
        assertEq(c.rt.balanceOf(address(factory)), 0, string.concat("the factory holds no R ", when));
        assertEq(c.rt.balanceOf(address(hook)), 0, string.concat("the hook holds no R ", when));
        // The vpAMM position is minted through v4's `PositionManager` (D21), which is the
        // one address this invariant did not have to name before: a route that overpaid the
        // periphery and left the change there would open exactly the third R location the
        // partition has no term for.
        assertEq(c.rt.balanceOf(Addresses.POSITION_MANAGER), 0, string.concat("the periphery holds no R ", when));
    }

    /// @dev The mint leg is currency-scoped, so an id nothing was ever registered at must
    /// fail cleanly rather than mint a second currency's legs or read a zeroed entry and
    /// call into a zero-address rate source.
    function test_mint_revertsForUnregisteredId() public {
        bytes32 id = keccak256("NGN");
        fundUSDC(router, MINT_IN);
        vm.startPrank(router);
        IERC20(Addresses.USDC).approve(address(meta), MINT_IN);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.UnknownCurrency.selector, id));
        meta.exposed_mint(id, MINT_IN);
        vm.stopPrank();
    }

    /// @notice `onlyRouter` fires before the body even runs, so an id nothing has ever
    /// registered still reverts `NotRouter` rather than `UnknownCurrency` -- the modifier's
    /// own claim, and the state one step earlier than `test_expansion_refusesANonRouterCaller`
    /// (`Expansion.t.sol`): here the router was never bound at all.
    /// @dev Driven through `expansion`, NOT the harness's `exposed_mint` -- the harness
    /// deliberately does not replicate this gate (see `MetaVifiHarness`), being a wrapper
    /// for `_mint`'s bare value math rather than a stand-in for the gated production route.
    /// `_deployCore` returns a plain `MetaVifi` because this test never needs the harness.
    function test_expansion_revertsWhileTheRouterIsUnbound() public {
        MetaVifi unbound = _deployCore();
        assertEq(unbound.router(), address(0), "no router bound yet");
        vm.expectRevert(MetaVifi.NotRouter.selector);
        unbound.expansion(keccak256("vNGN"), MINT_IN, address(this));
    }

    /// @dev Only the address that deployed the core may bind the router -- not an arbitrary
    /// caller. Mirrors `setFactory`/`setFloatStrategy` exactly.
    function test_setRouter_revertsIfNotDeployer() public {
        MetaVifi unbound = _deployCore();
        vm.prank(lp);
        vm.expectRevert(MetaVifi.NotDeployer.selector);
        unbound.setRouter(router);
    }

    /// @dev Binding to the zero address would leave `router` indistinguishable from "never
    /// bound", permanently disabling the mint -- worth a guard because, unlike an
    /// address(this) default, this address is operator-supplied.
    function test_setRouter_revertsOnZeroAddress() public {
        MetaVifi unbound = _deployCore();
        vm.expectRevert(MetaVifi.ZeroRouter.selector);
        unbound.setRouter(address(0));
    }

    /// @dev setUp already bound the router once; a second bind, even to a different address
    /// and even from the deployer itself, must be refused. The router is the only address
    /// that can mint claims against escrow, so nothing may re-point it afterwards.
    function test_setRouter_revertsIfAlreadyBound() public {
        vm.expectRevert(MetaVifi.RouterAlreadySet.selector);
        meta.setRouter(makeAddr("otherRouter"));
    }

    /// @dev The happy path the three guards above protect: the deployer binds once, and the
    /// pointer reads back.
    function test_setRouter_bindsOnce() public {
        MetaVifi unbound = _deployCore();
        address fresh = makeAddr("freshRouter");
        unbound.setRouter(fresh);
        assertEq(unbound.router(), fresh, "router pointer bound");
    }
}
