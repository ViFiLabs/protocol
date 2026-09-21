// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ForkFixture} from "./ForkFixture.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {ViFiFactory} from "src/ViFiFactory.sol";
import {SSAMMHook} from "src/SSAMMHook.sol";
import {GenesisMath} from "src/GenesisMath.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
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

/// @notice Genesis end to end on the factory path, plus
/// the Definition 4 marks and the nav accounting that hang off a registered currency.
/// @dev v4-core's `Currency` is aliased to `V4Currency` for the same reason it is in
/// `MetaVifi.sol`: `MetaVifi.Currency` is the registry entry, and both types appear below.
contract GenesisTest is ForkFixture {
    MetaVifi internal metaVifi;
    ViFiFactory internal factory;
    SSAMMHook internal hook;
    address internal rateSource;

    // The vpAMM opens with a zero LP fee and 60-tick spacing.
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    // Registration-fixed at construction.
    uint256 internal constant SSAMM_A = 1_000;
    uint256 internal constant SSAMM_FEE = 0;

    // Genesis sizing: the float the LP funds, the provision the end-to-end test
    // constructs with, and the buffer fraction zeta that decides how much of it is drawn.
    /// @dev ABOVE `PROVISION` BY THE BUFFER FLOOR, which is what makes this genesis fundable at
    /// all. `MetaVifi.deployableFloat()` holds back `navL() / 100` (canon's OQ-4 hardcoded
    /// minimum, `mechanism-mechanics/vault.md` Layer 2), and before any currency exists `navL()`
    /// IS this float -- so a float seeded at exactly the provision refuses its own genesis.
    /// `p + p / 99` is the smallest seed whose deployable slice is exactly `p`, which keeps
    /// `PROVISION` below meaning what it meant before the floor landed.
    uint256 internal constant GENESIS_FLOAT = PROVISION + PROVISION / 99;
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

    // The vpAMM opens at the PARALLEL price, so these are computed off-chain from PREMIUM
    // alone -- not from O_R -- independently
    // (Python's math.isqrt over the same mulDiv-then-sqrt shape), not through the
    // factory's own `_sqrtPriceX96`. v4's price is amount1/amount0 in raw units and both
    // legs are 18 dp, so sqrtPriceX96 = isqrt(price * 2**192), where
    //   FT as currency0 -> price = RT/FT = 1/I_R  (below 1, so the tick is negative)
    //   RT as currency0 -> price = FT/RT = I_R    (above 1, so the tick is positive)
    uint160 internal constant SQRT_PRICE_FT_FIRST = 9704592912484665552187195361;
    uint160 internal constant SQRT_PRICE_RT_FIRST = 646817624602406459256480150321;

    function setUp() public override {
        super.setUp();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED, ORACLE_MAX_AGE));
        metaVifi = _deployCore();
        // lp stands in for the Task-9 float strategy, exactly as FloatTest binds it:
        // the provision is drawn out of the float, so the float has to be fillable.
        metaVifi.setVault(lp);
        factory = new ViFiFactory(metaVifi, MAX_GAMMA);
        metaVifi.setFactory(address(factory));
    }

    /// @dev Fills the float to `amount` through the bound strategy, which is the only
    /// route into aU.
    function _fillFloat(uint256 amount) internal {
        fundUSDC(lp, amount);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(metaVifi), amount);
        metaVifi.putFloat(amount);
        vm.stopPrank();
    }

    function _deployCore() internal returns (MetaVifi) {
        return _deployGovernedCore(RR_MAX);
    }

    /// @dev One mined hook per currency: `BaseCustomCurve` binds a single `PoolKey`, so the
    /// second and later currencies here cannot reuse the first's. Mining inside the params
    /// builder is what keeps every call site -- including the 16-deep ordering probe below --
    /// correct without repeating the mine at each of them. NOT `view` any more, because a mine
    /// deploys.
    function _params(string memory code, uint256 provision) internal returns (ViFiFactory.CurrencyParams memory) {
        hook = _deployHookFor(SSAMM_A);
        return ViFiFactory.CurrencyParams({
            code: code,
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
        });
    }

    function _createNgn() internal returns (bytes32) {
        return factory.createCurrency(_params("NGN", PROVISION));
    }

    /// @dev Definition 10's construction for `id`, recomputed from the registered
    /// parameters and the FROZEN `genesisOr` the registry recorded -- the same inputs
    /// `createCurrency` used, not a live re-read.
    function _genesisOf(bytes32 id) internal view returns (GenesisMath.Genesis memory) {
        MetaVifi.Currency memory c = metaVifi.currency(id);
        return GenesisMath.construct(c.provision * 1e12, c.genesisOr, c.premium, c.buffer);
    }

    /// @dev V_F/V_R on a registered currency, WAD -- core-maths section 3 Definition 4.
    /// Written out here rather than called on the core: `MetaVifi` exposes no `vF`/`vR` at
    /// all, and a
    /// test that asked the contract for the formula it is checking would agree with it
    /// however wrong it was.
    function _vF(bytes32 id, uint256 fAmt) internal view returns (uint256) {
        return Math.mulDiv(fAmt, 1e18, _dMark(metaVifi, id));
    }

    function _vR(bytes32 id, uint256 rAmt) internal view returns (uint256) {
        return Math.mulDiv(rAmt, _rho(metaVifi, id), _dMark(metaVifi, id));
    }

    /// @dev `_vF` floored to USDC's 6 dp, for the navL()-conservation checks below -- navL()
    /// is itself 6 dp, so comparing against it needs the same floor.
    function _markFiat(bytes32 id, uint256 fAmt) internal view returns (uint256) {
        return _vF(id, fAmt) / 1e12;
    }

    function test_genesis_vpammOpensAtTheParallelPriceInBothOrderings() public {
        _fillFloat(GENESIS_FLOAT);

        bytes32 ftFirstId;
        bytes32 rtFirstId;
        bool haveFtFirst;
        bool haveRtFirst;
        for (uint256 i = 0; i < 16 && !(haveFtFirst && haveRtFirst); i++) {
            bytes32 id = factory.createCurrency(_params(string.concat("P", vm.toString(i)), PROBE_PROVISION));
            if (metaVifi.currency(id).ftIsCurrency0) {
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
        assertEq(metaVifi.navLP(ftFirstId), metaVifi.navLP(rtFirstId), "the position marks the same either way up");
    }

    /// @dev The per-ordering half of the assertion above, so both branches are checked by
    /// the same code rather than by two hand-written copies that could drift.
    function _assertOpensAtTheParallelPrice(bytes32 id, bool ftFirst) internal {
        MetaVifi.Currency memory c = metaVifi.currency(id);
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
        emit log_named_uint("rho(id)", _rho(metaVifi, id));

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
        assertApproxEqRel(_rho(metaVifi, id), PREMIUM, 1e15, "rho = I_R through this ordering's read");
    }

    /// @dev Invariant III on its own, driven directly against `metaVifi` rather than through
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
        assertEq(metaVifi.navL(), GENESIS_FLOAT, "nav is the float alone before any currency exists");

        bytes32 id = _createNgn();
        GenesisMath.Genesis memory g = _genesisOf(id);
        uint256 issuerLeg = _markFiat(id, g.wF);

        emit log_named_uint("A_U after the construction", metaVifi.aU());
        emit log_named_uint("navLP(id)", metaVifi.navLP(id));
        emit log_named_uint("navL()", metaVifi.navL());
        emit log_named_uint("V_F(W_F), the Issuer's leg", issuerLeg);

        assertEq(
            metaVifi.aU(),
            GENESIS_FLOAT - (g.xR + g.cU) / 1e12,
            "the float fell by the WHOLE provision: the (1-zeta) mint leg plus the zeta buffer"
        );
        assertEq(_cU(metaVifi, id), g.cU / 1e12, "the buffer left A_U for the purse rather than staying in it");
        assertEq(metaVifi.currency(id).hU, 0, "and passed through the hub without resting there (Definition 10)");
        assertGt(metaVifi.navLP(id), 0, "the draw reappears as a marked position");
        assertApproxEqAbs(
            metaVifi.navL() + issuerLeg, GENESIS_FLOAT, 3, "III: navL() plus the Issuer's leg conserves the float"
        );
        assertLe(metaVifi.navL() + issuerLeg, GENESIS_FLOAT, "III: and rounding never invents value");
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
    /// `X_R` in dollar terms -- that stronger claim holds only under a uniform
    /// O_R, where `D` collapses to `2*rho` and the premium is the official rate itself.
    /// Under the corrected parallel price `D = O_R + I_R`, and with `I_R` a small fraction
    /// of `O_R` by design, the position's whole mark is a correspondingly small slice of
    /// the (1-zeta) draw -- see `test_genesis_navAcrossAConstruction`'s own measured
    /// numbers for how small.
    function test_marksExhaustTheBaseAndSplitTheSliceEvenly() public {
        _fillFloat(GENESIS_FLOAT);
        bytes32 id = _createNgn();
        MetaVifi.Currency memory c = metaVifi.currency(id);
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
        assertApproxEqRel(2 * _vR(id, g.xR), metaVifi.navLP(id) * 1e12, 1e9, "navLP(id) is twice either leg's mark");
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
        MetaVifi.Currency memory c = metaVifi.currency(id);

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
        assertGt(metaVifi.navLP(id), 0, "and the core prices that same position rather than a phantom");
    }
}
