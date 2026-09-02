// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {GenesisMath} from "src/GenesisMath.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {ICurvePool} from "src/interfaces/ICurvePool.sol";
import {IRateSource} from "src/interfaces/IRateSource.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";

/// @dev A controllable O_R for test_seedCurrency_refusesARwaLegThatFloorsToZero: the real
/// Chainlink NGN/USD feed on the pinned block reports O_R ~= 1333, which is far too large
/// for the reviewer's floor-to-zero input to reproduce — W_F scales with O_R, so the
/// smallest nonzero provision still clears 1e12 of rwaFiat at that rate. A fixed near-parity
/// rate is what makes the input reachable without unpinning the fork or touching the feed.
contract FixedRateSource is IRateSource {
    uint256 internal immutable r;

    constructor(uint256 r_) {
        r = r_;
    }

    function rate() external view returns (uint256) {
        return r;
    }
}

/// @dev A 6-decimal rwaFiat stand-in, for the second currency the nav() sum test needs.
/// The fork carries exactly one real fiat token (cNGN) and one real feed,
/// and a single registered currency cannot distinguish a SUM from a return of the first
/// element — so the second currency's counter leg is a mock while its Curve pool and its v4
/// pool are really deployed on the fork. Nothing ever holds a balance of it: `createCurrency`
/// only names it as the ssAMM's coin 1, and only `seedCurrency` would move any.
contract MockFiat is ERC20 {
    constructor() ERC20("Mock KES", "mKES") {}

    /// @dev The whole point of the stand-in: a 6-dp counter leg, as cNGN is.
    function decimals() public pure override returns (uint8) {
        return 6;
    }
}

