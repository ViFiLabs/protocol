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
import {GenesisMath} from "./GenesisMath.sol";
import {IRateSource} from "./interfaces/IRateSource.sol";

/// @notice The one thing the core needs from the factory bound to it: which ssAMM hook that
/// factory builds its pool keys with. Declared inline rather than by importing
/// `ViFiFactory`, which already imports this file.
interface ISsammHookSource {
    function ssammHook() external view returns (address);
}

/// @notice The one thing the core needs from that hook: whether it has configured a pool.
/// `A^ss` is nonzero for exactly the ids `initializePool` was called on, so this answers
/// "is this key one the factory really opened" for every field of the key at once.
interface ISsammHook {
    function amplification(PoolId id) external view returns (uint256);
}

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
    /// and `genesisOr` is the fourth: the `O_R` the construction was actually built at.
    /// Genesis is a moment, not a formula evaluated whenever someone asks — `createCurrency`
    /// mints the Issuer `W_F` at the rate it read, and nothing afterwards can change how
    /// many tokens they hold. Recomputing `W_F` from a LIVE rate in `seedCurrency` therefore
    /// pulls the wrong number in both directions: a risen rate makes the seed unpayable, a
    /// fallen one seeds short and strands the difference on the Issuer with no second call
    /// able to place it. Storing the rate rather than `W_F` keeps the WHOLE genesis
    /// reconstructible from one entry instead of pinning one leg of it.
    /// @dev This is not the exception to D13 it would have been: D22 already reversed D13
    /// when the share ledger arrived, so recording genesis inputs is what the design now
    /// says, not a departure from it.
    /// @dev `ssammKey` is a v4 `PoolKey`, not a pool ADDRESS: the ssAMM is a Uniswap v4
    /// pool priced by the ssAMM hook (D19), which has no per-pool contract and no LP token.
    /// The G-book claim that used to be an LP balance is the hook's `shares` row (D22).
    /// @dev The whole key rather than its `PoolId`, mirroring `vpammKey`. A `PoolId` is a
    /// hash, so an entry holding only the id can neither be checked at registration nor be
    /// used to call the hook, which takes the key — and the hook's ledger is where `S_G`
    /// lives. The id is derived where it is wanted.
    /// @dev Named `Currency` per the plan's interface, which collides with v4-core's own
    /// `Currency` (a wrapped-address type this file already used for pool leg addresses) —
    /// that import is aliased to `V4Currency` throughout so this struct keeps its required
    /// name.
    /// @dev The last three fields are LEDGERS the core writes, not registration parameters
    /// the factory supplies: `registerCurrency` overwrites whatever arrives in them. `sU`
    /// is `S_U`, the dollars escrowed against this currency's live redemption claims; `zF`
    /// and `zR` are canon's parked books `(Z_F, Z_R)` — the fiat and redemption tokens the
    /// protocol holds outside the pool (`core-maths.md:87`).
    /// @dev They are ledgers RATHER THAN BALANCE READS on purpose. `nav()` marks positions
    /// from the PoolManager's own accounting for exactly this reason, and the parked books
    /// are marked into it next: `ft.balanceOf(address(this))` would let anyone inflate the
    /// vault's reported assets by sending the core tokens it never minted.
    /// @dev The cost of that choice is that WHATEVER MOVES EITHER PARKED BOOK MUST MOVE ITS
    /// LEDGER, or every mark taken off it goes stale. Two things move them today —
    /// `registerCurrency` and `split` — and a third must add its own line here.
    struct Currency {
        FT ft;
        RT rt;
        IRateSource rateSource;
        PoolKey vpammKey;
        bool ftIsCurrency0;
        PoolKey ssammKey;
        address rwaFiat;
        address issuer;
        uint256 provision;
        uint256 premium;
        uint256 buffer;
        uint256 genesisOr;
        uint256 sU; // S_U, escrowed dollars behind this currency's claims, USDC 6 dp
        uint256 zF; // Z_F, the parked fiat book, WAD
        uint256 zR; // Z_R, the parked redemption book, WAD
    }

    /// @notice Everything `unlockCallback` needs to mint one full-range position, carried
    /// through the unlock payload instead of read back out of storage.
    /// @dev The pool is named by its key rather than by a currency id so the ONE callback
    /// serves both callers: `seedVpamm` passes the single-currency key, `registerCurrency`
    /// passes the registry entry's. A callback that looked the id up would need a second
    /// arm for the singleton path, which is exactly the fork this avoids.
    struct MintParams {
        PoolKey key;
        bool ftIsCurrency0;
        uint256 ftLeg;
        uint256 rtLeg;
    }

    error DrawExceedsMax(uint256 requested, uint256 max);
    error NotDeployer();
    error FloatStrategyAlreadySet();
    error ZeroFloatStrategy();
    error NotFloatStrategy();
    error VpammPoolAlreadySet();
    error NotPoolManager();
    error NotFactory();
    error FactoryAlreadySet();
    error ZeroFactory();
    error NotRouter();
    error RouterAlreadySet();
    error ZeroRouter();
    error UnknownCurrency(bytes32 id);
    error CurrencyExists(bytes32 id);
    error KeyMismatch(bytes32 id);
    error NoLiquidityMinted(bytes32 id);

    IERC20 public immutable usdc;
    IRateSource public immutable rateSource;
    FT public immutable ft;
    RT public immutable rt;

    uint256 internal constant USDC_TO_WAD = 1e12; // 6 dp -> 18 dp
    uint256 internal constant Q96 = 1 << 96;
    uint256 internal constant Q192 = 1 << 192;

    IERC20 public immutable cngn;
    IPoolManager public immutable poolManager;

    address public immutable deployer;

    /// @notice The float: undeployed USD, and the ceiling `maxDraw()` reports and
    /// `drawFloat` enforces.
    /// @dev `aU + Sum currencies[id].sU <= usdc.balanceOf(address(this))` always, and the
    /// two sides are EQUAL on the registry path. putFloat/drawFloat move the balance and
    /// `aU` together; registerCurrency moves `aU` into that entry's `sU` while the USDC
    /// itself stays put; split moves the balance and `sU` together. That identity is canon's
    /// singleton bound `M_U = A_U + Sum E_U(i) <= value(USDC)` (`core-maths.md:153`), with
    /// `E_U` reduced to the one bucket this POC keeps.
    /// @dev What leaves it an inequality rather than an equality is the milestone-1
    /// `seedVpamm`, which decrements `aU` while the USDC stays put and books it nowhere.
    /// That path is retired next. Either way the raw balance is not a valid stand-in for the
    /// float, and a test that observes the two equal has not established that it is one.
    uint256 public aU; // the float, USDC 6 dp

    /// @notice The Yearn float strategy (Task 9), the only address allowed to call
    /// putFloat/drawFloat. Zero until setFloatStrategy binds it.
    address public floatStrategy;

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

    /// @notice The router, the only address allowed to call `split`. Zero until setRouter
    /// binds it, and while it is zero nothing can mint.
    address public router;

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

    /// @notice Gates `split` to the bound router. It runs BEFORE the body, which is what
    /// makes an unbound core answer `NotRouter` rather than whatever the body would have
    /// reached first — measured: without it an unbound core reverts `UnknownCurrency`, a
    /// true statement about the wrong question.
    modifier onlyRouter() {
        if (msg.sender != router) revert NotRouter();
        _;
    }

    constructor(address usdc_, address cngn_, address rateSource_, address poolManager_) {
        usdc = IERC20(usdc_);
        cngn = IERC20(cngn_);
        rateSource = IRateSource(rateSource_);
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

    /// @notice One-time binding of the router. Mirrors setFactory and setFloatStrategy
    /// exactly: callable only by the deploying address, and only once — the router is the
    /// only address that may mint claims against escrow, so nothing may re-point it.
    function setRouter(address router_) external {
        if (msg.sender != deployer) revert NotDeployer();
        if (router != address(0)) revert RouterAlreadySet();
        if (router_ == address(0)) revert ZeroRouter();
        router = router_;
    }

    /// @notice O_R, NGN per USD, WAD.
    function oR() public view returns (uint256) {
        return rateSource.rate();
    }

    /// @notice The VARQ mint leg for a registered currency: `usdcIn` dollars mint
    /// `Delta_R = usdcIn` redemption tokens and `Delta_F = usdcIn * O_R` fiat, and BOTH are
    /// parked. Gated on the bound router.
    /// @dev lambda is fixed at WAD: the funding rule that varies it is later-milestone work,
    /// and pinning it keeps this leg and genesis closed-form. At lambda = 1 the R leg is
    /// Definition 3's nominal par, one redemption token per dollar in.
    /// @dev NOTHING LEAVES THE PROTOCOL, and there is no recipient argument with which to
    /// ask it to. Canon (`core-maths.md:87`): redemption tokens live in exactly two places,
    /// `X_R` and `Z_R`, both protocol-internal and never user-held, and "the parked books
    /// `(Z_R, Z_F)` are the only door to the pool — mint and exercise touch only the parked
    /// layer". The milestone-1 form minted both legs to a caller-chosen address, which put R
    /// in a third location the R-location invariant `S_R = X_R + Z_R` (`:150`) has no term
    /// for and Proposition 9's partition-completeness (`:673`) rests on there not being. A
    /// caller obtains circulating `W_F` by swapping through the parked fiat, which is the
    /// router's job in a later milestone; until it exists this call returns the two amounts
    /// and hands back no tokens at all.
    /// @dev The dollars are booked to this currency's `sU` and emphatically NOT to `aU`.
    /// Three reasons, and the first two are correctness rather than taste. `aU` is what
    /// `maxDraw()` returns, so crediting the escrow there would let the float strategy
    /// withdraw the dollars standing behind R that had just been minted against them. And
    /// the parked books are about to be marked into nav: at equilibrium the pair this call
    /// creates marks at exactly par, `V_R(Delta) + V_F(Delta*O_R) = Delta*(rho + P_R)/D =
    /// Delta`, so a float that also grew by `usdcIn` would make nav rise by twice the
    /// dollars in — a mint inventing value out of a location change. Canon separates them
    /// for the same reason: `M_U = A_U + Sum E_U(i)` (`:153`), where `A_U` is the undeployed
    /// float and escrow behind live claims is not undeployed.
    /// @dev The oracle read precedes the effects because it sizes them; every call after it
    /// is either an effect or a transfer of this contract's own tokens.
    /// @dev ROUTER-GATED, not permissionless. Canon describes these routes as VAULT-SIDE
    /// liquidity — `USD <-> (Z_R, Z_F) <-> (X_R, Y_F)` (`core-maths.md:87`) — rather than as
    /// a public entry point, and with the recipient removed this function takes a caller's
    /// USDC and hands back nothing, so an open one is a footgun on top of a canon mismatch.
    /// The router composes this leg with the forward swap that delivers the caller their
    /// `W_F`; until it exists the pointer is unset and nothing can mint at all, which is the
    /// correct posture for a half-built path.
    function split(bytes32 id, uint256 usdcIn) external onlyRouter returns (uint256 ftOut, uint256 rtOut) {
        Currency storage c = _currency(id);
        uint256 rate = c.rateSource.rate(); // oR(id), off the entry's own source
        uint256 wad = usdcIn * USDC_TO_WAD;
        ftOut = Math.mulDiv(wad, rate, 1e18);
        rtOut = wad;

        c.sU += usdcIn;
        c.zR += rtOut;
        c.zF += ftOut;

        usdc.safeTransferFrom(msg.sender, address(this), usdcIn);
        c.ft.mint(address(this), ftOut);
        c.rt.mint(address(this), rtOut);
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
        // The two settled amounts the callback also returns are dropped here: this path
        // writes no registry entry, so there are no parked books for them to reconcile.
        (liquidity,,) = abi.decode(
            poolManager.unlock(
                abi.encode(MintParams({key: vpammKey, ftIsCurrency0: ftIsCurrency0, ftLeg: ftLeg, rtLeg: rtLeg}))
            ),
            (uint128, uint256, uint256)
        );
    }

    /// @notice Writes one currency into the registry and executes its genesis ledger:
    /// draws `X_R` from the float, mints `F_0` and `X_R`, puts `(X_R, Y_F)` into the vpAMM
    /// as a position this contract owns, sends `W_F` to the Issuer and parks `Z_F` here.
    /// @dev Gated on the bound `ViFiFactory` alone. Construction is the factory's (D16);
    /// custody, the float and the registry are this contract's, and this is the seam
    /// between them — which is why the money moves here and nowhere else.
    /// @dev `g` arrives already constructed rather than being recomputed: `GenesisMath`
    /// reverts before anything is deployed (DESIGN-createCurrency.md, the two refusals), so
    /// by the time this runs the construction is known feasible.
    /// @dev The draw is `g.xR`, i.e. `(1-zeta)*Delta^gen_U` — the buffer `C_U` stays in the
    /// float. As in `seedVpamm`, the USDC itself does not move: `aU` falls and the value
    /// reappears in the position's mark, which is what keeps nav() conserved.
    function registerCurrency(bytes32 id, Currency memory c, GenesisMath.Genesis memory g) external onlyFactory {
        // Not `_currency(id)`: this is the inverse test, and re-registering would orphan the
        // first entry's two pools and push `id` into `currencyIds` a second time, which
        // nav() would then double-count.
        if (address(currencies[id].ft) != address(0)) revert CurrencyExists(id);
        // `ft`, `rt`, `vpammKey` and `ftIsCurrency0` arrive as four independent facts and
        // this function moves money against all four, so they are checked against each
        // other rather than trusted. A key naming some other pair would have
        // `unlockCallback` size the position off THAT pool's slot0 and `_settle` pay for it
        // out of whatever the core holds of those two currencies; an inverted
        // `ftIsCurrency0` swaps which leg amount is offered as amount0 and mints a position
        // of the wrong size against a correctly-named pool, silently. `onlyFactory` makes
        // both a factory bug rather than an attacker's move — but the core is the side
        // holding the money.
        (address lo, address hi) =
            address(c.ft) < address(c.rt) ? (address(c.ft), address(c.rt)) : (address(c.rt), address(c.ft));
        if (
            V4Currency.unwrap(c.vpammKey.currency0) != lo || V4Currency.unwrap(c.vpammKey.currency1) != hi
                || c.ftIsCurrency0 != (lo == address(c.ft))
        ) revert KeyMismatch(id);
        // The ssAMM key gets the same treatment, which the entry storing a bare `PoolId`
        // made impossible: a hash cannot be recomputed from the parts this contract holds,
        // so the id arrived trusted and unverified — the very gap the vpAMM key's check
        // closes, reappearing on the other book. With the whole key here it closes on both.
        // A key naming some other pair puts `S_G` and the G-book's reserves on a pool that
        // is not this currency's; a key that lost its hook names a REAL v4 pool rather than
        // an error, since `address(0)` in a `PoolKey` is a valid hookless vanilla one — and
        // that pool has no curve to price it and no `shares` row behind it.
        //
        // The hook is read off the bound factory, the only reference the core has: it is
        // the address the deployer chose when they constructed the factory, and the factory
        // is itself once-only and deployer-bound. Reading it back is what makes this a check
        // on the KEY rather than a restatement of it.
        //
        // `fee` and `tickSpacing` are the factory's constants and the core holds no copy, so
        // comparing them by equality could only assert agreement with a second copy invented
        // here. The hook answers instead: `A^ss` is nonzero for exactly the ids
        // `initializePool` was called on, and a `PoolId` is the hash of every field, so one
        // read settles both remaining fields -- and any field a future key gains.
        //
        // That makes the `hooks` clause above SUBSUMED, and it is kept anyway. `PoolId`
        // hashes the `hooks` field too, so a key naming a different hook derives a different
        // id, which necessarily has zero amplification -- the amplification clause alone
        // already refuses everything the `hooks` clause refuses. Measured: deleting the
        // `hooks` clause and keeping this one fails no test (mutation M-13 in the task-5
        // report). It does NOT earn its place on coverage and should not be read as if it
        // did. It is retained because the guarantee that makes it redundant lives outside
        // this contract -- v4's `PoolId` derivation, which we rent -- so if that derivation
        // changed, or if the amplification clause were later narrowed, this is the check
        // still standing. Same standing as the `NoLiquidityMinted` guard below.
        address ssammHook = ISsammHookSource(factory).ssammHook();
        (lo, hi) = address(c.ft) < c.rwaFiat ? (address(c.ft), c.rwaFiat) : (c.rwaFiat, address(c.ft));
        if (
            V4Currency.unwrap(c.ssammKey.currency0) != lo || V4Currency.unwrap(c.ssammKey.currency1) != hi
                || address(c.ssammKey.hooks) != ssammHook || ISsammHook(ssammHook).amplification(c.ssammKey.toId()) == 0
        ) revert KeyMismatch(id);
        // X_R is WAD; the float is USDC 6 dp. The floor can leave under one 6-dp unit of
        // X_R undrawn — both sides of that residue are core-held (the float keeps it, the
        // position is marked with the full X_R), and it is below the smallest amount the
        // float can represent, so there is nothing finer to debit.
        uint256 draw = g.xR / USDC_TO_WAD;
        uint256 max = maxDraw();
        if (draw > max) revert DrawExceedsMax(draw, max);

        aU -= draw;

        c.ft.mint(address(this), g.f0);
        c.rt.mint(address(this), g.xR);
        (uint128 liq, uint256 paid0, uint256 paid1) = abi.decode(
            poolManager.unlock(
                abi.encode(MintParams({key: c.vpammKey, ftIsCurrency0: c.ftIsCurrency0, ftLeg: g.yF, rtLeg: g.xR}))
            ),
            (uint128, uint256, uint256)
        );
        // Defense in depth, and knowingly not reachable from here: a genesis that debited
        // the float, minted F_0 and X_R and deployed nothing must not be allowed to report
        // success. Today v4 refuses first — the key check above forces the pool to be the
        // one the factory initialised in this same transaction, so the core's position is
        // always empty and `Position.update` rejects a zero `liquidityDelta` outright. This
        // guard does not depend on that continuing to be true, and it is the reason the
        // unlock's return value is read rather than discarded.
        if (liq == 0) revert NoLiquidityMinted(id);

        // The entry is PUBLISHED HERE, after the unlock, complete with its three ledgers —
        // not before it and then patched. Two reasons.
        //
        // The registry is never visible in a half-built state, so nothing reached during the
        // unlock can read an entry whose books do not yet exist, and nothing can credit one
        // and have the credit silently destroyed by a later overwrite. That destruction was
        // the shape of the old ordering: publish, unlock, then `entry.zR = ...` with a plain
        // `=`. It is not reachable today — the vpAMM is hookless, `unlockCallback` reaches
        // only `modifyLiquidity` and `_settle`, FT and RT are plain ERC20s with no transfer
        // hook, and `split` is router-gated — so nothing attacker-controlled runs inside the
        // window at all. It is ordered this way because the migration to `PositionManager`
        // puts an external periphery contract in the middle of exactly that window, which is
        // the condition that makes such a callback plausible rather than impossible.
        //
        // And the three ledger fields are written onto the memory struct, so ONE store
        // publishes the whole entry. The factory names `sU`/`zF`/`zR` in its literal because
        // Solidity requires every field; these three lines overwrite all of them
        // unconditionally, which is what keeps them the core's to write.
        //
        // What this does NOT change is the `CurrencyExists` window: the check is at the top
        // and the publish is now after the unlock, so a re-entrant `registerCurrency` at the
        // same id would still push `id` into `currencyIds` twice and make nav double-count.
        // That needs the bound factory, which is itself deployer-gated and once-only, and
        // the old ordering was no safer under that assumption — it produced the same double
        // push. Closing it properly is a guard, not an ordering.
        //
        // `sU` is Theorem 1's P0 mint-leg row, `Delta S_U = +(1-zeta)*Delta^gen_U`
        // (`core-maths.md:596`) — exactly the draw that left the float, so `aU + sU` is
        // conserved across a genesis and the USDC itself never moves. The buffer
        // `C_U = zeta*Delta^gen_U` is deliberately not in it: it stays in `aU` and is
        // already counted there.
        //
        // Both parked books are the difference between what this contract MINTED and what
        // left it, never a balance read. Canon's partition leaves no third place for either
        // token to be: R that is not in the pool is `Z_R` by definition of the R-location
        // invariant, and fiat that is neither pooled nor with the Issuer is `Z_F`. That
        // matters because the settlement does not take the whole offer — v4 sizes the
        // position by liquidity and charges what that liquidity costs, which is a few wei
        // under each leg — and `zR = 0` would leave those wei a third R location with no
        // term in `S_R = X_R + Z_R`. Canon's own `Z_R >= 0` has the term; Proposition 7(i)'s
        // `Z_R = 0` is the ideal construction's arithmetic, which does not model v4's
        // rounding. Measured at this fixture's genesis: 21,854 wei of R and 4 wei of F.
        //
        // Both subtractions are the right way round by construction — `g.f0 = g.yF + g.wF +
        // g.zF` and the pool is offered `g.yF`, `g.xR` — and an over-consuming settlement
        // would underflow here rather than book a wrong number.
        (uint256 ftPooled, uint256 rtPooled) = c.ftIsCurrency0 ? (paid0, paid1) : (paid1, paid0);
        c.sU = draw;
        c.zR = g.xR - rtPooled;
        c.zF = g.f0 - ftPooled - g.wF;
        currencies[id] = c;
        currencyIds.push(id);

        IERC20(address(c.ft)).safeTransfer(c.issuer, g.wF);
    }

    /// @notice v4's settlement callback. Mints the full-range position and pays for it.
    /// @dev Only the PoolManager may call this: it is the one entry point that moves the
    /// core's tokens without a deployer gate, and it is only safe because v4 has already
    /// established a lock before calling back.
    /// @dev The pool comes in on the payload, so this one body serves both `seedVpamm` and
    /// `registerCurrency`. `msg.sender` is this contract for the `modifyLiquidity` call, so
    /// the position is keyed to the core regardless of which of the two drove the unlock.
    /// @dev Taking the key from the payload rather than from storage does NOT widen the
    /// surface: v4 calls `unlockCallback` only on the address that called `unlock`, so the
    /// only bytes that can arrive here are bytes this contract itself passed.
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        MintParams memory m = abi.decode(data, (MintParams));
        (int24 lower, int24 upper) = _fullRange(m.key.tickSpacing);
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(m.key.toId());
        uint128 liq = LiquidityAmounts.getLiquidityForAmounts(
            sqrtPriceX96,
            TickMath.getSqrtPriceAtTick(lower),
            TickMath.getSqrtPriceAtTick(upper),
            m.ftIsCurrency0 ? m.ftLeg : m.rtLeg,
            m.ftIsCurrency0 ? m.rtLeg : m.ftLeg
        );
        poolManager.modifyLiquidity(
            m.key,
            IPoolManager.ModifyLiquidityParams({
                tickLower: lower, tickUpper: upper, liquidityDelta: int256(uint256(liq)), salt: bytes32(0)
            }),
            ""
        );
        // The two settled amounts ride back with the liquidity because `registerCurrency`
        // books its parked books off them: what the core minted minus what the pool took.
        // Reading the difference off `balanceOf` instead would make those ledgers — which
        // nav marks — movable by anyone willing to donate a token to this contract.
        uint256 paid0 = _settle(m.key.currency0);
        uint256 paid1 = _settle(m.key.currency1);
        return abi.encode(liq, paid0, paid1);
    }

    /// @dev Pays whatever the position owes by syncing, transferring and settling, and
    /// returns what it paid. A currency the core does NOT owe is skipped rather than
    /// settled: v4 refuses to close the lock while any delta is nonzero, so paying the wrong
    /// currency here cannot pass silently — the untouched one still reverts the whole
    /// unlock. That skip returns zero, which is the truthful answer for a leg the pool took
    /// nothing of.
    function _settle(V4Currency leg) internal returns (uint256 paid) {
        int256 owed = poolManager.currencyDelta(address(this), leg);
        if (owed >= 0) return 0;
        poolManager.sync(leg);
        // forge-lint: disable-next-line(unsafe-typecast) , the early return above leaves owed strictly negative, so -owed is a positive int256 and every positive int256 fits in uint256
        paid = uint256(-owed);
        IERC20(V4Currency.unwrap(leg)).safeTransfer(address(poolManager), paid);
        poolManager.settle();
    }

    /// @dev The widest range the given tick spacing admits. Full-range is what makes the
    /// position a constant-product book over the whole price domain, so navLP() never has
    /// to reason about the position being out of range.
    /// @dev Takes the spacing rather than reading `vpammKey`, because each registry entry
    /// carries its own.
    function _fullRange(int24 spacing) internal pure returns (int24 lower, int24 upper) {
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
        (int24 lower, int24 upper) = _fullRange(vpammKey.tickSpacing);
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

    /// @notice The booked value of the core's vpAMM position for a registered currency,
    /// USDC 6 dp.
    /// @dev The id-taking mirror of `navLP()` above, reading the registry entry's own
    /// `vpammKey`/`ftIsCurrency0` and its own `D` instead of the single-currency storage.
    /// Every remark on the no-arg version carries: ledger-based rather than balance-based,
    /// marked with core-maths section 3 Definition 4 rather than at par, floored to 6 dp.
    /// @dev Neither of that version's two early returns is repeated, because neither state
    /// is reachable through the registry. `registerCurrency` writes the entry, initialises
    /// nothing (the factory has already opened the pool) and mints the position in one
    /// transaction, refusing a zero-liquidity mint by name (`NoLiquidityMinted`) -- so a
    /// registered id always names an initialised pool holding a live position, and an
    /// unregistered one reverts `UnknownCurrency` out of `_currency`, which is the right
    /// answer to a question about a currency that does not exist.
    function navLP(bytes32 id) public view returns (uint256) {
        Currency storage c = _currency(id);
        (int24 lower, int24 upper) = _fullRange(c.vpammKey.tickSpacing);
        PoolId pid = c.vpammKey.toId();
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(pid);
        (uint128 liq,,) = poolManager.getPositionInfo(pid, address(this), lower, upper, bytes32(0));
        (uint256 amt0, uint256 amt1) = LiquidityAmounts.getAmountsForLiquidity(
            sqrtPriceX96, TickMath.getSqrtPriceAtTick(lower), TickMath.getSqrtPriceAtTick(upper), liq
        );
        (uint256 ftAmt, uint256 rtAmt) = c.ftIsCurrency0 ? (amt0, amt1) : (amt1, amt0);
        // `D` read once and shared by both marks, which is what `vR`/`vF` do for the
        // singleton -- the two must divide by the SAME denominator or the pair is not
        // Definition 4's linear family any more.
        uint256 d = dMark(id);
        return (Math.mulDiv(rtAmt, rho(id), d) + Math.mulDiv(ftAmt, 1e18, d)) / USDC_TO_WAD;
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
    /// @dev ADDITIVE over BOTH books -- the legacy singleton `vpammKey` position and every
    /// registry currency's -- not one or the other. `registerCurrency` debits `A_U` to fund
    /// a registry position, so a `nav()` reading only the singleton reported every genesis
    /// as an outright loss of the whole `X_R` draw; `MetaVifiFloatStrategy._harvestAndReport`
    /// hands this number straight to Yearn, where that books against the LPs' shares. The
    /// mirror-image error is a `nav()` that enumerates the registry INSTEAD of the
    /// singleton, which drops the legacy position the milestone-1 construction path still
    /// deploys into. Both terms stay until that path is retired.
    /// @dev Nothing is double-counted, and disjointness is what guarantees it rather than a
    /// check here. The singleton term marks the pool over this contract's own immutable
    /// `ft`/`rt`; each registry term marks the pool over an FT/RT pair `ViFiFactory` CREATEd
    /// for that entry alone. `registerCurrency` refuses a `vpammKey` naming any pair but the
    /// entry's own (`KeyMismatch`) and refuses a second entry at an id already in
    /// `currencyIds` (`CurrencyExists`), so no two terms can name one pool -- and each
    /// term's `D` is built from its own pair's supplies, so no two share a denominator
    /// either.
    /// @dev UNBOUNDED ENUMERATION. The registry has no cap, so this loop's cost grows with
    /// every currency registered and there is a count past which `nav()` cannot be called at
    /// all. That is `Valuations.nav`'s own growth problem, protocol#37's to rule on, and out
    /// of scope for the POC -- recorded here because the float strategy calls this on every
    /// Yearn report, which makes the ceiling a liveness bound and not merely a view's.
    function nav() public view returns (uint256) {
        uint256 total = aU + navLP();
        uint256 n = currencyIds.length;
        for (uint256 i = 0; i < n; i++) {
            total += navLP(currencyIds[i]);
        }
        return total;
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
