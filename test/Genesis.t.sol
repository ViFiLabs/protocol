// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TokenizedStrategyBootstrap} from "./TokenizedStrategyBootstrap.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MetaVifiFloatStrategy} from "src/MetaVifiFloatStrategy.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {GenesisMath} from "src/GenesisMath.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IYearnFactory} from "src/interfaces/IYearnFactory.sol";
import {IYearnVault} from "src/interfaces/IYearnVault.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {HookMiner} from "v4-periphery/test/shared/HookMiner.sol";
import {IPositionManager} from "v4-periphery/src/interfaces/IPositionManager.sol";

/// @notice Genesis end to end on the factory path (DESIGN-createCurrency.md D15/D16), plus
/// the Definition 4 marks and the nav accounting that hang off a registered currency.
/// @dev v4-core's `Currency` is aliased to `V4Currency` for the same reason it is in
/// `MetaVifi.sol`: `MetaVifi.Currency` is the registry entry, and both types appear below.
contract GenesisTest is TokenizedStrategyBootstrap {
    MetaVifi internal core;
    ViFiFactory internal factory;
    SSAMMHook internal hook;
    address internal rateSource;

    // The vpAMM opens with a zero LP fee and 60-tick spacing.
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    // Registration-fixed per DESIGN-createCurrency.md D17.
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;

    // Genesis sizing: the float the LP funds, the provision the end-to-end test
    // constructs with, and the buffer fraction zeta that decides how much of it is drawn.
    uint256 internal constant GENESIS_FLOAT = 100_000e6;
    uint256 internal constant PROVISION = 100_000e6;
    uint256 internal constant PROVISION_WAD = PROVISION * 1e12;
    uint256 internal constant BUFFER = 0.5e18;

    // The provision each ordering probe is constructed with -- small, because the probe
    // loop may run several times and every run draws (1-zeta) of this out of the same
    // float.
    uint256 internal constant PROBE_PROVISION = 1_000e6;

    // I_R, the declared parallel premium, WAD -- 5% of O_R at the pinned block, derived
    // off-chain from the feed's RAW answer and NOT from the core, exactly as Factory.t.sol
    // derives it: NGN/USD latestRoundData().answer = 75018 at 8 dp, so
    // O_R = 1e26 / 75018 = 1333013410114905755951 and I_R = O_R / 20.
    uint256 internal constant PREMIUM = 66650670505745287797;

    // Every bit of Yearn v3.0.4's `Roles` flag -- 14 members, so 2**14 - 1. The factory
    // records a role manager but grants it nothing, so genesis has to take the roles it
    // needs (add_strategy, max debt, debt, deposit limit) before the vault can be driven.
    uint256 internal constant ALL_VAULT_ROLES = 16383;

    // The vpAMM opens at the PARALLEL price, so these are computed off-chain from PREMIUM
    // alone -- not from O_R, which is what milestone 1 seeded at -- independently
    // (Python's math.isqrt over the same mulDiv-then-sqrt shape), not through the
    // factory's own `_sqrtPriceX96`. v4's price is amount1/amount0 in raw units and both
    // legs are 18 dp, so sqrtPriceX96 = isqrt(price * 2**192), where
    //   FT as currency0 -> price = RT/FT = 1/I_R  (below 1, so the tick is negative)
    //   RT as currency0 -> price = FT/RT = I_R    (above 1, so the tick is positive)
    uint160 internal constant SQRT_PRICE_FT_FIRST = 9704592912484665552187195361;
    uint160 internal constant SQRT_PRICE_RT_FIRST = 646817624602406459256480150321;

    function setUp() public override {
        super.setUp();
        // First, before any other `new`: the etch target is this contract's nonce-2 CREATE
        // slot, so a deployment ahead of it lands on the address the singleton needs.
        _standUpTokenizedStrategy();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED));
        core = _deployCore();
        // lp stands in for the Task-9 float strategy, exactly as FloatTest binds it:
        // the provision is drawn out of the float, so the float has to be fillable.
        core.setFloatStrategy(lp);
        hook = _deployHook();
        factory = new ViFiFactory(core, hook);
        core.setFactory(address(factory));
        // initializePool is factory-gated, so without this every createCurrency below
        // reverts SSAMMHook.NotFactory.
        hook.setFactory(address(factory));
    }

    /// @dev Fills the float to `amount` through the bound strategy, which is the only
    /// route into aU.
    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(core), amount);
        core.putFloat(amount);
        vm.stopPrank();
    }

    function _deployCore() internal returns (MetaVifi) {
        return new MetaVifi(Addresses.USDC, Addresses.POOL_MANAGER, Addresses.POSITION_MANAGER);
    }

    /// @dev The hook's permissions are the bottom 14 bits of its address, so it can only be
    /// deployed at a mined CREATE2 salt (D28) -- the same routine `Factory.t.sol` uses. The
    /// constructor args passed to the miner MUST be the ones deployed with.
    function _deployHook() internal returns (SSAMMHook fresh) {
        bytes memory args = abi.encode(Addresses.POOL_MANAGER, address(this));
        (address mined, bytes32 salt) = HookMiner.find(address(this), _flags(), type(SSAMMHook).creationCode, args);
        fresh = new SSAMMHook{salt: salt}(IPoolManager(Addresses.POOL_MANAGER), address(this));
        assertEq(address(fresh), mined, "the hook deployed at the mined salt");
    }

    function _flags() internal pure returns (uint160) {
        return uint160(Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG);
    }

    function _params(string memory symbol, uint256 provision)
        internal
        view
        returns (ViFiFactory.CurrencyParams memory)
    {
        return ViFiFactory.CurrencyParams({
            name: string.concat("ViFi ", symbol),
            symbol: symbol,
            rwaFiat: Addresses.CNGN,
            rateSource: rateSource,
            issuer: issuer,
            provision: provision,
            premium: PREMIUM,
            buffer: BUFFER,
            ssammA: SSAMM_A,
            ssammFee: SSAMM_FEE,
            vpammFee: VPAMM_FEE,
            vpammTickSpacing: VPAMM_TICK_SPACING
        });
    }

    function _createNgn() internal returns (bytes32) {
        return factory.createCurrency(_params("vNGN", PROVISION));
    }

    /// @dev Definition 10's construction for `id`, recomputed from the registered
    /// parameters and the FROZEN `genesisOr` the registry recorded -- the same inputs
    /// `createCurrency` used, not a live re-read.
    function _genesisOf(bytes32 id) internal view returns (GenesisMath.Genesis memory) {
        MetaVifi.Currency memory c = core.currency(id);
        return GenesisMath.construct(c.provision * 1e12, c.genesisOr, c.premium, c.buffer);
    }

    /// @dev V_F/V_R on a registered currency, WAD -- core-maths section 3 Definition 4.
    /// Written out here rather than called on the core: `MetaVifi` exposes no `vF`/`vR` at
    /// all (M2b Task 3 deleted the only ones it ever had, the no-arg singleton pair), and a
    /// test that asked the contract for the formula it is checking would agree with it
    /// however wrong it was.
    function _vF(bytes32 id, uint256 fAmt) internal view returns (uint256) {
        return Math.mulDiv(fAmt, 1e18, core.dMark(id));
    }

    function _vR(bytes32 id, uint256 rAmt) internal view returns (uint256) {
        return Math.mulDiv(rAmt, core.rho(id), core.dMark(id));
    }

    /// @dev `_vF` floored to USDC's 6 dp, for the navL()-conservation checks below -- navL()
    /// is itself 6 dp, so comparing against it needs the same floor.
    function _markFiat(bytes32 id, uint256 fAmt) internal view returns (uint256) {
        return _vF(id, fAmt) / 1e12;
    }

    /// @dev DESIGN.md's genesis sequence, driven end to end against the real rented stack:
    /// Yearn's v3.0.4 factory and vault, Uniswap v4's PoolManager, Chainlink's NGN/USD feed
    /// and the ssAMM hook. The Issuer's guarantor seed (`seedCurrency`) is deliberately not
    /// driven here -- `Factory.t.sol`'s `test_seedCurrency_givesTheIssuerGenesisGuarantorShares`
    /// already proves S_G > 0 from birth and reserve value parity on that path, and
    /// standing up the same factory and hook here only to re-run it against a vault-funded
    /// float would test the same claim twice. This test's own subject is the vault-driven
    /// float and the vpAMM construction, so it ends on the two invariants that are
    /// actually its own.
    ///
    /// Both invariants below are the D15/D16-CORRECTED pair, not a re-pointing of the
    /// milestone-1 ones. Milestone 1 seeded the vpAMM at O_R and asserted `rho() == O_R`;
    /// `createCurrency` seeds it at the PARALLEL price I_R instead (pinned in full by
    /// `Factory.t.sol`'s `test_createCurrency_opensTheVpammAtTheParallelPrice`), so
    /// invariant I is restated against I_R. Milestone 1's `navL()` equalled the whole float
    /// because `seedVpamm` moved nothing out of the protocol; `createCurrency` hands the
    /// Issuer `W_F`, which genuinely leaves the L-book, so invariant II can no longer read
    /// `navL() == GENESIS_FLOAT`. It is restated as conservation INCLUDING that one leg --
    /// and ONLY that one. The `Z_F` this construction parks used to sit on the same side of
    /// the identity; M2b Task 4 moved it into `navL()`, where it belongs, so a navL that
    /// still dropped it would leave this short by `V_F(Z_F)` (35,238.095237 USDC at this
    /// fixture). Same identity as `test_genesis_navAcrossAConstruction` and
    /// `FloatStrategy.t.sol`'s report tests.
    function test_genesis_endToEnd() public {
        // 1: the core, its ssAMM hook and its factory, bound to each other and to the
        // Chainlink feed. A fresh core, not setUp's: setUp binds `lp` as the float
        // strategy and that binding is once-only.
        MetaVifi genesisCore = _deployCore();
        SSAMMHook genesisHook = _deployHook();
        ViFiFactory genesisFactory = new ViFiFactory(genesisCore, genesisHook);

        // 2: the vault, the strategy, and the three binds. The float bind must land here,
        // between the strategy existing and the first update_debt -- the float pair is
        // gated, so without it step 4 reverts NotFloatStrategy.
        IYearnVault vault = IYearnVault(
            IYearnFactory(Addresses.YEARN_FACTORY)
                .deploy_new_vault(Addresses.USDC, "POC USDC", "pocUSDC", address(this), 7 days)
        );
        MetaVifiFloatStrategy strategy = new MetaVifiFloatStrategy(genesisCore);
        genesisCore.setFloatStrategy(address(strategy));
        genesisCore.setFactory(address(genesisFactory));
        genesisHook.setFactory(address(genesisFactory));
        // The factory records a role manager but grants it nothing, and a fresh vault caps
        // deposits at zero. Both are Yearn's own defaults, not POC scaffolding: this is the
        // sequence an operator runs before a v3 vault can take a cent.
        vault.set_role(address(this), ALL_VAULT_ROLES);
        vault.set_deposit_limit(GENESIS_FLOAT);
        vault.add_strategy(address(strategy));
        vault.update_max_debt_for_strategy(address(strategy), GENESIS_FLOAT);

        // 3: LPs deposit USDC into the vault and receive shares.
        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(vault), GENESIS_FLOAT);
        vault.deposit(GENESIS_FLOAT, lp);
        vm.stopPrank();
        assertEq(vault.balanceOf(lp), GENESIS_FLOAT, "the LP, not the operator, holds the vault's claim");

        // 4: the allocator pushes the vault's idle USDC into the strategy, which is putFloat.
        vault.update_debt(address(strategy), GENESIS_FLOAT);
        assertEq(genesisCore.aU(), GENESIS_FLOAT, "A_U funded through the rented vault");
        // Both sides, because A_U is a counter: a core that booked the float without pulling
        // the money would pass the line above and fail this one. This is D9 -- the core, not
        // the vault, custodies the dollars.
        assertEq(IERC20(Addresses.USDC).balanceOf(address(genesisCore)), GENESIS_FLOAT, "the core custodies the USDC");

        // 5: the protocol's construction. Deploys both legs, opens both pools at the
        // parallel price, and draws (1-zeta) of the provision out of the vault-funded
        // float to seed the vpAMM position.
        bytes32 id = genesisFactory.createCurrency(_params("vNGN", PROVISION));
        MetaVifi.Currency memory c = genesisCore.currency(id);
        GenesisMath.Genesis memory g = GenesisMath.construct(PROVISION_WAD, c.genesisOr, PREMIUM, BUFFER);
        uint256 issuerLeg = Math.mulDiv(g.wF, 1e18, genesisCore.dMark(id)) / 1e12;

        // 6: the invariants.
        emit log_named_uint("I(a) rho(id) (NGN per USD, WAD)", genesisCore.rho(id));
        emit log_named_uint("I(a) I_R", PREMIUM);
        emit log_named_uint("I(b) P_R", genesisCore.pR(id));
        emit log_named_uint("I(b) O_R", genesisCore.oR(id));
        emit log_named_uint("II  navL() (USDC 6dp)", genesisCore.navL());
        emit log_named_uint("II    A_U", genesisCore.aU());
        emit log_named_uint("II    navLP(id)", genesisCore.navLP(id));
        emit log_named_uint("II    V_F(W_F), the Issuer's leg, the only fiat navL drops", issuerLeg);

        // I is two assertions, and neither implies the other: rho == I_R is the pool's own
        // price read back out of Uniswap, P_R == O_R is the supply ratio falling out of the
        // mint. Milestone 1 asserted a single `rho ~= O_R`, which passed only because it
        // seeded the pool at O_R -- the canon conflict DESIGN-createCurrency.md opens with.
        assertApproxEqRel(genesisCore.rho(id), PREMIUM, 1e15, "I(a): rho == I_R, the parallel premium");
        assertApproxEqRel(genesisCore.pR(id), genesisCore.oR(id), 1e15, "I(b): P_R == O_R from the token supplies");

        // II, restated: navL() plus the Issuer's leg conserves the float exactly, up to
        // floor rounding -- NOT navL() == GENESIS_FLOAT, which held only because seedVpamm
        // moved nothing out of the protocol. createCurrency genuinely hands W_F away, and
        // that is now the whole of the difference: Definition 4 exhausts S_R, so
        // V_R(X_R) + V_F(Y_F) + V_F(Z_F) + V_R(Z_R) + V_F(W_F) = X_R, and navL books the
        // first four.
        assertApproxEqAbs(
            genesisCore.navL() + issuerLeg, GENESIS_FLOAT, 3, "II: navL() plus the Issuer's leg conserves the float"
        );
        assertLe(genesisCore.navL() + issuerLeg, GENESIS_FLOAT, "II: and rounding never invents value");
    }

    /// @dev The other half of the ordering logic that `Factory.t.sol` does not reach for
    /// the vpAMM: which token becomes currency0 is a property of the FACTORY's own
    /// deployment nonce now that it CREATEs the pair, so a fixed fixture reaches only one
    /// ordering and an error in the other branch (the reciprocal sqrt price, rho()'s
    /// 1e36/raw inversion) would be invisible. Rather than name a fixed side, this
    /// constructs currencies until it has seen one of each ordering -- currency ordering is
    /// precisely where a wrong pool is indistinguishable from a right one at a glance.
    function test_genesis_vpammOpensAtTheParallelPriceInBothOrderings() public {
        _fillFloat(GENESIS_FLOAT);

        bytes32 ftFirstId;
        bytes32 rtFirstId;
        bool haveFtFirst;
        bool haveRtFirst;
        for (uint256 i = 0; i < 16 && !(haveFtFirst && haveRtFirst); i++) {
            bytes32 id = factory.createCurrency(_params(string.concat("vP", vm.toString(i)), PROBE_PROVISION));
            if (core.currency(id).ftIsCurrency0) {
                if (!haveFtFirst) (ftFirstId, haveFtFirst) = (id, true);
            } else {
                if (!haveRtFirst) (rtFirstId, haveRtFirst) = (id, true);
            }
        }
        assertTrue(haveFtFirst && haveRtFirst, "no pair of oppositely-ordered currencies in 16 constructions");

        _assertOpensAtTheParallelPrice(ftFirstId, true);
        _assertOpensAtTheParallelPrice(rtFirstId, false);

        // Same provision, same premium, same rate: the ordering must not change what the
        // position is worth -- the two differ only in how v4 rounds the two legs, well
        // under navLP()'s floor to USDC's 6 dp.
        assertEq(core.navLP(ftFirstId), core.navLP(rtFirstId), "the position marks the same either way up");
    }

    /// @dev The per-ordering half of the assertion above, so both branches are checked by
    /// the same code rather than by two hand-written copies that could drift.
    function _assertOpensAtTheParallelPrice(bytes32 id, bool ftFirst) internal {
        MetaVifi.Currency memory c = core.currency(id);
        // Ordering read off the two token contracts themselves, never off the stored flag.
        assertEq(c.ftIsCurrency0, address(c.ft) < address(c.rt), "currency0 discovered, not assumed");
        assertEq(
            V4Currency.unwrap(c.vpammKey.currency0),
            ftFirst ? address(c.ft) : address(c.rt),
            "currency0 is the leg this pair's addresses sort first"
        );

        (uint160 sqrtPriceX96, int24 tick,,) =
            StateLibrary.getSlot0(IPoolManager(Addresses.POOL_MANAGER), PoolIdLibrary.toId(c.vpammKey));
        emit log_named_uint("sqrtPriceX96", sqrtPriceX96);
        emit log_named_int("tick", tick);
        emit log_named_uint("rho(id)", core.rho(id));

        assertEq(
            sqrtPriceX96,
            ftFirst ? SQRT_PRICE_FT_FIRST : SQRT_PRICE_RT_FIRST,
            "opened at the independently derived parallel sqrt price"
        );
        // I_R is ~66.65 in raw 18-dp units, so with FT as currency0 the amount1/amount0
        // ratio is 1/66.65 and the tick must be negative; with RT as currency0 it is 66.65
        // and the tick must be positive. An inverted price passes `rho == I_R` but lands on
        // the wrong side of zero here.
        if (ftFirst) {
            assertLt(tick, 0, "FT as currency0 quotes USD per NGN at the premium, so the tick is negative");
        } else {
            assertGt(tick, 0, "RT as currency0 quotes NGN per USD at the premium, so the tick is positive");
        }
        assertApproxEqRel(core.rho(id), PREMIUM, 1e15, "rho = I_R through this ordering's read");
    }

    /// @dev Invariant III on its own, driven directly against `core` rather than through
    /// the vault: navL() is readable before any currency exists (the sum over an empty
    /// registry is the float alone), the float falls by exactly the (1-zeta) draw, and
    /// what the draw bought is still marked -- as the position and the parked books,
    /// leaving only the Issuer's leg outside the L-book.
    ///
    /// This can fail: navLP(id) is priced off the position's live liquidity, never booked
    /// at cost, so a settlement that stranded a leg, or a mis-ordered mark, shows up here
    /// as a total short of what the construction should leave behind.
    function test_genesis_navAcrossAConstruction() public {
        _fillFloat(GENESIS_FLOAT);
        assertEq(core.navL(), GENESIS_FLOAT, "nav is the float alone before any currency exists");

        bytes32 id = _createNgn();
        GenesisMath.Genesis memory g = _genesisOf(id);
        uint256 issuerLeg = _markFiat(id, g.wF);

        emit log_named_uint("A_U after the construction", core.aU());
        emit log_named_uint("navLP(id)", core.navLP(id));
        emit log_named_uint("navL()", core.navL());
        emit log_named_uint("V_F(W_F), the Issuer's leg", issuerLeg);

        assertEq(core.aU(), GENESIS_FLOAT - g.xR / 1e12, "the float fell by exactly (1-zeta)*Delta^gen_U");
        assertGt(core.navLP(id), 0, "the draw reappears as a marked position");
        assertApproxEqAbs(
            core.navL() + issuerLeg, GENESIS_FLOAT, 3, "III: navL() plus the Issuer's leg conserves the float"
        );
        assertLe(core.navL() + issuerLeg, GENESIS_FLOAT, "III: and rounding never invents value");
    }

    /// @dev Definition 4's own stated requirement, pinned against a registry currency: the
    /// marks jointly exhaust exactly S_R -- no value invented, none lost -- and Lemma 1's
    /// even split between the pool's two legs. `dMark(id)`'s own shape (the supply ratio,
    /// not a collapsed `2*rho`) is not re-checked here: `Factory.t.sol`'s
    /// `test_createCurrency_opensTheVpammAtTheParallelPrice` already rejects that collapse
    /// more sharply -- I_R and O_R differ by two orders of magnitude at this fixture's
    /// rate, where this currency's own supply ratio agrees with O_R at genesis and could
    /// not tell the two apart.
    ///
    /// Lemma 1 says the two legs mark EQUAL TO EACH OTHER, not that either is half of
    /// `X_R` in dollar terms -- that stronger claim held only under milestone-1's uniform
    /// O_R, where `D` collapsed to `2*rho` and the premium was the official rate itself.
    /// Under the corrected parallel price `D = O_R + I_R`, and with `I_R` a small fraction
    /// of `O_R` by design, the position's whole mark is a correspondingly small slice of
    /// the (1-zeta) draw -- see `test_genesis_navAcrossAConstruction`'s own measured
    /// numbers for how small.
    function test_marksExhaustTheBaseAndSplitTheSliceEvenly() public {
        _fillFloat(GENESIS_FLOAT);
        bytes32 id = _createNgn();
        MetaVifi.Currency memory c = core.currency(id);
        GenesisMath.Genesis memory g = _genesisOf(id);

        uint256 sF = c.ft.totalSupply();
        uint256 sR = c.rt.totalSupply();
        uint256 marked = _vF(id, sF) + _vR(id, sR);
        emit log_named_uint("V_F(S_F) + V_R(S_R)", marked);
        emit log_named_uint("S_R", sR);

        assertLe(marked, sR, "the marks never invent value");
        assertApproxEqAbs(marked, sR, 2, "the marks exhaust the base");

        // Lemma 1: the two legs of the balanced position mark equal, and the position's
        // whole mark -- read here off navLP(id)'s OWN position-liquidity code path, a
        // different one than the totalSupply()-based marks above -- is exactly twice
        // either leg.
        emit log_named_uint("V_R(X_R)", _vR(id, g.xR));
        emit log_named_uint("V_F(Y_F)", _vF(id, g.yF));
        assertApproxEqRel(_vR(id, g.xR), _vF(id, g.yF), 1e9, "Lemma 1: the two legs mark equal");
        assertApproxEqRel(2 * _vR(id, g.xR), core.navLP(id) * 1e12, 1e9, "navLP(id) is twice either leg's mark");
    }

    /// @dev The position has TWO independent accountings and they must agree: the periphery's
    /// own `getPositionLiquidity(tokenId)`, and the pool's raw position record keyed by
    /// `(owner = positionManager, fullRange, salt = tokenId)`. `navLP(id)` prices the second.
    /// If the salt convention or the owner were wrong the pool read would return zero while
    /// the periphery read stayed correct, and the vault would mark a live position at nothing
    /// -- so this equality is what stands behind the whole migration, not a restatement of it.
    function test_position_agreesThroughBothAccountings() public {
        _fillFloat(GENESIS_FLOAT);
        bytes32 id = _createNgn();
        MetaVifi.Currency memory c = core.currency(id);

        uint128 viaPeriphery = IPositionManager(Addresses.POSITION_MANAGER).getPositionLiquidity(c.tokenId);
        (int24 lower, int24 upper) =
            (TickMath.minUsableTick(c.vpammKey.tickSpacing), TickMath.maxUsableTick(c.vpammKey.tickSpacing));
        (uint128 viaPool,,) = StateLibrary.getPositionInfo(
            IPoolManager(Addresses.POOL_MANAGER),
            c.vpammKey.toId(),
            Addresses.POSITION_MANAGER,
            lower,
            upper,
            bytes32(c.tokenId)
        );

        assertGt(viaPeriphery, 0, "the periphery holds a live position");
        assertEq(viaPool, viaPeriphery, "and the pool records the same liquidity under the tokenId salt");
        // Ties the convention to the core's OWN read: the two assertions above would still hold
        // if `_marks` looked the position up under the wrong salt, because they never go through
        // it. Under that mutation `navLP(id)` marks a live position at nothing.
        assertGt(core.navLP(id), 0, "and the core prices that same position rather than a phantom");
    }
}
