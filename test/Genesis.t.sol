// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {TokenizedStrategyBootstrap} from "./TokenizedStrategyBootstrap.sol";
import {Addresses} from "src/Addresses.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {MetaVifiFloatStrategy} from "src/MetaVifiFloatStrategy.sol";
import {ChainlinkRateSource} from "src/ChainlinkRateSource.sol";
import {IYearnFactory} from "src/interfaces/IYearnFactory.sol";
import {IYearnVault} from "src/interfaces/IYearnVault.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";

contract GenesisTest is TokenizedStrategyBootstrap {
    MetaVifi internal core;
    address internal rateSource;

    // The vpAMM opens with a zero LP fee and 60-tick spacing, the brief's parameters.
    uint24 internal constant VPAMM_FEE = 0;
    int24 internal constant VPAMM_TICK_SPACING = 60;

    // Genesis sizing: the float the LP funds, and the half of it committed to the vpAMM.
    uint256 internal constant GENESIS_FLOAT = 100_000e6;
    uint256 internal constant VPAMM_SEED = 50_000e6;

    // Every bit of Yearn v3.0.4's `Roles` flag — 14 members, so 2**14 - 1. The factory
    // records a role manager but grants it nothing, so genesis has to take the roles it
    // needs (add_strategy, max debt, debt, deposit limit) before the vault can be driven.
    uint256 internal constant ALL_VAULT_ROLES = 16383;

    // Derived off-chain from the pinned block's RAW Chainlink answer, NOT from the core:
    // NGN/USD latestRoundData().answer = 75018 at 8 dp, so O_R = 1e26 / 75018 =
    // 1333013410114905755951 (1,333.01 NGN per USD, which is the CBN NFEM window at that
    // date). sqrtPriceX96 = isqrt(price * 2**192) for each ordering, where v4's price is
    // amount1/amount0 in raw units and both legs are 18 dp:
    //   FT as currency0 -> price = RT/FT = USD per NGN  = 1e18/O_R
    //   RT as currency0 -> price = FT/RT = NGN per USD  = O_R/1e18
    // Pinning both means the price the core writes into v4 is checked against a number
    // computed by a different tool from the feed's own output, not against itself.
    uint160 internal constant SQRT_PRICE_FT_FIRST = 2170012944627837969021660482;
    uint160 internal constant SQRT_PRICE_RT_FIRST = 2892656355311842449838955230134;

    function setUp() public override {
        super.setUp();
        // First, before any other `new`: the etch target is this contract's nonce-2 CREATE
        // slot, so a deployment ahead of it lands on the address the singleton needs.
        _standUpTokenizedStrategy();
        rateSource = address(new ChainlinkRateSource(Addresses.NGN_USD_FEED));
        core = _deployCore();
        // lp stands in for the Task-9 float strategy, exactly as FloatTest binds it:
        // the vpAMM leg is seeded out of the float, so the float has to be fillable.
        core.setFloatStrategy(lp);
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
        return new MetaVifi(Addresses.USDC, Addresses.CNGN, rateSource, Addresses.POOL_MANAGER);
    }

    function _vpammId() internal view returns (PoolId) {
        (Currency c0, Currency c1, uint24 fee, int24 tickSpacing, IHooks hooks) = core.vpammKey();
        return
            PoolIdLibrary.toId(
                PoolKey({currency0: c0, currency1: c1, fee: fee, tickSpacing: tickSpacing, hooks: hooks})
            );
    }

    function _slot0() internal view returns (uint160 sqrtPriceX96, int24 tick) {
        (sqrtPriceX96, tick,,) = StateLibrary.getSlot0(IPoolManager(Addresses.POOL_MANAGER), _vpammId());
    }

    /// @dev DESIGN.md's genesis sequence, steps 1-5, driven end to end against the real
    /// rented stack: Yearn's v3.0.4 factory and vault, Uniswap v4's PoolManager and
    /// Chainlink's NGN/USD feed. The ssAMM leg (step 6, the Issuer seeding the book 1:1) is
    /// deliberately not driven here — it moved off Curve onto a v4 pool behind the ssAMM
    /// hook (D19/D22), reached through `ViFiFactory.createCurrency`/`seedCurrency` rather
    /// than through this core directly, and `Factory.t.sol`'s
    /// `test_seedCurrency_givesTheIssuerGenesisGuarantorShares` already proves S_G > 0 from
    /// birth and reserve value parity on that path. Standing up a `ViFiFactory` and hook
    /// here too, just to re-run that proof against a vault-funded float, would test the
    /// same claim twice; this test's own subject is the vault-driven float and the vpAMM,
    /// so it ends on the two invariants that are actually its own.
    ///
    /// The vault is driven, not just deployed. Steps 2-4 are what make the design's central
    /// claim testable — that a rented ERC-4626 allocator can fund the core's float without
    /// the core giving up custody — so the money reaches A_U the way an operator would send
    /// it (add_strategy, a debt cap, an LP deposit, update_debt), not by calling the
    /// strategy directly.
    ///
    /// Both invariants below were checked by mutation, not by reasoning — DESIGN.md's
    /// milestone-1 Result table records which source edit fails which one. They are that
    /// table's I and III: the rows it numbers II and IV belonged to the Curve harness and
    /// went with it (D19), and the two mutation rows behind them name code this tree no
    /// longer has. `S_G > 0` from birth moved to
    /// `test_seedCurrency_givesTheIssuerGenesisGuarantorShares` rather than lapsing.
    function test_genesis_endToEnd() public {
        // 1: FT, RT and the core, bound to the Chainlink feed at construction. A fresh core,
        // not setUp's: setUp binds `lp` as the float strategy and that binding is once-only.
        MetaVifi genesisCore = _deployCore();

        // 2: the vault, the strategy, and the bind between them. The bind must land here,
        // between the strategy existing and the first update_debt — the float pair is
        // gated, so without it step 4 reverts NotFloatStrategy.
        IYearnVault vault = IYearnVault(
            IYearnFactory(Addresses.YEARN_FACTORY)
                .deploy_new_vault(Addresses.USDC, "POC USDC", "pocUSDC", address(this), 7 days)
        );
        MetaVifiFloatStrategy strategy = new MetaVifiFloatStrategy(genesisCore);
        genesisCore.setFloatStrategy(address(strategy));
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
        // the money would pass the line above and fail this one. This is D9 — the core, not
        // the vault, custodies the dollars.
        assertEq(IERC20(Addresses.USDC).balanceOf(address(genesisCore)), GENESIS_FLOAT, "the core custodies the USDC");

        // 5: the vpAMM opens at P_R = O_R and is seeded out of the float.
        genesisCore.openVpammPool(VPAMM_FEE, VPAMM_TICK_SPACING);
        uint128 liq = genesisCore.seedVpamm(VPAMM_SEED);
        assertGt(liq, 0, "vpAMM seeded");

        // 6: the two genesis invariants this test proves.
        emit log_named_uint("I  rho (NGN per USD, WAD)", genesisCore.rho());
        emit log_named_uint("I  O_R (NGN per USD, WAD)", genesisCore.oR());
        emit log_named_uint("II nav() (USDC 6dp)", genesisCore.nav());
        emit log_named_uint("II   A_U", genesisCore.aU());
        emit log_named_uint("II   NAV_LP", genesisCore.navLP());

        // I on its own does NOT pin the pool's orientation: flipping BOTH the branch in
        // _sqrtPriceX96FromOr and the one in rho() leaves this equality exactly intact, and
        // the pool then quotes the reciprocal. Measured. What rejects that upside-down pool
        // from THIS test is II, two lines down — the inverted price strands one leg at
        // mint, so NAV_LP marks 25,000.014069 instead of 50,000 and conservation breaks.
        // The direct rejection lives in test_genesis_vpammOpensAtPrEqualsOr's off-chain
        // sqrt price and tick sign.
        assertApproxEqRel(genesisCore.rho(), genesisCore.oR(), 1e15, "I: P_R = O_R");
        // NOT assertEq(nav(), aU() + navLP()) — nav() is *defined* as that sum, so that
        // form cannot fail. This is conservation instead: the float that entered genesis is
        // still accounted for, now split between what stayed liquid and what became the
        // position. The superseded par-sum mark read 150k here.
        assertApproxEqRel(genesisCore.nav(), GENESIS_FLOAT, 1e15, "II: nav conserved across genesis");
        assertLe(genesisCore.nav(), GENESIS_FLOAT, "II: and rounding never invents value");
    }

    /// @dev The headline vpAMM assertion: the pool opens at the oracle rate, so the price
    /// the core reads back out of Uniswap agrees with the price it put in.
    ///
    /// P_R == O_R on its own is a WEAK check, and deliberately not the only one here:
    /// _sqrtPriceX96FromOr() and rho() branch on the same ftIsCurrency0, so flipping BOTH
    /// branches leaves the equality intact while the pool quotes the reciprocal — a pool
    /// that works perfectly and is upside down. The two assertions after it are what
    /// actually pin the orientation, and neither is derived from the core:
    ///   1. the stored sqrtPriceX96 against a constant computed off-chain from the feed's
    ///      own raw answer, and
    ///   2. the sign of the pool's tick against the FT/RT address ordering read directly
    ///      off the two token contracts.
    function test_genesis_vpammOpensAtPrEqualsOr() public {
        _fillFloat(100_000e6);

        core.openVpammPool(VPAMM_FEE, VPAMM_TICK_SPACING);
        uint128 liq = core.seedVpamm(50_000e6);

        assertGt(liq, 0, "position minted");
        assertApproxEqRel(core.rho(), core.oR(), 1e15, "rho = O_R at genesis");
        assertEq(core.aU(), 50_000e6, "float reduced by what was deployed");

        // Ordering read off the tokens themselves, never off the core's stored flag.
        bool ftFirst = address(core.ft()) < address(core.rt());
        assertEq(core.ftIsCurrency0(), ftFirst, "currency0 discovered, not assumed");

        (uint160 sqrtPriceX96, int24 tick) = _slot0();
        emit log_named_uint("O_R (NGN per USD, WAD)", core.oR());
        emit log_named_uint("rho (NGN per USD, WAD)", core.rho());
        emit log_named_uint("sqrtPriceX96", sqrtPriceX96);
        emit log_named_int("tick", tick);
        emit log_named_uint("liquidity", liq);
        emit log_named_uint("navLP() (USDC 6dp)", core.navLP());

        assertEq(
            sqrtPriceX96,
            ftFirst ? SQRT_PRICE_FT_FIRST : SQRT_PRICE_RT_FIRST,
            "pool opened at the independently derived sqrt price"
        );
        // FT is NGN and RT is USD, so one NGN buys far less than one USD. v4's price is
        // amount1/amount0: with FT as currency0 that ratio is ~1/1333 and the tick must be
        // negative; with RT as currency0 it is ~1333 and the tick must be positive. An
        // inverted price passes P_R == O_R but lands on the wrong side of zero here.
        if (ftFirst) {
            assertLt(tick, 0, "FT is currency0: pool quotes USD per NGN, so tick < 0");
        } else {
            assertGt(tick, 0, "RT is currency0: pool quotes NGN per USD, so tick > 0");
        }
    }

    /// @dev The other half of the ordering logic. Which token becomes currency0 is a
    /// property of the core's own address — FT and RT are CREATEd by its constructor — so
    /// the fixture's core takes one branch and leaves the other entirely unexecuted: the
    /// reciprocal sqrt price, rho()'s 1e36/raw inversion, and navLP()'s swapped legs.
    ///
    /// WHICH branch the fixture takes is not stable. It is a function of this contract's
    /// deployment nonces, and it flipped from RT-first to FT-first the moment setUp gained
    /// the TokenizedStrategy stand-up. So this test does not name a fixed side: it deploys
    /// cores until it finds one ordered the OPPOSITE way to the fixture's, which keeps both
    /// branches covered whichever way setUp happens to land. Currency ordering is precisely
    /// where a wrong pool is indistinguishable from a right one at a glance.
    function test_genesis_vpammOpensAtPrEqualsOr_theOtherCurrencyOrdering() public {
        bool wantFtFirst = !(address(core.ft()) < address(core.rt()));

        MetaVifi alt;
        bool found;
        for (uint256 i = 0; i < 64 && !found; i++) {
            alt = _deployCore();
            found = (address(alt.ft()) < address(alt.rt())) == wantFtFirst;
        }
        assertTrue(found, "no oppositely-ordered core in 64 deployments");

        alt.setFloatStrategy(lp);
        fundUSDC(lp, GENESIS_FLOAT);
        vm.startPrank(lp);
        IERC20(Addresses.USDC).approve(address(alt), GENESIS_FLOAT);
        alt.putFloat(GENESIS_FLOAT);
        vm.stopPrank();

        alt.openVpammPool(VPAMM_FEE, VPAMM_TICK_SPACING);
        uint128 liq = alt.seedVpamm(VPAMM_SEED);

        (Currency c0, Currency c1, uint24 fee, int24 tickSpacing, IHooks hooks) = alt.vpammKey();
        assertEq(
            Currency.unwrap(c0),
            wantFtFirst ? address(alt.ft()) : address(alt.rt()),
            "currency0 is the leg this core's addresses sort first"
        );
        assertEq(alt.ftIsCurrency0(), wantFtFirst, "flag agrees with the key");

        (uint160 sqrtPriceX96, int24 tick,,) = StateLibrary.getSlot0(
            IPoolManager(Addresses.POOL_MANAGER),
            PoolIdLibrary.toId(
                PoolKey({currency0: c0, currency1: c1, fee: fee, tickSpacing: tickSpacing, hooks: hooks})
            )
        );
        emit log_named_uint("alt sqrtPriceX96", sqrtPriceX96);
        emit log_named_int("alt tick", tick);
        emit log_named_uint("alt rho", alt.rho());

        assertGt(liq, 0, "position minted");
        assertEq(
            sqrtPriceX96,
            wantFtFirst ? SQRT_PRICE_FT_FIRST : SQRT_PRICE_RT_FIRST,
            "this ordering's sqrt price, derived off-chain from the feed's raw answer"
        );
        // FT is NGN and RT is USD, so one NGN buys far less than one USD: with FT as
        // currency0 the amount1/amount0 ratio is ~1/1333 and the tick must be negative,
        // and with RT as currency0 it is ~1333 and the tick must be positive.
        if (wantFtFirst) {
            assertLt(tick, 0, "FT as currency0 quotes USD per NGN, so the tick is negative");
        } else {
            assertGt(tick, 0, "RT as currency0 quotes NGN per USD, so the tick is positive");
        }
        assertApproxEqRel(alt.rho(), alt.oR(), 1e15, "rho = O_R through the other read");
        assertApproxEqRel(alt.navLP(), VPAMM_SEED, 1e9, "navLP marks the same either way up");
    }

    /// @dev The custody claim: the PoolManager ends up holding both legs, and the core
    /// keeps only rounding dust. This is the assertion that fails loudly if the price is
    /// inverted — getLiquidityForAmounts takes the min of the two legs, so a pool priced
    /// the wrong way up consumes one leg and strands the other almost entirely, while
    /// still minting a nonzero position and still reading P_R == O_R.
    function test_seedVpamm_deploysBothLegsIntoThePool() public {
        _fillFloat(100_000e6);
        core.openVpammPool(VPAMM_FEE, VPAMM_TICK_SPACING);

        uint256 rtLeg = 50_000e6 * 1e12; // USDC 6dp -> WAD
        uint256 ftLeg = (rtLeg * core.oR()) / 1e18;

        core.seedVpamm(50_000e6);

        IERC20 ftToken = IERC20(address(core.ft()));
        IERC20 rtToken = IERC20(address(core.rt()));
        emit log_named_uint("FT minted", ftLeg);
        emit log_named_uint("FT taken by PoolManager", ftToken.balanceOf(Addresses.POOL_MANAGER));
        emit log_named_uint("FT stranded on core", ftToken.balanceOf(address(core)));
        emit log_named_uint("RT minted", rtLeg);
        emit log_named_uint("RT taken by PoolManager", rtToken.balanceOf(Addresses.POOL_MANAGER));
        emit log_named_uint("RT stranded on core", rtToken.balanceOf(address(core)));

        // 1e-9 relative: full-range liquidity is limited by whichever leg rounds short,
        // so one side is exact and the other is a handful of wei light. An inverted pool
        // would strand ~100% of a leg, not a billionth of one.
        assertApproxEqRel(ftToken.balanceOf(Addresses.POOL_MANAGER), ftLeg, 1e9, "FT leg deployed");
        assertApproxEqRel(rtToken.balanceOf(Addresses.POOL_MANAGER), rtLeg, 1e9, "RT leg deployed");
        assertEq(ftToken.totalSupply(), ftLeg, "no FT minted beyond the leg");
        assertEq(rtToken.totalSupply(), rtLeg, "no RT minted beyond the leg");
        // The USDC never moves: seedVpamm converts float into position value on the ledger,
        // so the core still custodies every dollar the strategy put in.
        assertEq(IERC20(Addresses.USDC).balanceOf(address(core)), 100_000e6, "USDC stays custodied");
    }

    /// @dev Invariant III, nav = A_U + NAV_LP, with NAV_LP marked per core-maths section 3
    /// Definition 4. The float that entered genesis is still accounted for, split between
    /// what stayed liquid and what became the position.
    ///
    /// This can fail: NAV_LP is priced off the position's live liquidity, never booked at
    /// cost, so a settlement that stranded a leg, or a mis-ordered mark, shows up as nav
    /// below its opening value. The superseded formula (`rtAmt + ftAmt/P_R`, each leg at
    /// par) read exactly 2x here and reported 150k.
    ///
    /// It does NOT reject an inverted rho, and an earlier version of this docstring wrongly
    /// claimed it did. D carries rho in it, so inverting rho shifts the value from V_R onto
    /// V_F and navLP() returns the same 49999999999. Lemma 1 in
    /// test_marksExhaustTheBaseAndSplitTheSliceEvenly is what catches inversion.
    function test_genesis_navLP_equalsTheFloatDeployed() public {
        _fillFloat(100_000e6);
        core.openVpammPool(VPAMM_FEE, VPAMM_TICK_SPACING);

        uint256 navBefore = core.nav();
        assertEq(navBefore, 100_000e6, "nav is the float alone before anything is deployed");

        core.seedVpamm(50_000e6);

        emit log_named_uint("A_U after seeding", core.aU());
        emit log_named_uint("NAV_LP", core.navLP());
        emit log_named_uint("nav()", core.nav());
        emit log_named_uint("D (Definition 4)", core.dMark());

        assertEq(core.aU(), 50_000e6, "the float fell by exactly what was deployed");
        assertApproxEqRel(core.navLP(), 50_000e6, 1e9, "the deployed float reappears as NAV_LP");
        assertApproxEqRel(core.nav(), navBefore, 1e9, "III: nav conserved across the deployment");
        assertLe(core.nav(), navBefore, "rounding never invents value");
    }

    /// @dev Definition 4's own stated requirement: the marks jointly exhaust exactly S_R —
    /// no value invented, none lost. This is also where D's shape is pinned, by three
    /// assertions that each reject a different wrong D.
    ///
    /// What exhaustion alone cannot do is detect a wrong rho: the identity
    /// `V_F(S_F) + V_R(S_R) = S_R` holds algebraically for ANY rho, because D carries
    /// S_F/S_R in it. The sqrt-price and tick-sign assertions above are what pin rho, and
    /// Lemma 1 below is what rejects inverting it.
    function test_marksExhaustTheBaseAndSplitTheSliceEvenly() public {
        _fillFloat(100_000e6);
        core.openVpammPool(VPAMM_FEE, VPAMM_TICK_SPACING);
        core.seedVpamm(50_000e6);

        uint256 sF = IERC20(address(core.ft())).totalSupply();
        uint256 sR = IERC20(address(core.rt())).totalSupply();
        uint256 marked = core.vF(sF) + core.vR(sR);
        emit log_named_uint("V_F(S_F) + V_R(S_R)", marked);
        emit log_named_uint("S_R", sR);

        // Both legs mint at O_R, so the supply ratio S_F/S_R is exactly O_R and D's first
        // term is separable from its second. Exact, and the sharpest of the three: a D
        // built from the POOL's reserve ratio instead of the supply ratio misses by 2,643
        // wei, and the collapsed `2 * rho` misses by 1.
        assertEq(core.dMark(), core.oR() + core.rho(), "D's first term is the supply ratio, not a second rho");

        // Exhaustion amplifies a D error by S_R/D ~ 18.75x, which is what gives these two
        // teeth. `2 * rho` puts the sum 18 wei ABOVE S_R and trips the assertLe; a
        // pool-reserve first term drifts 49,569 wei low and trips the assertApproxEqAbs
        // (it stays under S_R, so the assertLe would let it through).
        assertLe(marked, sR, "the marks never invent value");
        assertApproxEqAbs(marked, sR, 2, "the marks exhaust the base");

        // Lemma 1: at the balanced slice each leg is worth Y_F/D.
        uint256 rtLeg = 50_000e6 * 1e12;
        uint256 ftLeg = (rtLeg * core.oR()) / 1e18;
        emit log_named_uint("V_R(X_R)", core.vR(rtLeg));
        emit log_named_uint("V_F(Y_F)", core.vF(ftLeg));
        assertApproxEqRel(core.vR(rtLeg), core.vF(ftLeg), 1e9, "Lemma 1: the two legs mark equal");
        assertApproxEqRel(core.vR(rtLeg), 25_000e6 * 1e12, 1e9, "each leg is half the slice");
    }

    /// @dev Minting outside the pool must leave the position's mark alone. `split` mints
    /// both legs at O_R, which is the ratio the supplies already sit in, so S_F/S_R does
    /// not move and NAV_LP must not either. This is the Z_R > 0 state PLAN Task 11 reaches.
    ///
    /// This test earns NO credit for pinning D's shape, and an earlier docstring wrongly
    /// claimed it did: an outside split moves neither the supply ratio nor the pool's
    /// reserves, so a supply-based D and a pool-reserve D are both unchanged by it and
    /// `dMark() == dBefore` passes either way. That credit belongs to the assertions in
    /// test_marksExhaustTheBaseAndSplitTheSliceEvenly. What this one does catch is a D or
    /// a mark that reads a raw token balance, which an outside mint would move.
    function test_navLP_unmovedByMintingOutsideThePool() public {
        _fillFloat(100_000e6);
        core.openVpammPool(VPAMM_FEE, VPAMM_TICK_SPACING);
        core.seedVpamm(50_000e6);

        uint256 navLpBefore = core.navLP();
        uint256 dBefore = core.dMark();

        fundUSDC(issuer, 10_000e6);
        vm.startPrank(issuer);
        IERC20(Addresses.USDC).approve(address(core), 10_000e6);
        core.split(10_000e6, issuer);
        vm.stopPrank();

        assertGt(IERC20(address(core.rt())).totalSupply(), 50_000e6 * 1e12, "Z_R > 0 now");
        assertEq(core.dMark(), dBefore, "a split at O_R leaves D where it was");
        emit log_named_uint("D after the outside split", core.dMark());
        assertEq(core.navLP(), navLpBefore, "the position's mark is untouched by outside supply");
        // One unit of USDC's 6dp short, and NOT because the marks round down — dMark()
        // floors the denominator, which biases them UP by at most ~19 wei. That bias is
        // ~5.3e10x below the 1e12 granularity of the final floor to 6 dp, which is what
        // actually takes the last unit off. See navLP()'s bound in MetaVifi.sol.
        assertLe(core.nav(), 100_000e6, "rounding never invents value");
        assertApproxEqAbs(core.nav(), 100_000e6, 1, "III still holds with supply outside the pool");
    }

    /// @dev Both no-position states are real and must not revert: nav() has to be readable
    /// from birth, and _fullRange() divides by tickSpacing, which is zero before the pool
    /// key is set.
    function test_navLP_isZeroBeforeThePositionExists() public {
        _fillFloat(1_000e6);
        assertEq(core.navLP(), 0, "no pool: nothing booked");
        assertEq(core.nav(), 1_000e6, "nav is the float alone");

        core.openVpammPool(VPAMM_FEE, VPAMM_TICK_SPACING);
        assertEq(core.navLP(), 0, "pool open, nothing deployed");
        assertEq(core.nav(), 1_000e6, "nav unchanged by opening a pool");
    }

    /// @dev seedVpamm is deliberately NOT once-only: topping the position up later is a
    /// legitimate operation in a way that re-pointing a pool is not.
    function test_seedVpamm_addsToTheSamePositionWhenCalledAgain() public {
        _fillFloat(100_000e6);
        core.openVpammPool(VPAMM_FEE, VPAMM_TICK_SPACING);

        uint128 first = core.seedVpamm(40_000e6);
        uint256 navAfterFirst = core.navLP();
        uint128 second = core.seedVpamm(40_000e6);

        assertGt(first, 0, "first seed minted liquidity");
        assertEq(core.aU(), 20_000e6, "both draws came out of the float");
        // Adding liquidity does not move the price, so an identical second deployment must
        // mint identical liquidity and double the marked value.
        assertEq(second, first, "an equal second deployment mints equal liquidity");
        assertApproxEqRel(core.navLP(), 2 * navAfterFirst, 1e9, "the second deployment is marked too");
        assertApproxEqRel(core.navLP(), 80_000e6, 1e9, "both deployments together mark at what they cost");
    }

    /// @dev vpammKey is what rho(), navLP() and nav() price the book off, so an arbitrary
    /// caller must not be able to point it at a pool of their choosing. Same shape as
    /// setFloatStrategy's deployer-only gate.
    function test_openVpammPool_revertsIfNotDeployer() public {
        vm.prank(issuer);
        vm.expectRevert(MetaVifi.NotDeployer.selector);
        core.openVpammPool(VPAMM_FEE, VPAMM_TICK_SPACING);
    }

    function test_openVpammPool_revertsIfAlreadySet() public {
        core.openVpammPool(VPAMM_FEE, VPAMM_TICK_SPACING);
        vm.expectRevert(MetaVifi.VpammPoolAlreadySet.selector);
        core.openVpammPool(VPAMM_FEE, VPAMM_TICK_SPACING);
    }

    function test_seedVpamm_revertsIfNotDeployer() public {
        _fillFloat(100_000e6);
        core.openVpammPool(VPAMM_FEE, VPAMM_TICK_SPACING);
        vm.prank(issuer);
        vm.expectRevert(MetaVifi.NotDeployer.selector);
        core.seedVpamm(50_000e6);
    }

    /// @dev The float is the only source seedVpamm may draw on, so it is bounded by the
    /// same maxDraw() ceiling drawFloat is.
    function test_seedVpamm_revertsIfExceedsMaxDraw() public {
        _fillFloat(100_000e6);
        core.openVpammPool(VPAMM_FEE, VPAMM_TICK_SPACING);
        vm.expectRevert(abi.encodeWithSelector(MetaVifi.DrawExceedsMax.selector, 100_001e6, 100_000e6));
        core.seedVpamm(100_001e6);
    }

    /// @dev unlockCallback moves the core's tokens with no deployer gate — it is only safe
    /// because v4 has already taken the lock before calling back. Anyone else calling it
    /// directly would be doing so with no lock and no deltas to settle.
    function test_unlockCallback_revertsIfNotPoolManager() public {
        vm.expectRevert(MetaVifi.NotPoolManager.selector);
        core.unlockCallback(abi.encode(uint256(1), uint256(1)));
    }
}
