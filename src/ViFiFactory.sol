// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {FT} from "./FT.sol";
import {RT} from "./RT.sol";
import {GenesisMath} from "./GenesisMath.sol";
import {MetaVifi} from "./MetaVifi.sol";
import {IRateSource} from "./interfaces/IRateSource.sol";
import {ICurveNGFactory} from "./interfaces/ICurveNGFactory.sol";
import {ICurvePool} from "./interfaces/ICurvePool.sol";

/// @notice Currency construction (DESIGN-createCurrency.md D16): deploys a currency's two
/// legs, opens and prices both of its pools, then hands the whole thing to `MetaVifi`,
/// which keeps custody. Nothing here ever holds a token.
/// @dev v4-core's `Currency` is aliased to `V4Currency` because `MetaVifi.Currency` — the
/// registry entry this file builds — is also named in it, the same aliasing `MetaVifi.sol`
/// uses for the same collision.
contract ViFiFactory {
    using SafeERC20 for IERC20;

    /// @notice Genesis' three degrees of freedom (`Delta^gen_U`, `I_R`, `zeta`) plus the
    /// per-currency wiring. `iota = 0.1` is canon's and lives in `GenesisMath` (D17).
    struct CurrencyParams {
        string name; // "ViFi NGN"
        string symbol; // "vNGN"
        address rwaFiat; // the ssAMM's counter leg
        address rateSource; // supplies O_R
        address issuer; // receives W_F; the only address that may seedCurrency
        uint256 provision; // Delta^gen_U, USDC 6 dp, drawn from MetaVifi's float
        uint256 premium; // I_R, WAD, strictly > 0
        uint256 buffer; // zeta, WAD fraction in [0, 1)
        uint256 ssammA; // A^ss
        uint256 ssammFee; // f^ss
        uint24 vpammFee;
        int24 vpammTickSpacing;
    }

    error NotDeployer();
    error NotIssuer();
    error ZeroRwaLeg();

    uint256 internal constant USDC_TO_WAD = 1e12; // 6 dp -> 18 dp
    uint256 internal constant Q192 = 1 << 192;

    // Curve stableswap-ng's remaining plain-pool parameters, unchanged from the pool the
    // POC's milestone-1 genesis opened: the factory's own defaults for offpeg fee
    // multiplier and moving-average exponential time, and implementation index 0.
    uint256 internal constant CURVE_OFFPEG_FEE_MULTIPLIER = 20000000000;
    uint256 internal constant CURVE_MA_EXP_TIME = 866;
    uint256 internal constant CURVE_IMPLEMENTATION_IDX = 0;

    MetaVifi public immutable meta;
    IPoolManager public immutable poolManager;
    address public immutable curveFactory;
    address public immutable deployer;

    /// @dev The rented addresses are read off `MetaVifi` rather than passed in again, so
    /// the factory cannot be pointed at a PoolManager or Curve factory the core does not
    /// use — a pool opened on a different PoolManager would be invisible to nav().
    constructor(MetaVifi meta_) {
        meta = meta_;
        poolManager = meta_.poolManager();
        curveFactory = meta_.curveFactory();
        deployer = msg.sender;
    }

    /// @notice Constructs one currency per CM section 5.8 Definition 10 and registers it.
    /// @dev Deployer-gated (D15). Construction draws real USDC out of the float and hands
    /// `W_F` to an address of the caller's choosing, so it is a configuration act, not a
    /// public one. It is deliberately NOT once-only: the registry holds many currencies, and
    /// re-use of an id is refused by `MetaVifi.registerCurrency` instead.
    /// @dev The order below is load-bearing. `GenesisMath.construct` runs FIRST, so a
    /// premium canon refuses (`ZeroPremium`, `Infeasible`) reverts before a token, a Curve
    /// pool or a v4 pool has been created.
    function createCurrency(CurrencyParams calldata p) external returns (bytes32 id) {
        if (msg.sender != deployer) revert NotDeployer();

        uint256 oR = IRateSource(p.rateSource).rate();
        GenesisMath.Genesis memory g = GenesisMath.construct(p.provision * USDC_TO_WAD, oR, p.premium, p.buffer);

        // Minting is gated to MetaVifi, not to this factory: the core is what mints F_0 and
        // X_R, and the factory is finished with both tokens the moment they exist.
        FT ft = new FT(p.name, p.symbol, address(meta));
        RT rt = new RT(string.concat(p.name, " Reserve"), string.concat("r", p.symbol), address(meta));

        address ssammPool = _openSsamm(p, address(ft));
        (PoolKey memory key, bool ftIsCurrency0) = _openVpamm(p, address(ft), address(rt));

        id = keccak256(bytes(p.symbol));
        meta.registerCurrency(
            id,
            MetaVifi.Currency({
                ft: ft,
                rt: rt,
                rateSource: IRateSource(p.rateSource),
                vpammKey: key,
                ftIsCurrency0: ftIsCurrency0,
                ssammPool: ssammPool,
                rwaFiat: p.rwaFiat,
                issuer: p.issuer,
                provision: p.provision,
                premium: p.premium,
                buffer: p.buffer
            }),
            g
        );
    }

    /// @notice The Issuer's genesis Guarantor leg (D15, CM section 5.7): pairs the `W_F`
    /// createCurrency already sent them 1:1 with rwaFiat and deposits both into the ssAMM,
    /// so `S_G > 0` from birth. Callable only by the currency's recorded issuer.
    /// @dev `W_F` is derived from the registered params and the LIVE `oR`, not stored (D13)
    /// — the same construction `createCurrency` already proved feasible, re-run against
    /// whatever the oracle now reads.
    /// @dev The issuer check runs on nothing but `c.issuer`, before `c.provision` /
    /// `c.premium` / `c.buffer` are used for anything and before any token is touched — an
    /// unrelated revert reached first would make this guard pass for the wrong reason.
    function seedCurrency(bytes32 id) external {
        MetaVifi.Currency memory c = meta.currency(id);
        if (msg.sender != c.issuer) revert NotIssuer();

        GenesisMath.Genesis memory g =
            GenesisMath.construct(c.provision * USDC_TO_WAD, meta.oR(id), c.premium, c.buffer);
        uint256 rwaAmount = g.wF / USDC_TO_WAD;
        // GenesisMath.ZeroPoolLeg only guards Y_F; W_F can still floor to zero once scaled
        // to rwaFiat's decimals here, one step further down a chain GenesisMath cannot see
        // (it is asset-blind). Left unguarded, Curve's own `add_liquidity` would run with
        // one leg empty and revert on an undecoded Vyper string, not a selector this
        // contract's caller can rely on.
        if (rwaAmount == 0) revert ZeroRwaLeg();

        IERC20(address(c.ft)).safeTransferFrom(msg.sender, address(this), g.wF);
        IERC20(c.rwaFiat).safeTransferFrom(msg.sender, address(this), rwaAmount);

        // Coin order read off the deployed pool, not assumed (Task 5 risk #1): _openSsamm
        // always deploys [ft, rwaFiat] today, but discovering it here matches the discipline
        // _openVpamm already uses for the v4 leg, rather than trusting that this stays true.
        bool ftIsCoin0 = ICurvePool(c.ssammPool).coins(0) == address(c.ft);
        uint256[] memory amounts = new uint256[](2);
        amounts[ftIsCoin0 ? 0 : 1] = g.wF;
        amounts[ftIsCoin0 ? 1 : 0] = rwaAmount;

        IERC20(address(c.ft)).forceApprove(c.ssammPool, g.wF);
        IERC20(c.rwaFiat).forceApprove(c.ssammPool, rwaAmount);

        // min_mint_amount = 0, kept deliberately, but "the Issuer is provably the first
        // depositor" is not true of this call in production — only within one test's
        // atomic sequence. createCurrency and seedCurrency are two separate transactions
        // against a PUBLIC Curve pool: the pool the first opens has no gate stopping anyone
        // else from calling add_liquidity on it before the second lands.
        //
        // What that front-run costs the Issuer turns on ssammFee, not on whether it
        // happened. Curve only prices an imbalanced deposit unfavourably when its own fee
        // is nonzero; at fee = 0 (what every currency registers with, D17) a pool someone
        // else seeded first still mints the Issuer LP proportional to the value they
        // deposit, with no haircut for anyone to skim. The cost is dilution of S_G — the
        // Issuer ends up owning less than the whole genesis LP supply — not a loss of
        // value against what they put in. If ssammFee is ever set above zero for a
        // currency, that stops holding: a skewed pre-deposit could then fee-penalize the
        // Issuer's own deposit and hand the difference to whoever front-ran it, and a real
        // floor (or bundling both calls into one transaction) would be needed before that
        // currency's genesis.
        uint256 minted = ICurvePool(c.ssammPool).add_liquidity(amounts, 0);

        IERC20(c.ssammPool).safeTransfer(msg.sender, minted);
    }

    /// @dev The FT/rwaFiat ssAMM leg as a Curve stableswap-ng pool. The pool IS its own
    /// ERC-20 LP token (DESIGN.md D10), so its address is the entire G-book. FT is coin 0
    /// and the rwaFiat coin 1, fixed here rather than sorted — `seedCurrency` does not
    /// assume that stays true, and reads it back off the deployed pool instead.
    function _openSsamm(CurrencyParams calldata p, address ft) internal returns (address pool) {
        address[] memory coins = new address[](2);
        coins[0] = ft;
        coins[1] = p.rwaFiat;
        uint8[] memory assetTypes = new uint8[](2);
        bytes4[] memory methodIds = new bytes4[](2);
        address[] memory oracles = new address[](2);
        pool = ICurveNGFactory(curveFactory)
            .deploy_plain_pool(
                string.concat(p.name, " ssAMM"),
                string.concat(p.symbol, "-SS"),
                coins,
                p.ssammA,
                p.ssammFee,
                CURVE_OFFPEG_FEE_MULTIPLIER,
                CURVE_MA_EXP_TIME,
                CURVE_IMPLEMENTATION_IDX,
                assetTypes,
                methodIds,
                oracles
            );
    }

    /// @dev The RT/FT vpAMM leg as a vanilla full-range Uniswap v4 pool, no hook, opened at
    /// the PARALLEL price. Definition 10 seeds `Y_F = I_R * X_R`, so `rho = Y_F/X_R = I_R`
    /// and the pool must be initialised at `I_R` — not at `O_R`, which is what milestone 1
    /// did and what makes `D` read `2*O_R` instead of `FMR`.
    function _openVpamm(CurrencyParams calldata p, address ft, address rt)
        internal
        returns (PoolKey memory key, bool ftIsCurrency0)
    {
        // v4 requires currency0 < currency1 by address. Both tokens were CREATEd two lines
        // above this call, so which one sorts first is a property of this factory's nonce:
        // discovered here, never assumed. Every price read afterwards branches on it, and
        // getting it backwards yields a pool that works perfectly while quoting the
        // reciprocal.
        (V4Currency c0, V4Currency c1) =
            rt < ft ? (V4Currency.wrap(rt), V4Currency.wrap(ft)) : (V4Currency.wrap(ft), V4Currency.wrap(rt));
        ftIsCurrency0 = V4Currency.unwrap(c0) == ft;
        key = PoolKey({
            currency0: c0, currency1: c1, fee: p.vpammFee, tickSpacing: p.vpammTickSpacing, hooks: IHooks(address(0))
        });
        poolManager.initialize(key, _sqrtPriceX96(p.premium, ftIsCurrency0));
    }

    /// @dev A WAD rate as a v4 sqrt price. v4 encodes price as amount1/amount0 in RAW token
    /// units; FT and RT are both 18 dp, so the raw ratio IS the real one and no decimal
    /// correction is needed. Which way up it goes is the whole content of `ftIsCurrency0`:
    /// with FT as currency0 the pool quotes RT per FT (USD per NGN, 1/rate), otherwise FT
    /// per RT (rate). sqrt(x * 2^192) = sqrt(x) * 2^96; mulDiv carries the 512-bit
    /// intermediate, and the result of sqrt() on a uint256 is below 2^128, so the uint160
    /// cast cannot truncate.
    function _sqrtPriceX96(uint256 rate, bool ftIsCurrency0) internal pure returns (uint160) {
        uint256 ratioX192 = ftIsCurrency0 ? Math.mulDiv(1e18, Q192, rate) : Math.mulDiv(rate, Q192, 1e18);
        return uint160(Math.sqrt(ratioX192));
    }
}
