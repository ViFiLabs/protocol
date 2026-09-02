// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {FT} from "./FT.sol";
import {RT} from "./RT.sol";
import {GenesisMath} from "./GenesisMath.sol";
import {MetaVifi} from "./MetaVifi.sol";
import {SSAMMHook} from "./SSAMMHook.sol";
import {IRateSource} from "./interfaces/IRateSource.sol";

/// @notice Currency construction (DESIGN-createCurrency.md D16): deploys a currency's two
/// legs, opens and prices both of its pools, then hands the whole thing to `MetaVifi`,
/// which keeps custody. Nothing here ever holds a token.
/// @dev v4-core's `Currency` is aliased to `V4Currency` because `MetaVifi.Currency` — the
/// registry entry this file builds — is also named in it, the same aliasing `MetaVifi.sol`
/// uses for the same collision.
contract ViFiFactory {
    using PoolIdLibrary for PoolKey;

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
    error ZeroHook();
    error AmplificationOutOfRange(uint256 a);
    error SsammFeeUnsupported(uint256 fee);
    error SsammSeedNotMigrated();

    uint256 internal constant USDC_TO_WAD = 1e12; // 6 dp -> 18 dp
    uint256 internal constant Q192 = 1 << 192;
    uint256 internal constant FT_UNIT = 1e18; // one whole FT; FT is 18 dp

    // A^ss must satisfy `0 < A < MAX_SSAMM_A`, which is the predicate Curve's own
    // stableswap-ng pool enforces on `ramp_A` -- probed against a pool deployed from the
    // rented factory on the pinned fork rather than taken from documentation: pranked as
    // the factory admin, `ramp_A` refuses 0, accepts 1, accepts 999_999 and refuses
    // 1_000_000. It is the first bound this parameter has ever met. Curve's FACTORY checks
    // nothing at all (probed the same way, `deploy_plain_pool` accepted A = 0 and
    // A = 2^256/1e18 alike and stored both verbatim), so while the ssAMM was a Curve pool
    // an absurd A^ss was simply registered. `SsammMath` is asset- and policy-blind by
    // design and is not the place to fix that; here, where the operator's value enters, is.
    // The ceiling also keeps `SsammMath.d` clear of its own overflow: `Ann*s = 4*A*(x+y)`
    // panics anonymously once it passes 2^256 -- measured, `d` survives A = 1e46 at
    // 1e12-token reserves and panics at 1e47. Under this bound the same term needs
    // `x + y > 2.9e70` WAD, i.e. 2.9e52 whole tokens in the pair, which is orders beyond
    // anything a genesis drawn from the float can mint.
    uint256 internal constant MAX_SSAMM_A = 1_000_000;

    // The ssAMM pool key's two inert fields. The hook custodies both reserves and prices
    // against them, so the pool carries no tick liquidity for a spacing to quantise, and
    // v4's own LP fee is never charged -- `beforeSwap` returns a full `BeforeSwapDelta`, so
    // `amountToSwap` is zero and v4 never reaches its own swap. Constants rather than
    // registered parameters, which is also what lets the key be rebuilt from a registry
    // entry that stores only the `PoolId`.
    uint24 internal constant SSAMM_POOL_FEE = 0;
    int24 internal constant SSAMM_TICK_SPACING = 1;

    MetaVifi public immutable meta;
    IPoolManager public immutable poolManager;
    SSAMMHook public immutable ssammHook;
    address public immutable deployer;

    /// @dev The PoolManager is read off `MetaVifi` rather than passed in again, so the
    /// factory cannot be pointed at one the core does not use — a pool opened on a
    /// different PoolManager would be invisible to nav().
    /// @dev The hook cannot come from there: `MetaVifi` does not know it, and it cannot,
    /// because a hook's permissions live in its address bits and so it must be deployed at
    /// a mined CREATE2 salt before anything that names it (D28/D30). It is an argument, and
    /// zero is refused — `address(0)` in a `PoolKey` is a valid, hookless vanilla pool, so
    /// the mistake would open an unpriceable ssAMM rather than revert.
    /// @dev What is NOT checkable here is that the hook's own `setFactory` names this
    /// factory: the hook exists first, so the binding can only be made afterwards. A hook
    /// bound elsewhere makes `createCurrency` revert `SSAMMHook.NotFactory`, which is loud.
    constructor(MetaVifi meta_, SSAMMHook ssammHook_) {
        if (address(ssammHook_) == address(0)) revert ZeroHook();
        meta = meta_;
        poolManager = meta_.poolManager();
        ssammHook = ssammHook_;
        deployer = msg.sender;
    }

    /// @notice Constructs one currency per CM section 5.8 Definition 10 and registers it.
    /// @dev Deployer-gated (D15). Construction draws real USDC out of the float and hands
    /// `W_F` to an address of the caller's choosing, so it is a configuration act, not a
    /// public one. It is deliberately NOT once-only: the registry holds many currencies, and
    /// re-use of an id is refused by `MetaVifi.registerCurrency` instead.
    /// @dev The order below is load-bearing. The two ssAMM parameters are checked before
    /// anything is read or deployed, and `GenesisMath.construct` runs next — so a premium
    /// canon refuses (`ZeroPremium`, `Infeasible`) reverts before a token or either pool
    /// has been created.
    /// @dev `f^ss` is refused unless it is zero. It is a registered parameter (D17 fixes it
    /// at zero) and the ssAMM's fee used to be Curve's to charge; the hook that replaced
    /// Curve prices with no fee term at all. Accepting a nonzero one would register a
    /// currency whose declared fee is silently never taken, which is worse than refusing it.
    function createCurrency(CurrencyParams calldata p) external returns (bytes32 id) {
        if (msg.sender != deployer) revert NotDeployer();
        if (p.ssammA == 0 || p.ssammA >= MAX_SSAMM_A) revert AmplificationOutOfRange(p.ssammA);
        if (p.ssammFee != 0) revert SsammFeeUnsupported(p.ssammFee);

        uint256 oR = IRateSource(p.rateSource).rate();
        GenesisMath.Genesis memory g = GenesisMath.construct(p.provision * USDC_TO_WAD, oR, p.premium, p.buffer);

        // Minting is gated to MetaVifi, not to this factory: the core is what mints F_0 and
        // X_R, and the factory is finished with both tokens the moment they exist.
        FT ft = new FT(p.name, p.symbol, address(meta));
        RT rt = new RT(string.concat(p.name, " Reserve"), string.concat("r", p.symbol), address(meta));

        PoolId ssammPoolId = _openSsamm(p, address(ft));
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
                ssammPoolId: ssammPoolId,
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
    /// @dev The deposit itself is UNBUILT and this reverts once both refusals have had
    /// their say. `createCurrency` no longer opens a Curve pool, so there is no longer an
    /// LP token to mint the Issuer and no address in the registry to deposit into; the
    /// G-book is now the hook's `shares` ledger (D22) and moving this onto
    /// `SSAMMHook.addLiquidity` is its own change. Refusing by name is what keeps the gap
    /// loud: the alternative — pulling the Issuer's two legs and finding nowhere to put
    /// them — strands real tokens on this contract, which has no way to return them.
    function seedCurrency(bytes32 id) external {
        MetaVifi.Currency memory c = meta.currency(id);
        if (msg.sender != c.issuer) revert NotIssuer();

        GenesisMath.Genesis memory g =
            GenesisMath.construct(c.provision * USDC_TO_WAD, meta.oR(id), c.premium, c.buffer);
        uint256 rwaAmount = g.wF / USDC_TO_WAD;
        // GenesisMath.ZeroPoolLeg only guards Y_F; W_F can still floor to zero once scaled
        // to rwaFiat's decimals here, one step further down a chain GenesisMath cannot see
        // (it is asset-blind). Left unguarded, a deposit would run with one leg empty.
        if (rwaAmount == 0) revert ZeroRwaLeg();

        revert SsammSeedNotMigrated();
    }

    /// @dev The FT/rwaFiat ssAMM leg as a Uniswap v4 pool priced by `ssammHook`, where it
    /// used to be a Curve stableswap-ng pool (D19). One venue for both of a currency's
    /// pools is what lets a single router chain a swap across them; a Curve pool is a
    /// separate venue with its own LP token and no path into a v4 route.
    /// @dev Coin order is discovered from the two addresses, never assumed: v4 requires
    /// currency0 < currency1, FT is CREATEd at a nonce-dependent address two lines before
    /// this call, and every amount the hook is later handed is `(amount0, amount1)` in THAT
    /// order. Curve was told `[ft, rwaFiat]` and could be; v4 cannot.
    /// @dev The hook is configured BEFORE the pool is initialised, which is the opposite of
    /// the order the two reads suggest. Nothing about `initializePool` needs the v4 pool to
    /// exist — a `PoolId` is a hash of the key, and this hook takes no `beforeInitialize` —
    /// while `initializePool` is where a leg wider than 18 decimals is refused BY NAME
    /// (`UnsupportedDecimals`). Priced first, a 78-decimal leg would instead panic
    /// anonymously inside `10 ** decimals()` below, which is the class of failure this
    /// design has spent two tasks eliminating.
    function _openSsamm(CurrencyParams calldata p, address ft) internal returns (PoolId id) {
        (V4Currency c0, V4Currency c1) = p.rwaFiat < ft
            ? (V4Currency.wrap(p.rwaFiat), V4Currency.wrap(ft))
            : (V4Currency.wrap(ft), V4Currency.wrap(p.rwaFiat));
        PoolKey memory key = PoolKey({
            currency0: c0,
            currency1: c1,
            fee: SSAMM_POOL_FEE,
            tickSpacing: SSAMM_TICK_SPACING,
            hooks: IHooks(address(ssammHook))
        });
        ssammHook.initializePool(key, p.ssammA);
        poolManager.initialize(key, _ssammParityPriceX96(p.rwaFiat, V4Currency.unwrap(c0) == ft));
        id = key.toId();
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

    /// @dev The ssAMM's opening price: value parity between the two legs, and emphatically
    /// NOT `1 << 96`. v4 encodes price as amount1/amount0 in RAW token units, and the ssAMM's
    /// legs do not share a decimal domain the way the vpAMM's two 18-dp legs do — so one
    /// whole FT being worth one whole fiat unit is a raw ratio of `1e6/1e18 = 1e-12`, or its
    /// reciprocal the other way up. `1 << 96` would open the pool asserting that one WEI of
    /// FT is worth one whole unit of fiat, off by the entire decimal gap. This is why
    /// `_sqrtPriceX96` above is not reused: it answers a different question (FT against RT at
    /// a rate) and needs no decimal correction precisely because that pair has no gap.
    /// @dev The fiat leg's `decimals()` is read, not assumed to be 6. The hook scales its own
    /// reserves by `10 ** (18 - decimals)`, and a pool whose opening price and whose curve
    /// disagreed about the gap would be wrong in the one place nothing reads until a swap.
    /// The read cannot overflow `10 **`: `_openSsamm` has already put the same value through
    /// the hook, which refuses anything above 18 dp.
    /// @dev `sqrt(x * 2^192) = sqrt(x) * 2^96`; mulDiv carries the 512-bit intermediate. The
    /// largest reachable result is a 0-dp fiat leg as currency1, `sqrt(1e18 * 2^192) ~ 2.5e37`,
    /// far below 2^160, so the cast cannot truncate — and both extremes sit well inside
    /// TickMath's `MIN_SQRT_PRICE`/`MAX_SQRT_PRICE`, so v4 accepts the price it is handed.
    function _ssammParityPriceX96(address rwaFiat, bool ftIsCurrency0) internal view returns (uint160) {
        uint256 fiatUnit = 10 ** IERC20Metadata(rwaFiat).decimals();
        uint256 ratioX192 = ftIsCurrency0 ? Math.mulDiv(fiatUnit, Q192, FT_UNIT) : Math.mulDiv(FT_UNIT, Q192, fiatUnit);
        return uint160(Math.sqrt(ratioX192));
    }
}
