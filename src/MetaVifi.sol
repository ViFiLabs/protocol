// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {TickMath} from "v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {TransientStateLibrary} from "v4-core/src/libraries/TransientStateLibrary.sol";
import {LiquidityAmounts} from "v4-core/test/utils/LiquidityAmounts.sol";
import {FT} from "./FT.sol";
import {RT} from "./RT.sol";
import {IRateSource} from "./interfaces/IRateSource.sol";
import {ICurveNGFactory} from "./interfaces/ICurveNGFactory.sol";

/// @notice The irreducible ViFi surface: minting two legs against an oracle rate, the
/// float that backs them, and custody of both LP positions. Everything else the POC needs
/// is rented (DESIGN.md D4-D8). Burning is `recombine`, which is milestone 2: FT and RT
/// carry a core-gated `burn`, but nothing in this contract calls it yet.
contract MetaVifi is IUnlockCallback {
    using SafeERC20 for IERC20;
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using TransientStateLibrary for IPoolManager;

    /// @notice One currency's full registry entry (DESIGN-createCurrency.md D14).
    /// @dev provision/premium/buffer are registration parameters (Delta^gen_U, I_R, zeta),
    /// not ledger state — W_F is derived from them when needed, never stored (D13).
    /// @dev Named `Currency` per the plan's interface, which collides with v4-core's own
    /// `Currency` (a wrapped-address type this file already used for pool leg addresses) —
    /// that import is aliased to `V4Currency` throughout so this struct keeps its required
    /// name.
    struct Currency {
        FT ft;
        RT rt;
        IRateSource rateSource;
        PoolKey vpammKey;
        bool ftIsCurrency0;
        address ssammPool;
        address rwaFiat;
        address issuer;
        uint256 provision;
        uint256 premium;
        uint256 buffer;
    }

    error DrawExceedsMax(uint256 requested, uint256 max);
    error NotDeployer();
    error FloatStrategyAlreadySet();
    error ZeroFloatStrategy();
    error NotFloatStrategy();
    error SsammPoolAlreadySet();
    error VpammPoolAlreadySet();
    error NotPoolManager();
    error NotFactory();
    error FactoryAlreadySet();
    error ZeroFactory();
    error UnknownCurrency(bytes32 id);

    IERC20 public immutable usdc;
    IRateSource public immutable rateSource;
    FT public immutable ft;
    RT public immutable rt;

    uint256 internal constant USDC_TO_WAD = 1e12; // 6 dp -> 18 dp
    uint256 internal constant Q96 = 1 << 96;
    uint256 internal constant Q192 = 1 << 192;

    IERC20 public immutable cngn;
    address public immutable curveFactory;
    IPoolManager public immutable poolManager;

    address public immutable deployer;

    /// @notice aU <= usdc.balanceOf(address(this)) always. The two are EQUAL only until the
    /// first seedVpamm() or split(), whichever lands first — at genesis they are, and
    /// putFloat/drawFloat move both together. Each widens the gap from its own side:
    /// seedVpamm decrements aU while the USDC stays put (what it deploys into the pool is
    /// freshly minted FT and RT), and split moves USDC in without touching aU. So the raw
    /// balance is not a valid stand-in for the float, and a test that observes them equal
    /// has not established that it is one either.
    uint256 public aU; // the float, USDC 6 dp

    /// @notice The Yearn float strategy (Task 9), the only address allowed to call
    /// putFloat/drawFloat. Zero until setFloatStrategy binds it.
    address public floatStrategy;

    /// @notice The FT/cNGN Curve stableswap-ng pool. Zero until openSsammPool deploys it.
    /// @dev The pool is its own ERC-20 LP token (DESIGN.md D10), so this address is the
    /// entire G-book: no wrapper, no registry, no claim ledger.
    address public ssammPool;

    /// @notice Whether openSsammPool has run. Separate from `ssammPool != address(0)`
    /// because the pool address only exists after the factory returns: this is the flag
    /// that lets the effect precede the interaction rather than follow it.
    bool public ssammPoolOpened;

    /// @notice The RT/FT Uniswap v4 pool, no hook. Zero until openVpammPool initialises it.
    /// @dev The core holds the position itself (unlock -> modifyLiquidity, this contract as
    /// the position owner), which is what makes NAV_LP core-side rather than an NFT balance
    /// held somewhere else.
    PoolKey public vpammKey;

    /// @notice Whether FT sorted below RT, and so became v4's currency0.
    /// @dev v4 requires currency0 < currency1 by address. FT and RT are CREATEd by this
    /// contract's constructor, so which one sorts first is a property of the core's own
    /// address: discovered at openVpammPool, never assumed. Every price and amount read
    /// afterwards branches on this, and getting it backwards yields a pool that works
    /// perfectly while quoting the reciprocal.
    bool public ftIsCurrency0;

    /// @notice The registry (DESIGN-createCurrency.md D14): one MetaVifi custodies many
    /// currencies. Empty until ViFiFactory.registerCurrency writes one (Task 4) — added
    /// alongside the single-currency fields above, which stay until every construction
    /// path has migrated off them (Task 8).
    mapping(bytes32 => Currency) internal currencies;

    /// @notice Every registered currency id, in registration order. What nav() (Task 6)
    /// enumerates.
    bytes32[] public currencyIds;

    /// @notice ViFiFactory, the only address allowed to call registerCurrency (Task 4).
    /// Zero until setFactory binds it.
    address public factory;

    modifier onlyFloatStrategy() {
        if (msg.sender != floatStrategy) revert NotFloatStrategy();
        _;
    }

    /// @notice Gates registerCurrency (Task 4) to the bound ViFiFactory, the same way
    /// onlyFloatStrategy gates the float pair to the bound strategy.
    modifier onlyFactory() {
        if (msg.sender != factory) revert NotFactory();
        _;
    }

    constructor(address usdc_, address cngn_, address rateSource_, address curveFactory_, address poolManager_) {
        usdc = IERC20(usdc_);
        cngn = IERC20(cngn_);
        rateSource = IRateSource(rateSource_);
        curveFactory = curveFactory_;
        poolManager = IPoolManager(poolManager_);
        deployer = msg.sender;
        ft = new FT("ViFi NGN", "vNGN", address(this));
        rt = new RT("ViFi NGN Reserve", "rNGN", address(this));
    }

    /// @notice One-time binding of the float strategy. The core is constructed before
    /// the strategy exists (the strategy's constructor takes the core), so this can't be
    /// a constructor argument. Callable only by the deploying address, and only once —
    /// the float custodies real USDC, so nothing may re-point it afterward.
    function setFloatStrategy(address strategy) external {
        if (msg.sender != deployer) revert NotDeployer();
        if (floatStrategy != address(0)) revert FloatStrategyAlreadySet();
        if (strategy == address(0)) revert ZeroFloatStrategy();
        floatStrategy = strategy;
    }

    /// @notice One-time binding of the currency factory. Mirrors setFloatStrategy exactly:
    /// callable only by the deploying address, and only once — registerCurrency (Task 4)
    /// moves real USDC out of the float, so nothing may re-point it afterward.
    function setFactory(address factory_) external {
        if (msg.sender != deployer) revert NotDeployer();
        if (factory != address(0)) revert FactoryAlreadySet();
        if (factory_ == address(0)) revert ZeroFactory();
        factory = factory_;
    }

    /// @notice O_R, NGN per USD, WAD.
    function oR() public view returns (uint256) {
        return rateSource.rate();
    }

    /// @notice Splits USDC into the two legs at the live rate.
    /// @dev lambda is fixed at WAD for milestone 1: the funding rule that varies it is
    /// milestone 2 work, and pinning it keeps genesis closed-form.
    function split(uint256 usdcIn, address to) external returns (uint256 ftOut, uint256 rtOut) {
        usdc.safeTransferFrom(msg.sender, address(this), usdcIn);
        uint256 wad = usdcIn * USDC_TO_WAD;
        ftOut = (wad * oR()) / 1e18;
        rtOut = wad;
        ft.mint(to, ftOut);
        rt.mint(to, rtOut);
    }

    /// @notice Opens the FT/cNGN ssAMM leg as a Curve stableswap-ng pool. Callable only by
    /// the deploying address, and only once — everything downstream (milestone 2's ssAMM
    /// swap leg, the G-book's NAV) reads ssammPool, so nothing may repoint it afterward.
    /// @dev The pool IS the LP token (a Curve NG pool is its own ERC-20), so no book
    /// contract exists: the LP balance is canon S_G (DESIGN.md D10).
    /// @dev The once-only guard reads `ssammPoolOpened`, not `ssammPool`, because the pool
    /// address is the factory's return value and so cannot be written before the call. The
    /// flag can be, which is what keeps the effect ahead of the interaction. Nothing on
    /// this path is reachable by reentry — the factory does not call back and the gate is
    /// the deployer's — so this buys ordering, not a fix to a live hole.
    function openSsammPool(uint256 A, uint256 fee) external returns (address pool) {
        if (msg.sender != deployer) revert NotDeployer();
        if (ssammPoolOpened) revert SsammPoolAlreadySet();
        ssammPoolOpened = true;
        address[] memory coins = new address[](2);
        coins[0] = address(ft);
        coins[1] = address(cngn);
        uint8[] memory assetTypes = new uint8[](2);
        bytes4[] memory methodIds = new bytes4[](2);
        address[] memory oracles = new address[](2);
        pool = ICurveNGFactory(curveFactory)
            .deploy_plain_pool(
                "ViFi NGN/cNGN", "vNGN-cNGN", coins, A, fee, 20000000000, 866, 0, assetTypes, methodIds, oracles
            );
        ssammPool = pool;
    }

    /// @notice Opens the vpAMM leg as a vanilla full-range Uniswap v4 pool, RT against FT,
    /// no hook, initialised at O_R. Callable only by the deploying address, and only once:
    /// rho(), navLP() and nav() all read vpammKey, so a repointable key would let any address
    /// choose the price the core marks its own book at.
    /// @dev No hook is the point of the leg. The invariant the vpAMM needs at milestone 1 is
    /// that the core, not a position NFT, owns the liquidity — that is an unlock/callback
    /// property, not a hook one.
    function openVpammPool(uint24 fee, int24 tickSpacing) external {
        if (msg.sender != deployer) revert NotDeployer();
        if (V4Currency.unwrap(vpammKey.currency0) != address(0)) revert VpammPoolAlreadySet();
        (V4Currency c0, V4Currency c1) = address(rt) < address(ft)
            ? (V4Currency.wrap(address(rt)), V4Currency.wrap(address(ft)))
            : (V4Currency.wrap(address(ft)), V4Currency.wrap(address(rt)));
        ftIsCurrency0 = V4Currency.unwrap(c0) == address(ft);
        vpammKey =
            PoolKey({currency0: c0, currency1: c1, fee: fee, tickSpacing: tickSpacing, hooks: IHooks(address(0))});
        poolManager.initialize(vpammKey, _sqrtPriceX96FromOr());
    }

    /// @notice Pulls USDC from the float strategy into the float.
    function putFloat(uint256 amount) external onlyFloatStrategy {
        aU += amount;
        usdc.safeTransferFrom(msg.sender, address(this), amount);
    }

    /// @notice Returns USDC from the float to the float strategy, bounded by maxDraw().
    /// @dev No separate "committed" counter: when the core later deploys float into a
    /// position, seedVpamm decrements aU and the value reappears as NAV_LP, which is
    /// what keeps nav() = A_U + Sum NAV_LP conserved across a deployment.
    function drawFloat(uint256 amount) external onlyFloatStrategy {
        uint256 max = maxDraw();
        if (amount > max) revert DrawExceedsMax(amount, max);
        aU -= amount;
        usdc.safeTransfer(msg.sender, amount);
    }

    /// @notice Deploys `usdcFromFloat` of the float into the vpAMM as one full-range
    /// position owned by this contract.
    /// @dev Deployer-gated but deliberately NOT once-only: adding liquidity later is a
    /// legitimate operation in a way that re-pointing a pool is not, and every call is
    /// still bounded by maxDraw(), so it cannot deploy value the float does not hold.
    /// @dev aU falls by exactly what left the float and the same value reappears in
    /// navLP(), which is what keeps nav() = A_U + Sum NAV_LP conserved across a deployment.
    /// The two legs are one split unit per dollar, so the pair is marked at what it cost,
    /// not at twice it — see navLP().
    function seedVpamm(uint256 usdcFromFloat) external returns (uint128 liquidity) {
        if (msg.sender != deployer) revert NotDeployer();
        uint256 max = maxDraw();
        if (usdcFromFloat > max) revert DrawExceedsMax(usdcFromFloat, max);
        aU -= usdcFromFloat;
        uint256 wad = usdcFromFloat * USDC_TO_WAD;
        uint256 ftLeg = (wad * oR()) / 1e18; // the same split() uses, so the legs open at O_R
        uint256 rtLeg = wad;
        ft.mint(address(this), ftLeg);
        rt.mint(address(this), rtLeg);
        liquidity = abi.decode(poolManager.unlock(abi.encode(ftLeg, rtLeg)), (uint128));
    }

    /// @notice v4's settlement callback. Mints the full-range position and pays for it.
    /// @dev Only the PoolManager may call this: it is the one entry point that moves the
    /// core's tokens without a deployer gate, and it is only safe because v4 has already
    /// established a lock before calling back.
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        (uint256 ftLeg, uint256 rtLeg) = abi.decode(data, (uint256, uint256));
        (int24 lower, int24 upper) = _fullRange();
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(vpammKey.toId());
        uint128 liq = LiquidityAmounts.getLiquidityForAmounts(
            sqrtPriceX96,
            TickMath.getSqrtPriceAtTick(lower),
            TickMath.getSqrtPriceAtTick(upper),
            ftIsCurrency0 ? ftLeg : rtLeg,
            ftIsCurrency0 ? rtLeg : ftLeg
        );
        poolManager.modifyLiquidity(
            vpammKey,
            IPoolManager.ModifyLiquidityParams({
                tickLower: lower, tickUpper: upper, liquidityDelta: int256(uint256(liq)), salt: bytes32(0)
            }),
            ""
        );
        _settle(vpammKey.currency0);
        _settle(vpammKey.currency1);
        return abi.encode(liq);
    }

    /// @dev Pays whatever the position owes by syncing, transferring and settling. A
    /// currency the core does NOT owe is skipped rather than settled: v4 refuses to close
    /// the lock while any delta is nonzero, so paying the wrong currency here cannot pass
    /// silently — the untouched one still reverts the whole unlock.
    function _settle(V4Currency leg) internal {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed >= 0) return;
        poolManager.sync(leg);
        // forge-lint: disable-next-line(unsafe-typecast) , the early return above leaves owed strictly negative, so -owed is a positive int256 and every positive int256 fits in uint256
        IERC20(V4Currency.unwrap(leg)).safeTransfer(address(poolManager), uint256(-owed));
        poolManager.settle();
    }

    /// @dev The widest range the pool's tick spacing admits. Full-range is what makes the
    /// position a constant-product book over the whole price domain, so navLP() never has
    /// to reason about the position being out of range.
    function _fullRange() internal view returns (int24 lower, int24 upper) {
        int24 spacing = vpammKey.tickSpacing;
        lower = TickMath.minUsableTick(spacing);
        upper = TickMath.maxUsableTick(spacing);
    }

    /// @dev O_R as a v4 sqrt price. v4 encodes price as amount1/amount0 in RAW token units;
    /// FT and RT are both 18 dp, so the raw ratio IS the real one and no decimal correction
    /// is needed. Which way up it goes is the whole content of ftIsCurrency0: with FT as
    /// currency0 the pool quotes RT per FT (USD per NGN, 1/O_R), otherwise FT per RT (O_R).
    /// sqrt(x * 2^192) = sqrt(x) * 2^96; mulDiv carries the 512-bit intermediate, and the
    /// result of sqrt() on a uint256 is below 2^128, so the uint160 cast cannot truncate.
    function _sqrtPriceX96FromOr() internal view returns (uint160) {
        uint256 rate = oR();
        uint256 ratioX192 = ftIsCurrency0 ? Math.mulDiv(1e18, Q192, rate) : Math.mulDiv(rate, Q192, 1e18);
        return uint160(Math.sqrt(ratioX192));
    }

    /// @notice How much of the float may leave right now.
    function maxDraw() public view returns (uint256) {
        return aU;
    }

    /// @notice rho, the vpAMM's own ratio Y_F/X_R, read back out of the pool. NGN per USD
    /// in WAD.
    /// @dev NOT canon's P_R, which is the supply ratio S_F/S_R — that one is dMark()'s
    /// first term. This function was called pR() and is deliberately not, because the two
    /// coincide exactly while every token minted sits in the pool (Z_R = 0, so S_R = X_R
    /// and S_F = Y_F) and diverge the moment the pool is traded against. Milestone 2's
    /// funding rule prices that divergence, so a caller wiring it to the wrong one of the
    /// two gets a plausible number, no revert, and correct behaviour at genesis.
    /// @dev The pool's own price, not the oracle's: at genesis the two agree because
    /// openVpammPool initialised at O_R, and afterwards they are free to diverge.
    /// @dev sqrtPriceX96^2 is up to 2^320, so the squaring goes through mulDiv rather than
    /// a plain multiply; the two Q96 divisions leave price * 1e18.
    function rho() public view returns (uint256) {
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(vpammKey.toId());
        uint256 priceX96 = Math.mulDiv(sqrtPriceX96, sqrtPriceX96, Q96);
        uint256 raw = Math.mulDiv(priceX96, 1e18, Q96); // amount1 per amount0, WAD
        return ftIsCurrency0 ? (1e36 / raw) : raw;
    }

    /// @notice The booked value of the core's vpAMM position, USDC 6 dp.
    /// @dev Ledger-based, per canon: it reads the position's liquidity out of the
    /// PoolManager and values the two legs at the live price. It never reads a token
    /// balance, so a stray transfer into this contract cannot inflate it — and it is not
    /// booked at cost, so nav() = A_U + NAV_LP is a real reconciliation rather than a
    /// restatement of what seedVpamm subtracted.
    /// @dev The legs are marked with core-maths section 3 Definition 4, NOT valued at par
    /// and added: seedVpamm mints FT and RT as two legs of the SAME dollar, so pricing
    /// each at par double-counts and reads exactly 2x. Definition 4 is the unique linear
    /// family that is additive, exhausts exactly S_R, and prices R against F at the pool
    /// ratio; Corollary 1 gives the pool's mark as V_R(X_R) + V_F(Y_F), which by Lemma 1
    /// is two equal-valued legs.
    /// @dev NOT monotonically rounded down: dMark() floors the DENOMINATOR, which biases
    /// both marks up. The bias is bounded by magnitude rather than by construction — each
    /// of D's two terms floors by under 1 wei, so D is low by under 2 out of ~2.67e21, and
    /// a 2.5e22 mark is high by at most ~19 wei. The final floor to 6 dp has a granularity
    /// of 1e12 wei, about 5.3e10 times coarser, so the upward bias cannot reach the last
    /// digit returned. Measured: navLP() reads one 6-dp unit UNDER the float deployed.
    function navLP() public view returns (uint256) {
        if (V4Currency.unwrap(vpammKey.currency0) == address(0)) return 0; // no pool yet
        (int24 lower, int24 upper) = _fullRange();
        PoolId id = vpammKey.toId();
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(id);
        (uint128 liq,,) = poolManager.getPositionInfo(id, address(this), lower, upper, bytes32(0));
        if (liq == 0) return 0; // pool open, nothing deployed into it yet
        (uint256 amt0, uint256 amt1) = LiquidityAmounts.getAmountsForLiquidity(
            sqrtPriceX96, TickMath.getSqrtPriceAtTick(lower), TickMath.getSqrtPriceAtTick(upper), liq
        );
        (uint256 ftAmt, uint256 rtAmt) = ftIsCurrency0 ? (amt0, amt1) : (amt1, amt0);
        return (vR(rtAmt) + vF(ftAmt)) / USDC_TO_WAD;
    }

    /// @notice V_F, the mark on `fAmt` units of F, WAD. core-maths section 3 Definition 4.
    function vF(uint256 fAmt) public view returns (uint256) {
        return Math.mulDiv(fAmt, 1e18, dMark());
    }

    /// @notice V_R, the mark on `rAmt` units of R, WAD. core-maths section 3 Definition 4.
    /// @dev rho() is the pool ratio Y_F/X_R: the position is full-range, so the pool's
    /// marginal price and its reserve ratio are the same number.
    function vR(uint256 rAmt) public view returns (uint256) {
        return Math.mulDiv(rAmt, rho(), dMark());
    }

    /// @notice D from core-maths section 3 Definition 4, WAD: `S_F/S_R + Y_F/X_R`, the
    /// denominator both marks divide by.
    /// @dev The two terms are computed separately and NOT collapsed to `2 * rho`. They are
    /// distinct quantities: P_R = S_F/S_R is a supply ratio over the whole system, rho =
    /// Y_F/X_R is the pool's own ratio. They coincide only while every token ever minted
    /// sits in the pool — at genesis Z_R = 0, so S_R = X_R and S_F = Y_F. A swap moves rho
    /// without moving either supply, and from that point the collapsed form is wrong.
    function dMark() public view returns (uint256) {
        return Math.mulDiv(ft.totalSupply(), 1e18, rt.totalSupply()) + rho();
    }

    /// @notice nav = the float plus every booked position, USDC 6 dp.
    function nav() public view returns (uint256) {
        return aU + navLP();
    }

    /// @dev Reverts UnknownCurrency for an id registerCurrency (Task 4) has never written.
    /// ft is the sentinel: registration always deploys a fresh FT, so an entry's ft is zero
    /// if and only if nothing has been registered at that id.
    function _currency(bytes32 id) internal view returns (Currency storage c) {
        c = currencies[id];
        if (address(c.ft) == address(0)) revert UnknownCurrency(id);
    }

    /// @notice The full registry entry for `id`.
    function currency(bytes32 id) external view returns (Currency memory) {
        return _currency(id);
    }

    /// @notice P_R for a registered currency: the supply ratio S_F/S_R, WAD.
    /// @dev NOT rho(id) — see the singleton rho()'s @dev for why the two diverge once a
    /// currency's pool has been traded against.
    function pR(bytes32 id) public view returns (uint256) {
        Currency storage c = _currency(id);
        return Math.mulDiv(c.ft.totalSupply(), 1e18, c.rt.totalSupply());
    }

    /// @notice rho for a registered currency: the vpAMM's own ratio Y_F/X_R, WAD.
    /// @dev Mirrors the singleton rho() exactly, reading the registry entry's own
    /// vpammKey/ftIsCurrency0 instead of the single-currency storage.
    function rho(bytes32 id) public view returns (uint256) {
        Currency storage c = _currency(id);
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(c.vpammKey.toId());
        uint256 priceX96 = Math.mulDiv(sqrtPriceX96, sqrtPriceX96, Q96);
        uint256 raw = Math.mulDiv(priceX96, 1e18, Q96); // amount1 per amount0, WAD
        return c.ftIsCurrency0 ? (1e36 / raw) : raw;
    }

    /// @notice D for a registered currency: pR(id) + rho(id), WAD.
    function dMark(bytes32 id) public view returns (uint256) {
        return pR(id) + rho(id);
    }

    /// @notice O_R for a registered currency, sourced from its own bound rate source.
    function oR(bytes32 id) public view returns (uint256) {
        return _currency(id).rateSource.rate();
    }
}
