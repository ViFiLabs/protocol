// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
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
import {BaseCustomAccounting} from "@uniswap-hooks/src/base/BaseCustomAccounting.sol";
import {SSAMMHook} from "./SSAMMHook.sol";
import {IRateSource} from "./interfaces/IRateSource.sol";

/// @notice Currency construction (DESIGN-createCurrency.md D16): deploys a currency's two
/// legs, opens and prices both of its pools, then hands the whole thing to `MetaVifi`,
/// which keeps custody. Nothing here ever holds a token.
/// @dev v4-core's `Currency` is aliased to `V4Currency` because `MetaVifi.Currency` — the
/// registry entry this file builds — is also named in it, the same aliasing `MetaVifi.sol`
/// uses for the same collision.
contract ViFiFactory {
    using SafeERC20 for IERC20;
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
    // registered parameters: neither is a degree of freedom a currency should carry.
    uint24 internal constant SSAMM_POOL_FEE = 0;
    int24 internal constant SSAMM_TICK_SPACING = 1;

    MetaVifi public immutable meta;
    IPoolManager public immutable poolManager;
    SSAMMHook public immutable ssammHook;
    address public immutable deployer;

    /// @dev The PoolManager is read off `MetaVifi` rather than passed in again, so the
    /// factory cannot be pointed at one the core does not use — a pool opened on a
    /// different PoolManager would be invisible to navL().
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

        PoolKey memory ssammKey = _openSsamm(p, address(ft));
        (PoolKey memory vpammKey, bool ftIsCurrency0) = _openVpamm(p, address(ft), address(rt));

        id = keccak256(bytes(p.symbol));
        meta.registerCurrency(
            id,
            MetaVifi.Currency({
                ft: ft,
                rt: rt,
                rateSource: IRateSource(p.rateSource),
                vpammKey: vpammKey,
                ftIsCurrency0: ftIsCurrency0,
                ssammKey: ssammKey,
                rwaFiat: p.rwaFiat,
                issuer: p.issuer,
                provision: p.provision,
                premium: p.premium,
                buffer: p.buffer,
                genesisOr: oR,
                // The tokenId and the three ledgers are `MetaVifi`'s to write — it mints
                // the position and fills them in from what the settlement actually took,
                // then publishes the entry itself. They are named here only because
                // Solidity's struct literal requires every field.
                tokenId: 0,
                sU: 0,
                zF: 0,
                zR: 0
            }),
            g
        );
    }

    /// @notice The Issuer's genesis Guarantor leg (D15, CM section 5.7): pairs the `W_F`
    /// createCurrency already sent them 1:1 with rwaFiat and deposits both into the ssAMM,
    /// so `S_G > 0` from birth. Callable only by the currency's recorded issuer.
    /// @dev `W_F` is reconstructed from the registered params and the `O_R` the registry
    /// recorded at genesis, not from the live one. `createCurrency` minted the Issuer their
    /// `W_F` at that rate and no later oracle print changes how many tokens they hold, so a
    /// live re-derivation asks for the wrong number: risen, it exceeds their balance and the
    /// currency can never be seeded; fallen, it pulls less than they were minted and strands
    /// the rest on them, silently and with no second call able to place it. Reconstruction
    /// still beats storing `W_F` — one recorded input reproduces the whole `Genesis`, and
    /// the two refusals stay on the same path they were proved feasible against.
    /// @dev The issuer check runs on nothing but `c.issuer`, before `c.provision` /
    /// `c.premium` / `c.buffer` are used for anything and before any token is touched — an
    /// unrelated revert reached first would make this guard pass for the wrong reason.
    /// @dev The G-book is the hook's `shares` ledger (D22), not an LP token, so the claim is
    /// credited rather than transferred: `addLiquidity` charges its own caller and credits
    /// the `to` it is handed, and this passes `msg.sender`. Forwarding afterwards is not an
    /// option — that ledger is append-only, with no transfer and no admin move — so a claim
    /// credited to this contract would be stranded on a contract that cannot spend it.
    /// @dev The two amounts are ordered by the KEY, never as `(ft, rwaFiat)`. v4 sorts a
    /// pool's currencies by address and FT is CREATEd at a nonce-dependent one, so which leg
    /// is `amount0` is a fact about this factory's nonce. `_openSsamm` discovers it when it
    /// builds the key; this reads it back off the key rather than deriving it a second time.
    /// @dev The allowance goes to the HOOK, not to the PoolManager: `addLiquidity` settles
    /// through the hook's own `unlockCallback`, so the `transferFrom` that pulls both legs
    /// is the hook's, charging this factory as `addLiquidity`'s caller.
    /// @dev There is no slippage floor because `addLiquidity` takes none — and Curve's
    /// `min_mint_amount = 0` reasoning does not carry over, because the question it answered
    /// is different here. The window is still open in code: `SSAMMHook.addLiquidity` is
    /// permissionless and the pool is configured from `createCurrency` onward, so nothing in
    /// the hook stops a deposit landing between the two transactions. What closes it at
    /// genesis is the FT leg. A registered currency's FT is minted only by
    /// `registerCurrency`, which puts `Y_F` in the vpAMM position, `W_F` with the Issuer and
    /// `Z_F` on the core; the only other way to a unit of it is buying it out of the vpAMM,
    /// which has to be paid for in RT, and every RT that exists is either in that same
    /// position or on the core. Nobody else has a pair to deposit with.
    /// @dev Were it reachable, the cost is dilution of `S_G`'s FRACTION and never a refused
    /// seed. Measured across six pre-deposit shapes against this fixture: every pre-deposit
    /// the hook ACCEPTED left the Issuer's own `addLiquidity` succeeding, and the only
    /// `DidNotConverge` reachable was on the PRE-DEPOSITOR's own call, never on the seed.
    /// @dev The worst case is a BALANCED pre-deposit, and it is value-fair. One the size of
    /// `W_F` leaves the Issuer exactly 5000 bps of the book. Skewing it penalises the raider
    /// instead: 2x skew leaves the Issuer 5715 bps, 1000x leaves 7518, and a leg-against-one-
    /// wei pre-deposit leaves 9998. That is the hook's share rule doing its job — first
    /// deposit mints `D`, every later one `totalShares * (D_after - D_before)/D_before`, so a
    /// depositor is credited for the value they actually add and a skewed contribution is
    /// priced at what it is worth. Griefing with dust does not work either: `(1 wei FT, 1
    /// unit fiat)` reverts `DidNotConverge` out of the raider's own D solve, and the smallest
    /// value-parity dust that IS accepted moves the Issuer's share by under 1e-11 of a bp.
    /// @dev The hook charges no fee, so there is no haircut to skim -- Curve's argument had
    /// to be conditional on `f^ss == 0`, this one does not -- and reserves are an internal
    /// ledger rather than a token balance, so the donation half of the classic
    /// first-depositor attack cannot move the share price at all. The one thing the Issuer
    /// would lose is the assertion that they ARE the whole G-book.
    function seedCurrency(bytes32 id) external {
        MetaVifi.Currency memory c = meta.currency(id);
        if (msg.sender != c.issuer) revert NotIssuer();

        GenesisMath.Genesis memory g =
            GenesisMath.construct(c.provision * USDC_TO_WAD, c.genesisOr, c.premium, c.buffer);
        // `W_F` is 18 dp and the counter leg is whatever it declares, so the pair is 1:1 by
        // VALUE, not by units. The gap is the leg's own, never a hard-coded `1e12` -- and it
        // is READ BACK from the hook rather than re-derived from a live `decimals()`. The
        // hook froze `10 ** (18 - decimals)` for both legs at `initializePool` and scales its
        // own reserves by it forever after; a second derivation here would be a second
        // number, agreeing with the first only by the token's continued good behaviour, and
        // seeding against a different one funds a book whose two legs disagree with the price
        // the pool was opened at. `_ssammParityPriceX96` reads the same row for the same
        // reason. Nonzero for any id in the registry: `registerCurrency` refuses an `ssammKey`
        // whose amplification is zero, and `initializePool` writes both scales in the same
        // statement as the amplification.
        bool ftIsCurrency0 = V4Currency.unwrap(c.ssammKey.currency0) == address(c.ft);
        (uint256 scale0, uint256 scale1) = ssammHook.wadScales();
        uint256 rwaAmount = g.wF / (ftIsCurrency0 ? scale1 : scale0);
        // GenesisMath.ZeroPoolLeg only guards Y_F; W_F can still floor to zero once scaled
        // to rwaFiat's decimals here, one step further down a chain GenesisMath cannot see
        // (it is asset-blind). The venue does not change that: measured with this line
        // removed, the call now reaches `SSAMMHook.NoLiquidityToAdd` instead of Curve's
        // undecoded Vyper string, which is a named refusal but names the symptom in the
        // layer that knows nothing about rwaFiat's decimals. The cause is refused here.
        if (rwaAmount == 0) revert ZeroRwaLeg();

        (uint256 amount0, uint256 amount1) = ftIsCurrency0 ? (g.wF, rwaAmount) : (rwaAmount, g.wF);

        IERC20(address(c.ft)).safeTransferFrom(msg.sender, address(this), g.wF);
        IERC20(c.rwaFiat).safeTransferFrom(msg.sender, address(this), rwaAmount);

        IERC20(address(c.ft)).forceApprove(address(ssammHook), g.wF);
        IERC20(c.rwaFiat).forceApprove(address(ssammHook), rwaAmount);

        ssammHook.addLiquidity(
            BaseCustomAccounting.AddLiquidityParams({
                amount0Desired: amount0,
                amount1Desired: amount1,
                amount0Min: 0,
                amount1Min: 0,
                deadline: block.timestamp,
                tickLower: 0,
                tickUpper: 0,
                userInputSalt: bytes32(uint256(uint160(msg.sender)))
            })
        );
    }

    /// @dev The FT/rwaFiat ssAMM leg as a Uniswap v4 pool priced by `ssammHook`, where it
    /// used to be a Curve stableswap-ng pool (D19). One venue for both of a currency's
    /// pools is what lets a single router chain a swap across them; a Curve pool is a
    /// separate venue with its own LP token and no path into a v4 route.
    /// @dev Coin order is discovered from the two addresses, never assumed: v4 requires
    /// currency0 < currency1, FT is CREATEd at a nonce-dependent address two lines before
    /// this call, and every amount the hook is later handed is `(amount0, amount1)` in THAT
    /// order. Curve was told `[ft, rwaFiat]` and could be; v4 cannot.
    /// @dev The hook is configured BEFORE the pool is initialised, and that order is now
    /// load-bearing rather than merely tidy: `_ssammParityPriceX96` prices the pool off the
    /// scale `initializePool` froze, so the freeze has to have happened. Nothing about
    /// `initializePool` needs the v4 pool to exist — a `PoolId` is a hash of the key, and this
    /// hook takes no `beforeInitialize` — while `initializePool` is where a leg wider than 18
    /// decimals is refused BY NAME (`UnsupportedDecimals`), which is the class of anonymous
    /// failure this design has spent two tasks eliminating. Reversed, the price would be
    /// computed against an unconfigured pool's zero scale and divide by zero, and a
    /// 78-decimal leg would reach that division before anything named it.
    function _openSsamm(CurrencyParams calldata p, address ft) internal returns (PoolKey memory key) {
        (V4Currency c0, V4Currency c1) = p.rwaFiat < ft
            ? (V4Currency.wrap(p.rwaFiat), V4Currency.wrap(ft))
            : (V4Currency.wrap(ft), V4Currency.wrap(p.rwaFiat));
        key = PoolKey({
            currency0: c0,
            currency1: c1,
            fee: SSAMM_POOL_FEE,
            tickSpacing: SSAMM_TICK_SPACING,
            hooks: IHooks(address(ssammHook))
        });
        poolManager.initialize(key, _ssammParityPriceX96(key.toId(), V4Currency.unwrap(c0) == ft));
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
    /// @dev The fiat leg's scale is READ BACK OFF THE HOOK, not re-derived from a live
    /// `decimals()` and not assumed to be 6. The hook scales its own reserves by
    /// `10 ** (18 - decimals)` frozen at `initializePool`, and a pool whose opening price and
    /// whose curve disagreed about the gap would be wrong in the one place nothing reads
    /// again until a swap. Taking the number from the contract that will use it is what makes
    /// that agreement a fact rather than an assertion about a token's good behaviour.
    /// @dev `FT_UNIT / scale` is exact and cannot divide by zero: the scale is
    /// `10 ** (18 - dec)` for some `dec <= 18` (the hook refuses wider by name), so it divides
    /// 1e18 exactly and is at least 1 for any pool `initializePool` has run on — which
    /// `_openSsamm` guarantees by calling it one line above.
    /// @dev `sqrt(x * 2^192) = sqrt(x) * 2^96`; mulDiv carries the 512-bit intermediate. The
    /// largest reachable result is a 0-dp fiat leg as currency1, `sqrt(1e18 * 2^192) ~ 2.5e37`,
    /// far below 2^160, so the cast cannot truncate — and both extremes sit well inside
    /// TickMath's `MIN_SQRT_PRICE`/`MAX_SQRT_PRICE`, so v4 accepts the price it is handed.
    function _ssammParityPriceX96(PoolId, bool ftIsCurrency0) internal view returns (uint160) {
        (uint256 scale0, uint256 scale1) = ssammHook.wadScales();
        uint256 fiatUnit = FT_UNIT / (ftIsCurrency0 ? scale1 : scale0);
        uint256 ratioX192 = ftIsCurrency0 ? Math.mulDiv(fiatUnit, Q192, FT_UNIT) : Math.mulDiv(FT_UNIT, Q192, fiatUnit);
        return uint160(Math.sqrt(ratioX192));
    }
}