/// @notice `ViFiFactory.createCurrency` against the rented stack (DESIGN-createCurrency.md
/// D15/D16). The headline property is CM section 5.8 Definition 10's seeding rule — the
/// vpAMM opens at the PARALLEL price `rho = I_R`, not at `O_R` — which milestone 1 got
/// wrong and which every assertion in `test_createCurrency_opensTheVpammAtTheParallelPrice`
/// exists to pin.
/// @dev v4-core's `Currency` is aliased to `V4Currency` here for the same reason it is in
/// `MetaVifi.sol`: `MetaVifi.Currency` is the registry entry and both types appear below.
contract FactoryTest is ForkFixture {
    MetaVifi internal meta;
    ViFiFactory internal factory;
    address internal rateSource;

    // The float the LP funds before any currency is constructed. Sized so the 100k
    // provision's (1-zeta) draw fits with room to spare.
    uint256 internal constant GENESIS_FLOAT = 100_000e6;

    // Delta^gen_U, USDC 6 dp, and the same number in WAD for GenesisMath.
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PROVISION_WAD = PROVISION * 1e12;

    // zeta, the buffer fraction.
    uint256 internal constant BUFFER = 0.5e18;

    // I_R, the declared parallel premium, WAD. 5% of O_R at the pinned block — and derived
    // off-chain from the feed's RAW answer, NOT from the core: NGN/USD
    // latestRoundData().answer = 75018 at 8 dp, so O_R = 1e26 / 75018 =
    // 1333013410114905755951 and I_R = O_R / 20 = 66650670505745287797. Pinning it as a
    // literal is what makes `rho == I_R` a check against a number computed by a different
    // tool, rather than against the same expression the factory evaluated.
    uint256 internal constant PREMIUM = 66650670505745287797;

    // Registration-fixed per DESIGN-createCurrency.md D17.
    uint256 internal constant SSAMM_A = 100;
    uint256 internal constant SSAMM_FEE = 0;
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    // The second currency, a KES corridor on stand-in infrastructure: a fixed rate source
    // in place of the one real Chainlink feed and a mock 6-dp token in place of the one real
    // fiat token. Its rate is deliberately far from the NGN feed's ~1333 and its premium is a
    // DIFFERENT fraction of it (10% against NGN's 5%), so the two positions cannot mark
    // equal — a nav() that summed one of them twice would otherwise be indistinguishable.
    // Feasible by Proposition 7(iii): at zeta = 0.5 the ceiling is 2*129*0.5/0.6 = 215
    // against an FMR of 141.9.
    uint256 internal constant KES_RATE = 129e18;
    uint256 internal constant KES_PREMIUM = 12.9e18;
    uint256 internal constant KES_PROVISION = 60_000e6;

    // The float each construction draws, (1-zeta)*provision scaled to USDC's 6 dp. Both are
    // exact: zeta = 0.5 halves a whole number of USDC.
    uint256 internal constant NGN_DRAW = 50_000e6;
    uint256 internal constant KES_DRAW = 30_000e6;

    // 2^96, v4's encoding of a 1:1 price. Only used to stand up the decoy pool in
    // test_registerCurrency_refusesAKeyThatNamesOtherTokens.
    uint160 internal constant SQRT_PRICE_1_TO_1 = 79228162514264337593543950336;

    function setUp() public override {
        super.setUp();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED));
        meta = new MetaVifi(
            Addresses.USDC, Addresses.CNGN, rateSource, Addresses.CURVE_NG_FACTORY, Addresses.POOL_MANAGER
        );
        factory = new ViFiFactory(meta);
        // `lp` stands in for the Task-9 float strategy, exactly as Genesis.t.sol does: the
        // vpAMM leg is drawn out of the float, so the float has to be fillable.
        meta.setFloatStrategy(lp);
        meta.setFactory(address(factory));
        _fillFloat(GENESIS_FLOAT);
    }

    /// @dev Fills the float through the bound strategy, the only route into aU.
    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(meta), amount);
        meta.putFloat(amount);
        vm.stopPrank();
    }

    function _create(uint256 provision, uint256 premium, uint256 buffer) internal returns (bytes32) {
        return factory.createCurrency(
            ViFiFactory.CurrencyParams({
                name: "ViFi NGN",
                symbol: "vNGN",
                rwaFiat: Addresses.CNGN,
                rateSource: rateSource,
                issuer: issuer,
                provision: provision,
                premium: premium,
                buffer: buffer,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    function _createNgn() internal returns (bytes32) {
        return _create(PROVISION, PREMIUM, BUFFER);
    }

    /// @dev The second currency. Deploys its own stand-in rate source and counter leg, so
    /// the only things it shares with the NGN currency are the float it draws on and the
    /// registry it lands in.
    function _createKes() internal returns (bytes32) {
        return factory.createCurrency(
            ViFiFactory.CurrencyParams({
                name: "ViFi KES",
                symbol: "vKES",
                rwaFiat: address(new MockFiat()),
                rateSource: address(new FixedRateSource(KES_RATE)),
                issuer: issuer,
                provision: KES_PROVISION,
                premium: KES_PREMIUM,
                buffer: BUFFER,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
    }

    function _poolId(bytes32 id) internal view returns (PoolId) {
        return PoolIdLibrary.toId(meta.currency(id).vpammKey);
    }

    /// @dev The whole point of the redesign. `rho == I_R` is Definition 10's seeding rule
    /// `Y_F = I_R * X_R` read back out of Uniswap; `P_R == O_R` is the supply ratio
    /// `S_F/S_R` falling out of the mint; `D == FMR` is the two together. Milestone 1
    /// seeded at `O_R`, which makes the first assertion read ~1333 against ~66.65 and the
    /// third read `2*O_R` against `FMR` — see the mutation record in the task report.
    function test_createCurrency_opensTheVpammAtTheParallelPrice() public {
        bytes32 id = _createNgn();
        assertApproxEqRel(meta.rho(id), PREMIUM, 1e15, "rho == I_R, not O_R");
        assertApproxEqRel(meta.pR(id), meta.oR(id), 1e15, "P_R == O_R from the token supplies");
        assertApproxEqRel(meta.dMark(id), meta.oR(id) + PREMIUM, 1e15, "D == FMR");
    }

    /// @dev `rho == I_R` alone does NOT pin the pool's orientation: `_sqrtPriceX96` and
    /// `rho(id)` branch on the same `ftIsCurrency0`, so flipping BOTH leaves the equality
    /// intact while the pool quotes the reciprocal. These two assertions are what reject
    /// that upside-down pool, and neither is derived from the factory's own helper: the
    /// ordering is read off the two token contracts' addresses, and the tick's SIGN follows
    /// from `I_R` being far above 1 in raw 18-dp units (so FT-as-currency0 quotes
    /// `1/I_R < 1`, tick < 0, and RT-as-currency0 quotes `I_R > 1`, tick > 0).
    function test_createCurrency_pricesTheVpammRightWayUp() public {
        bytes32 id = _createNgn();
        MetaVifi.Currency memory c = meta.currency(id);

        assertEq(c.ftIsCurrency0, address(c.ft) < address(c.rt), "ordering discovered, not assumed");
        assertEq(
            V4Currency.unwrap(c.vpammKey.currency0),
            address(c.ft) < address(c.rt) ? address(c.ft) : address(c.rt),
            "currency0 is the lower address"
        );

        (, int24 tick,,) = StateLibrary.getSlot0(IPoolManager(Addresses.POOL_MANAGER), _poolId(id));
        if (c.ftIsCurrency0) {
            assertLt(tick, 0, "FT first: the pool must quote USD per NGN, below 1");
        } else {
            assertGt(tick, 0, "RT first: the pool must quote NGN per USD, above 1");
        }
    }

    /// @dev Definition 10's ledger split: `F_0 = Y_F + W_F + Z_F`, with `Y_F` in the pool,
    /// `W_F` sent to the Issuer and `Z_F` parked on the core. All four are asserted, so an
    /// implementation that mints the right total but routes any leg to the wrong holder
    /// fails.
    ///
    /// The pool leg and the parked leg are matched RELATIVELY, and the exact statement is
    /// the three-way conservation below them, because v4 declines a sliver of what it is
    /// offered: `getLiquidityForAmounts` takes `min(L0, L1)` and rounds down, and a
    /// full-range position's amounts carry the `MIN_SQRT_PRICE/sqrtP` and `sqrtP/MAX` end
    /// corrections, so the non-binding leg is short by that fraction. Measured at this
    /// block: 4 wei of FT out of 3.33e24 and 21,854 wei of RT out of 5.00e22 — about 2^-61
    /// relative, which is where the 1e-12 bound comes from. Whatever the pool declines is
    /// still parked, so nothing is lost; only the split point moves.
    function test_createCurrency_sendsTheIssuerLegAndParksTheRest() public {
        bytes32 id = _createNgn();
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION_WAD, meta.oR(id), PREMIUM, BUFFER);
        MetaVifi.Currency memory c = meta.currency(id);

        // v4 is a singleton that custodies every pool's tokens, and this FT was deployed by
        // this call, so its entire PoolManager balance is this pool's leg.
        uint256 pooled = c.ft.balanceOf(Addresses.POOL_MANAGER);
        uint256 parked = c.ft.balanceOf(address(meta));
        emit log_named_uint("Y_F declined by the pool (wei of FT)", g.yF - pooled);
        emit log_named_uint("X_R declined by the pool (wei of RT)", g.xR - c.rt.balanceOf(Addresses.POOL_MANAGER));

        assertEq(c.ft.totalSupply(), g.f0, "F_0 minted in full");
        assertEq(c.ft.balanceOf(issuer), g.wF, "W_F to the Issuer");
        assertEq(pooled + parked + g.wF, g.f0, "F_0 splits three ways and nothing leaks");
        assertApproxEqRel(pooled, g.yF, 1e6, "Y_F is the pool leg");
        assertApproxEqRel(parked, g.zF, 1e6, "Z_F parked on the core");
        // Definition 10's seeding rule stated in the LEDGER rather than in the price: the
        // pool opens at `rho = I_R` and is offered `Y_F = I_R * X_R`, so the deposit ratio
        // is exactly the pool's own and BOTH legs are consumed whole. Seed the same amounts
        // into a pool opened at O_R instead and the reserve leg comes back ~20x oversized,
        // stranded on the core — which is what makes this assertion, not just the price
        // one, fail under the milestone-1 defect.
        assertApproxEqRel(
            c.rt.balanceOf(Addresses.POOL_MANAGER), g.xR, 1e6, "X_R is consumed whole, not stranded on the core"
        );
    }

    /// @dev The position is the core's, not a periphery NFT's — D9, and the reason the POC
    /// can claim custody at all. Also pins the float accounting: aU falls by exactly the
    /// `(1-zeta)` draw while the USDC itself never moves, which is what keeps nav()
    /// conserved once Task 6 sums the registry.
    function test_createCurrency_mintsTheVpammPositionToMetaVifi() public {
        uint256 aUBefore = meta.aU();
        bytes32 id = _createNgn();
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION_WAD, meta.oR(id), PREMIUM, BUFFER);

        (uint128 liquidity,,) = StateLibrary.getPositionInfo(
            IPoolManager(Addresses.POOL_MANAGER),
            _poolId(id),
            address(meta),
            TickMath.minUsableTick(VPAMM_TICK_SPACING),
            TickMath.maxUsableTick(VPAMM_TICK_SPACING),
            bytes32(0)
        );
        assertGt(liquidity, 0, "MetaVifi owns the full-range position");

        assertEq(aUBefore - meta.aU(), g.xR / 1e12, "aU falls by exactly (1-zeta)*Delta^gen_U");
        assertEq(IERC20(Addresses.USDC).balanceOf(address(meta)), GENESIS_FLOAT, "the USDC itself never moved");
        assertEq(meta.currency(id).rt.totalSupply(), g.xR, "X_R = S_R, all of it minted");
    }

    /// @dev The ssAMM leg Task 5's `seedCurrency` deposits into. The coin ORDER is asserted
    /// rather than assumed: transposed, the Issuer's seed sends FT into the rwaFiat slot and
    /// every downstream balance check measures the wrong pair.
    function test_createCurrency_opensTheSsammPoolOnTheRegisteredCoins() public {
        bytes32 id = _createNgn();
        MetaVifi.Currency memory c = meta.currency(id);
        assertTrue(c.ssammPool != address(0), "ssAMM pool created");
        assertEq(ICurvePool(c.ssammPool).coins(0), address(c.ft), "coin 0 is FT");
        assertEq(ICurvePool(c.ssammPool).coins(1), Addresses.CNGN, "coin 1 is the rwaFiat");
        assertEq(c.rwaFiat, Addresses.CNGN, "the registry records the counter leg");
        assertEq(c.issuer, issuer, "the registry records the Issuer");
    }

    /// @dev The registry's own bookkeeping: the id is enumerable (what Task 6's nav() walks)
    /// and the three registration parameters read back, since Task 5 re-derives W_F from
    /// them rather than from stored ledger state (D13).
    function test_createCurrency_recordsTheRegistrationParameters() public {
        bytes32 id = _createNgn();
        assertEq(meta.currencyIds(0), id, "the id is enumerable");
        MetaVifi.Currency memory c = meta.currency(id);
        assertEq(c.provision, PROVISION, "Delta^gen_U recorded");
        assertEq(c.premium, PREMIUM, "I_R recorded");
        assertEq(c.buffer, BUFFER, "zeta recorded");
        assertEq(address(c.rateSource), rateSource, "the currency's own rate source");
    }

    /// @dev Task 6's headline: `nav()` is the float plus EVERY registered position, summed
    /// over `currencyIds`. TWO currencies are registered because one cannot tell a sum from a
    /// return of the first element — and their marks are made unequal (a 10% premium against
    /// a 5% one) so summing the same position twice is not the sum either.
    ///
    /// The two delta assertions are the load-bearing ones. Each registration debits an exact,
    /// known amount of float and puts a position in its place, so nav()'s movement across it
    /// is fully determined: a nav() that stopped at `currencyIds[0]` matches the first delta
    /// and misses the second by the whole KES mark.
    ///
    /// `navLP(ngn)` is read AFTER the second construction and used to explain the FIRST
    /// delta, which is sound because the two currencies share nothing that could move it:
    /// each has its own FT/RT pair (so its own supply ratio) and its own v4 pool.
    function test_nav_sumsEveryRegisteredCurrency() public {
        uint256 navEmpty = meta.nav();
        assertEq(navEmpty, GENESIS_FLOAT, "an empty registry marks the float alone");

        bytes32 ngn = _createNgn();
        uint256 navOne = meta.nav();
        bytes32 kes = _createKes();
        uint256 navTwo = meta.nav();

        uint256 lpNgn = meta.navLP(ngn);
        uint256 lpKes = meta.navLP(kes);
        emit log_named_uint("navLP(vNGN) (USDC 6dp)", lpNgn);
        emit log_named_uint("navLP(vKES) (USDC 6dp)", lpKes);
        emit log_named_uint("A_U after both constructions", meta.aU());
        emit log_named_uint("nav()", navTwo);

        assertGt(lpNgn, 0, "the NGN position is marked");
        assertGt(lpKes, 0, "the KES position is marked");
        assertTrue(lpNgn != lpKes, "the two marks differ, so one counted twice is not the sum");

        assertEq(meta.aU(), GENESIS_FLOAT - NGN_DRAW - KES_DRAW, "both draws left the float");
        assertEq(navOne, navEmpty - NGN_DRAW + lpNgn, "the first currency's position entered nav");
        assertEq(navTwo, navOne - KES_DRAW + lpKes, "the second entered without displacing the first");
        assertEq(navTwo, meta.aU() + lpNgn + lpKes, "nav is the float plus every position");
    }

    /// @dev Proposition 7(iii) / Remark 6: "a premium so large that the parallel market
    /// values the currency at less than half its official rate is a currency genesis rightly
    /// refuses." At zeta = 0 the ceiling is 2*O_R/1.1 = 2423 NGN/USD; I_R = 20*O_R puts FMR
    /// at 21*O_R = 27993, far past it.
    /// @dev `expectPartialRevert`, not a bare `expectRevert`: `Infeasible` carries two
    /// arguments, and a bare expectRevert here would also be satisfied by any unrelated
    /// arithmetic revert reached before the guard.
    /// @dev The rate is read BEFORE the expectation is armed. Inline, the `rate()` call is
    /// an external call evaluated while building the argument, and the cheatcode latches
    /// onto that one instead — this test failed with "next call did not revert as expected"
    /// until it was hoisted.
    function test_createCurrency_refusesAnInfeasiblePremium() public {
        uint256 infeasiblePremium = 20 * IRateSource(rateSource).rate();
        vm.expectPartialRevert(GenesisMath.Infeasible.selector);
        _create(PROVISION, infeasiblePremium, 0);
    }

    /// @dev Errata E-10, the other canon refusal: a zero premium seeds `Y_F = 0` and the
    /// pool cannot quote.
    function test_createCurrency_refusesAZeroPremium() public {
        vm.expectRevert(GenesisMath.ZeroPremium.selector);
        _create(PROVISION, 0, BUFFER);
    }

    /// @dev Construction is a configuration act, not a public one (D15) — it draws real
    /// USDC out of the float and hands `W_F` to an address of the caller's choosing.
    function test_createCurrency_revertsIfNotDeployer() public {
        vm.prank(issuer);
        vm.expectRevert(ViFiFactory.NotDeployer.selector);
        _createNgn();
    }

    /// @dev A second registration at the same id would orphan the first currency's two pools
    /// and push the id into `currencyIds` twice, which Task 6's nav() then double-counts.
    /// The float is deliberately still large enough to fund the second draw, so this reaches
    /// the existence check rather than tripping DrawExceedsMax on the way.
    function test_createCurrency_refusesADuplicateId() public {
        bytes32 id = _createNgn();
        assertGe(meta.maxDraw(), 50_000e6, "the second draw would otherwise be affordable");
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.CurrencyExists.selector, id));
        _createNgn();
    }

    /// @dev The provision is drawn from the float, so a currency larger than the float is
    /// refused by the same bound `drawFloat` and `seedVpamm` carry — the core cannot deploy
    /// value it does not hold.
    function test_createCurrency_refusesAProvisionLargerThanTheFloat() public {
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.DrawExceedsMax.selector, 150_000e6, GENESIS_FLOAT));
        _create(300_000e6, PREMIUM, BUFFER);
    }

    /// @dev The gate Task 3 added the modifier for and could not yet exercise: only the
    /// bound factory may write the registry, because registerCurrency moves the float and
    /// mints both legs.
    function test_registerCurrency_revertsForAnyoneButTheFactory() public {
        MetaVifi.Currency memory c;
        GenesisMath.Genesis memory g;
        vm.prank(issuer);
        vm.expectRevert(MetaVifi.NotFactory.selector);
        meta.registerCurrency(keccak256("vNGN"), c, g);
    }

    /// @dev `registerCurrency` is handed `ft`, `rt`, `vpammKey` and `ftIsCurrency0` as four
    /// separate facts and then moves money against all four. `onlyFactory` makes a key that
    /// names some other pair a factory bug rather than an attacker's move, but the core is
    /// the side holding the money: it must not fund a pool whose legs are not the two tokens
    /// it just minted.
    ///
    /// The decoy pool is really initialised first, and deliberately names cNGN/USDC — a pair
    /// `MetaVifi` genuinely holds a balance of. Without the check the callback reads THAT
    /// pool's slot0, mints against it, and `_settle` pays out of the core's own holdings; an
    /// uninitialised decoy would be stopped by v4's own `PoolNotInitialized` and would prove
    /// nothing about this guard.
    function test_registerCurrency_refusesAKeyThatNamesOtherTokens() public {
        bytes32 id = _createNgn();
        MetaVifi.Currency memory c = meta.currency(id);
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION_WAD, meta.oR(id), PREMIUM, BUFFER);

        // cNGN < USDC by address, so this is a properly sorted, live v4 key in every respect
        // except that neither leg is this currency's.
        PoolKey memory decoy = PoolKey({
            currency0: V4Currency.wrap(Addresses.CNGN),
            currency1: V4Currency.wrap(Addresses.USDC),
            fee: VPAMM_FEE,
            tickSpacing: VPAMM_TICK_SPACING,
            hooks: IHooks(address(0))
        });
        IPoolManager(Addresses.POOL_MANAGER).initialize(decoy, SQRT_PRICE_1_TO_1);
        c.vpammKey = decoy;

        bytes32 other = keccak256("vGHS");
        vm.prank(address(factory));
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.KeyMismatch.selector, other));
        meta.registerCurrency(other, c, g);
    }

    /// @dev The orientation flag on its own, with the key left correct. `ftIsCurrency0` is
    /// what `unlockCallback` branches on to decide which leg amount is `amount0`, so an
    /// inverted flag offers the FT amount as the RT leg and mints a position of the wrong
    /// size against a correctly-named pool. Measured before the guard existed: this call
    /// SUCCEEDED — a silent corruption with no address to point at, which is why the flag is
    /// checked against the addresses rather than trusted.
    function test_registerCurrency_refusesAnInvertedCurrencyOrdering() public {
        bytes32 id = _createNgn();
        MetaVifi.Currency memory c = meta.currency(id);
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION_WAD, meta.oR(id), PREMIUM, BUFFER);

        c.ftIsCurrency0 = !c.ftIsCurrency0;

        bytes32 other = keccak256("vGHS");
        vm.prank(address(factory));
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.KeyMismatch.selector, other));
        meta.registerCurrency(other, c, g);
    }

    /// @dev `ZeroPremium` refuses `I_R == 0`, but `Y_F = I_R * X_R / 1e18` floors, so a
    /// premium of 1 wei against a dust provision seeds `Y_F = 0` through a different door —
    /// canon's Errata E-10 condition reached without a zero premium. `GenesisMath.ZeroPoolLeg`
    /// (task 5's second deliverable) closes that door, refusing at `construct` before
    /// `createCurrency` deploys anything.
    ///
    /// Before that guard existed this input passed both refusals, deployed FT, RT, the ssAMM
    /// pool and the vpAMM pool, and only failed deep inside v4's unlock callback on
    /// `Position.CannotUpdateEmptyPosition` — see the task-5 report for the earlier trace.
    function test_createCurrency_refusesAGenesisThatWouldMintNoLiquidity() public {
        vm.expectRevert(GenesisMath.ZeroPoolLeg.selector);
        _create(1, 1, BUFFER);
    }

    /// @dev CM section 5.7: "the Issuer's 10% leg seeds the SSAMM — their genesis W_F paired
    /// 1:1 with their rwaFiat". S_G > 0 from birth is what closes the first-depositor
    /// inflation surface, so it is asserted as the Issuer's LP *balance*.
    /// @dev Approves `address(factory)`, not the pool. `seedCurrency` pulls the Issuer's FT
    /// and rwaFiat into itself first (the same pull idiom `MetaVifi.split` already uses)
    /// and only then calls `add_liquidity`, so the allowance Curve's own internal
    /// `transferFrom` checks is `factory -> pool`, which `seedCurrency` sets with
    /// `forceApprove`. An allowance granted directly to the pool would sit unused: Curve's
    /// `add_liquidity` pulls from whoever calls it, and that caller is the factory, not the
    /// Issuer's EOA — confirmed against the live pool on the pinned fork (see the task-5
    /// report).
    function test_seedCurrency_givesTheIssuerGenesisGuarantorShares() public {
        bytes32 id = _createNgn();
        uint256 wF = meta.currency(id).ft.balanceOf(issuer);
        fundCNGN(issuer, wF / 1e12);

        vm.startPrank(issuer);
        meta.currency(id).ft.approve(address(factory), wF);
        IERC20(Addresses.CNGN).approve(address(factory), wF / 1e12);
        factory.seedCurrency(id);
        vm.stopPrank();

        address pool = meta.currency(id).ssammPool;
        uint256 sG = ICurvePool(pool).balanceOf(issuer);
        assertGt(sG, 0, "S_G > 0 from birth");
        // Sharper than sG > 0 alone: within this test's atomic call sequence nothing else
        // deposits into the pool between createCurrency and seedCurrency, so nothing else
        // can hold any of the genesis LP supply — an implementation that forwarded only
        // part of the minted LP, or left some on the factory, fails this. In production
        // this is not a guarantee: createCurrency and seedCurrency are two separate
        // transactions against a public pool, so a real deployment can see this assertion's
        // premise broken by a front-run (see seedCurrency's own comment on what that costs
        // the Issuer, and why it is a dilution risk rather than a value-extraction one at
        // ssammFee = 0).
        assertEq(sG, ICurvePool(pool).totalSupply(), "the Issuer holds the entire genesis LP supply");
        // value parity of the pool's own custodied balances; 1e12 is Curve's rate_multiplier
        // normalisation for a 6dp coin against an 18dp one.
        assertApproxEqAbs(
            IERC20(Addresses.CNGN).balanceOf(pool) * 1e12,
            meta.currency(id).ft.balanceOf(pool),
            1e12,
            "the book opens at value parity"
        );
    }

    function test_seedCurrency_revertsForAnyoneButTheIssuer() public {
        bytes32 id = _createNgn();
        vm.expectRevert(ViFiFactory.NotIssuer.selector);
        factory.seedCurrency(id);
    }

    /// @dev `GenesisMath.ZeroPoolLeg` guards `Y_F` floor-to-zero, but `rwaAmount = W_F /
    /// 1e12` is a SECOND, independent floor — one decimal-scaling step further down, in
    /// `ViFiFactory` rather than `GenesisMath`, which is asset-blind and knows nothing of
    /// rwaFiat's decimals. `zeta=0, provisionWad=1e12, oR=1e18, iR=1e6` (a near-parity rate
    /// a fixed-rate stand-in reaches, since the real NGN/USD feed on the pinned block reports
    /// O_R ~= 1333e18 and never floors this leg): `Y_F = 1` (nonzero, clears ZeroPoolLeg) but
    /// `W_F = 1e11 < 1e12`, so `rwaAmount` floors to 0 and `add_liquidity` would be asked to
    /// run with one leg empty.
    function test_seedCurrency_refusesARwaLegThatFloorsToZero() public {
        address flatRate = address(new FixedRateSource(1e18));
        bytes32 id = factory.createCurrency(
            ViFiFactory.CurrencyParams({
                name: "ViFi ZZZ",
                symbol: "vZZZ",
                rwaFiat: Addresses.CNGN,
                rateSource: flatRate,
                issuer: issuer,
                provision: 1,
                premium: 1e6,
                buffer: 0,
                ssammA: SSAMM_A,
                ssammFee: SSAMM_FEE,
                vpammFee: VPAMM_FEE,
                vpammTickSpacing: VPAMM_TICK_SPACING
            })
        );
        GenesisMath.Genesis memory g = GenesisMath.construct(1e12, 1e18, 1e6, 0);
        assertGt(g.yF, 0, "Y_F clears GenesisMath's own guard");
        assertEq(g.wF, 1e11, "W_F floors below 1e12 once scaled to rwaFiat's 6 decimals");

        vm.startPrank(issuer);
        meta.currency(id).ft.approve(address(factory), g.wF);
        vm.expectRevert(ViFiFactory.ZeroRwaLeg.selector);
        factory.seedCurrency(id);
        vm.stopPrank();
    }
}
