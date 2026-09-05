// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {BeforeSwapDelta, toBeforeSwapDelta} from "v4-core/src/types/BeforeSwapDelta.sol";
import {Currency as V4Currency} from "v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {CurrencySettler} from "v4-core/test/utils/CurrencySettler.sol";
import {SsammMath} from "./SsammMath.sol";

/// @notice The ssAMM as a Uniswap v4 custom curve (DESIGN-custody.md D19-D22, D28, D30).
/// The pool carries NO tick liquidity: the hook custodies both reserves itself, inside the
/// PoolManager as ERC-6909 claims, and prices swaps against them. `beforeAddLiquidity`
/// therefore exists only to refuse a position, which would otherwise be minted into a pool
/// nothing can price.
/// @dev ONE hook serves every currency, keyed by `PoolId` (D30): a hook's permissions live
/// in its address bits, so each instance needs a mined CREATE2 salt, which a contract cannot
/// do at runtime -- a per-currency hook would make `createCurrency` undeployable.
/// @dev The Issuer's G-book claim `S_G` is the `shares` row (D22, reversing D13). With the
/// reserves inside the hook there is no LP token to hand over, so the claim has to be
/// recorded where the reserves are.
/// @dev Swaps are priced in `beforeSwap` against those reserves and settled from them, so
/// the delta the hook returns REPLACES v4's own pricing rather than adjusting it. A zero
/// delta would tell v4 to fill the swap out of tick liquidity that does not exist.
/// @dev There is no `BaseHook` in the vendored v4-periphery (D28), so this implements
/// `IHooks` directly -- inherited rather than restated, so a signature that drifted from
/// v4's would fail to compile instead of silently never being called. Every callback is
/// guarded on the PoolManager.
/// @dev **Competing-`PoolKey` trust assumption (D36), written down rather than guarded
/// because no hook can guard it.** `PoolManager.initialize` is permissionless, so anyone may
/// stand up a rival v4 pool over the same two token addresses with a different hook, or with
/// none at all -- v4 keys a pool by the FULL `PoolKey` (both currencies, the fee, the tick
/// spacing AND the hook address), so that rival pool has a different `PoolId` and is a
/// wholly separate contract-level object. What an attacker CANNOT do is touch this pool's
/// reserves, shares or price through it: `balances`, `totalShares` and `shares` here are all
/// keyed by THIS pool's own `PoolId`, so a rival key can only ever address a reserve bucket
/// this hook has never written to. The residual risk lands on whoever resolves "the pool for
/// this pair" by token addresses alone rather than by the registered key -- a router or a
/// user, not this contract. `MetaVifi.Currency.ssammKey` is the protocol's own defence
/// against that: every first-party path (`seedCurrency`, `ViFiRouter`) reads the pool to swap
/// against from the registry's stored key rather than deriving one from the two token
/// addresses, so it can never be pointed at the rival pool by construction.
contract SSAMMHook is IHooks, IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using CurrencySettler for V4Currency;

    /// @notice A pool's registration: `A^ss` plus the two token-unit-to-WAD scale factors
    /// the curve is fed through.
    /// @dev `amplification == 0` IS the unconfigured marker, which is why `initializePool`
    /// refuses to store a zero.
    struct PoolConfig {
        uint256 amplification;
        uint256 wadScale0; // 10 ** (18 - decimals(currency0))
        uint256 wadScale1;
    }

    /// @notice Both legs of one pool, in TOKEN units -- never WAD. FT is 18 dp and the fiat
    /// leg 6, and conflating the two is the decimal bug this design has already hit twice.
    struct Reserves {
        uint256 amount0;
        uint256 amount1;
    }

    /// @notice What `unlockCallback` needs to move a deposit or a withdrawal, carried
    /// through `unlock` because v4 admits token movement only inside a lock.
    /// @dev `payer` is the depositor on the way in and the recipient on the way out; it is
    /// always the `addLiquidity` / `removeLiquidity` caller, never a free parameter.
    struct LiquidityCallback {
        PoolKey key;
        address payer;
        uint256 amount0;
        uint256 amount1;
        bool isAdd;
    }

    error NotPoolManager();
    error NotDeployer();
    error NotFactory();
    error FactoryAlreadySet();
    error ZeroFactory();
    error ZeroDeployer();
    error NotThisHook();
    error PoolNotConfigured();
    error PoolAlreadyConfigured();
    error NoLiquidityToAdd();
    error ZeroShareRecipient();
    error TickLiquidityUnsupported();
    error ZeroAmplification();
    error InsufficientShares();
    error UnsupportedDecimals(address token, uint8 decimals);
    error InsufficientReserves();
    error SwapAmountTooLarge();
    error SwapAmountTooSmall();
    error InvariantNotRestored();
    error HookNotImplemented();
    error InsufficientInitialLiquidity();

    /// @dev The largest amount either leg of a swap may carry, in token units AND in WAD.
    /// `amountSpecified` is free input, and v4 settles in `int128`, so nothing above this can
    /// be paid whatever the curve says. The WAD half is the one that does real work: a 6-dp
    /// leg scales up by 1e12 on the way in, so an amount that fits a token-unit `int128` can
    /// still overflow the SCALING itself -- measured, an exact-input swap of 1e70 fiat units
    /// reverts `Panic(0x11)` from `_toWad` with this bound removed, which is exactly the
    /// anonymous failure an unpriceable trade must not produce.
    uint256 internal constant MAX_SWAP_AMOUNT = uint256(uint128(type(int128).max));

    /// @dev The most wei `_solveReserve` may add to a solved reserve before it gives up and
    /// reverts. `d` is increasing in both its reserves, so the correction always terminates on
    /// its own -- this is a gas cap and a backstop, not a correctness knob, and past it the
    /// swap fails loudly rather than settling on an invariant it did not restore. The measured
    /// worst over 320_000 sampled trades (A from 1 to 10_000, reserves 1e3 to 1e27 WAD, skew to
    /// 1e24:1) is TWO; this carries one wei of headroom over that.
    /// @dev Re-measured against the regime the deep walks actually live in, since a uniform
    /// sample over that whole grid draws `A = 1` once in ten thousand: 120_000 trades with `A`
    /// in 1..8, both legs 18 dp, and an exact-input trade against near-balanced reserves of
    /// 1e18 to 1e23 WAD split 20.9% / 78.9% / 0.152% across walk depths 0 / 1 / 2, with
    /// nothing at 3 or beyond. The bound's own liveness is measured too, by mutation: at 1
    /// `test_swap_correctsMoreThanOneWeiWhenTheSolverNeedsIt` reverts `InvariantNotRestored`;
    /// at 2 the whole suite is green. So 3 is one wei clear of the deepest walk any test
    /// drives, and `InvariantNotRestored` is unreached at it -- see `_solveReserve`.
    uint256 internal constant MAX_RESERVE_CORRECTION = 3;

    /// @notice Shares permanently locked out of `addLiquidity`'s first deposit on every pool
    /// (D36), sized on UniswapV2Pair's own `MINIMUM_LIQUIDITY`.
    /// @dev This is NOT a defence against the classic first-depositor donation/inflation
    /// attack -- that attack works by moving the share PRICE, and this pool's price is read
    /// from `balances[id]` (`beforeSwap`, `addLiquidity`), its own ledger, never from a token
    /// balance, so a bare token donation cannot move it here. What this locks is
    /// `totalShares[id]` returning to exactly zero: without it, the sole holder right after
    /// genesis could burn the entire supply and leave `supply == 0`, and the next
    /// `addLiquidity` on that `PoolId` would take the `supply == 0` branch again, minting a
    /// fresh `D` as though the pool had never been funded -- i.e. the pool becomes
    /// re-initializable. Locked to `address(0)` rather than to this contract, mirroring
    /// UniswapV2Pair exactly: nothing can ever call `removeLiquidity` as the zero address, so
    /// the credit is unspendable by construction rather than by a convention this contract
    /// would have to keep enforcing.
    uint256 public constant MINIMUM_LIQUIDITY = 1000;

    IPoolManager public immutable poolManager;

    /// @notice The operator that owns this hook's configuration, and the only address that
    /// may bind the factory.
    /// @dev A constructor ARGUMENT, deliberately, where `MetaVifi` takes `msg.sender`. That
    /// pattern is written for a contract deployed with plain `CREATE`, where `msg.sender` is
    /// the operator. This hook cannot be: D28 makes CREATE2 mining mandatory, because the
    /// permission bits live in the address -- and `forge script`'s `new X{salt: ...}` routes
    /// through the canonical deterministic-deployment proxy, so `msg.sender` in here is that
    /// proxy. Taking `msg.sender` would bind the pointer to a contract that can only CREATE2
    /// and will never call `setFactory`, on an address that cannot be changed without
    /// re-mining. Naming the operator explicitly is what makes the hook deployable by any
    /// route; the miner already accounts for it, since the argument is part of the initcode
    /// it hashes.
    address public immutable deployer;

    /// @notice ViFiFactory, the only address allowed to call `initializePool`. Zero until
    /// `setFactory` binds it.
    address public factory;

    mapping(PoolId => PoolConfig) internal config;
    mapping(PoolId => Reserves) internal balances;

    /// @notice The G-book's total claim on one pool, `S_G` summed over its holders.
    mapping(PoolId => uint256) public totalShares;

    /// @notice One account's claim on one pool. The Issuer's row is `S_G` (D22).
    mapping(PoolId => mapping(address => uint256)) public shares;

    /// @dev v4 validates a hook's declared permissions against its address bits at
    /// deployment, not at first use, so a hook deployed at an unmined address fails here
    /// rather than by never being called.
    /// @dev The zero check runs BEFORE the permission validation so it fires at any address,
    /// not only a mined one -- a hook constructed with no one able to bind its factory is
    /// dead, and its address cannot be reused without re-mining.
    constructor(IPoolManager pm, address deployer_) {
        if (deployer_ == address(0)) revert ZeroDeployer();
        poolManager = pm;
        deployer = deployer_;
        Hooks.validateHookPermissions(IHooks(address(this)), getHookPermissions());
    }

    modifier onlyPoolManager() {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        _;
    }

    modifier onlyFactory() {
        if (msg.sender != factory) revert NotFactory();
        _;
    }

    /// @notice One-time binding of the currency factory. Mirrors `MetaVifi.setFactory`:
    /// callable only by the deploying address, and only once.
    /// @dev It cannot be a constructor argument for the same reason `MetaVifi`'s cannot --
    /// `ViFiFactory` takes this hook as an immutable, so the hook exists first.
    function setFactory(address factory_) external {
        if (msg.sender != deployer) revert NotDeployer();
        if (factory != address(0)) revert FactoryAlreadySet();
        if (factory_ == address(0)) revert ZeroFactory();
        factory = factory_;
    }

    /// @notice The permission set, which must equal the bottom 14 bits of this contract's
    /// address. `beforeAddLiquidity` is on solely to refuse tick liquidity;
    /// `beforeSwap` + `beforeSwapReturnDelta` are the custom curve.
    function getHookPermissions() public pure returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            beforeInitialize: false,
            afterInitialize: false,
            beforeAddLiquidity: true,
            afterAddLiquidity: false,
            beforeRemoveLiquidity: false,
            afterRemoveLiquidity: false,
            beforeSwap: true,
            afterSwap: false,
            beforeDonate: false,
            afterDonate: false,
            beforeSwapReturnDelta: true,
            afterSwapReturnDelta: false,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    /// @notice Records `A^ss` for a pool and freezes the decimal scale of both its legs.
    /// Callable once per `PoolId`.
    /// @dev Gated on the bound factory, and the gate is not about `A`. The two leg addresses
    /// in a `PoolKey` are free input: ungated, anyone could make an attacker-written ERC-20 a
    /// leg of a pool this hook custodies, which puts a hostile `transferFrom` inside this
    /// contract's own `unlock` and inside v4's `sync -> settle` window. No drain was found
    /// through it -- claims are per currency, `burn` authorises on `msg.sender == from`, and
    /// deltas must net to zero -- but "no drain found" is not a security boundary, and
    /// deciding which tokens this hook ever touches is the factory's job. It also makes the
    /// grief recoverable: a currency whose key was squatted can be reissued by the factory
    /// rather than needing a fresh FT.
    /// @dev The key must name THIS hook. A key naming another has a different `PoolId`, so
    /// configuring it could only ever produce a reserve bucket no swap of ours reaches.
    /// @dev Both scales are read into locals FIRST, and only then is anything written. Each
    /// `_wadScale` calls out to a token this contract has never seen, so no storage may be
    /// live while one is outstanding -- a half-written config publishes a pool whose second
    /// leg still scales to zero. Writing `amplification` first and the scales after is the
    /// version of this that looks fixed and is not: the once-only check passes, and the
    /// window merely moves. The once-only check sits after both reads for the same reason,
    /// so a re-entrant registration of the same id is caught rather than overwritten.
    function initializePool(PoolKey calldata key, uint256 a) external onlyFactory {
        if (a == 0) revert ZeroAmplification();
        if (address(key.hooks) != address(this)) revert NotThisHook();

        uint256 scale0 = _wadScale(key.currency0);
        uint256 scale1 = _wadScale(key.currency1);

        PoolId id = key.toId();
        if (config[id].amplification != 0) revert PoolAlreadyConfigured();
        config[id] = PoolConfig({amplification: a, wadScale0: scale0, wadScale1: scale1});
    }

    /// @notice Deposits both legs from the caller and credits `to` a share of the pool.
    /// @dev The first deposit mints `D` itself, which at balanced reserves is exactly the
    /// two legs summed in WAD. Every later deposit is pro-rata on `D`:
    /// `shares = totalShares * (D_after - D_before) / D_before`. Pro-rata on the SUM of the
    /// legs would be a different rule -- it would pay the same for a skewed deposit as for a
    /// balanced one of equal size, which is value the pool did not receive.
    /// @dev The caller always PAYS; `to` decides who is CREDITED. The two come apart in
    /// `seedCurrency` (Task 5), where the factory holds the Issuer's `W_F` for the length of
    /// one call and the Issuer must end up holding `S_G` -- and this ledger has no transfer
    /// and no admin move, so a claim credited to the wrong address is stranded for good.
    /// Splitting them here rather than adding a transfer keeps the ledger append-only.
    /// @dev Still permissionless: a later Guarantor adding liquidity is a legitimate path,
    /// and `to` changes only who is credited for tokens the caller is already paying.
    /// @dev Rounding floors, so the residue stays with the pool rather than with the
    /// depositor.
    /// @dev The first deposit additionally locks `MINIMUM_LIQUIDITY` to `address(0)` (D36;
    /// see the constant's own NatSpec for what that does and does not defend against), so
    /// the depositor is credited `dAfter - MINIMUM_LIQUIDITY` rather than the whole of `D`.
    /// `totalShares[id]` still ends up at `dAfter` -- the lock is a split of the first
    /// mint, not a reduction of it.
    function addLiquidity(PoolKey calldata key, uint256 amount0, uint256 amount1, address to)
        external
        returns (uint256 sharesMinted)
    {
        PoolId id = key.toId();
        uint256 a = config[id].amplification;
        if (a == 0) revert PoolNotConfigured();
        if (to == address(0)) revert ZeroShareRecipient();
        if (amount0 == 0 || amount1 == 0) revert NoLiquidityToAdd();

        Reserves memory r = balances[id];
        uint256 supply = totalShares[id];
        uint256 dAfter = SsammMath.d(_toWad(id, true, r.amount0 + amount0), _toWad(id, false, r.amount1 + amount1), a);
        uint256 locked;
        if (supply == 0) {
            if (dAfter <= MINIMUM_LIQUIDITY) revert InsufficientInitialLiquidity();
            locked = MINIMUM_LIQUIDITY;
            sharesMinted = dAfter - MINIMUM_LIQUIDITY;
            shares[id][address(0)] += MINIMUM_LIQUIDITY;
        } else {
            uint256 dBefore = SsammMath.d(_toWad(id, true, r.amount0), _toWad(id, false, r.amount1), a);
            // D is strictly increasing in both reserves, so `dAfter > dBefore` holds for any
            // deposit large enough to move it past Newton's 1-wei tolerance. Written as a
            // comparison rather than as a bare subtraction so a deposit too small to move it
            // reverts by name instead of underflowing.
            sharesMinted = dAfter > dBefore ? Math.mulDiv(supply, dAfter - dBefore, dBefore) : 0;
        }
        if (sharesMinted == 0) revert NoLiquidityToAdd();

        balances[id] = Reserves({amount0: r.amount0 + amount0, amount1: r.amount1 + amount1});
        totalShares[id] = supply + sharesMinted + locked;
        shares[id][to] += sharesMinted;

        poolManager.unlock(
            abi.encode(
                LiquidityCallback({key: key, payer: msg.sender, amount0: amount0, amount1: amount1, isAdd: true})
            )
        );
    }

    /// @notice Burns a share of the pool and returns that fraction of BOTH reserves.
    /// @dev The balanced unwind, and deliberately not a curve computation: a pro-rata claim
    /// on the reserves is exactly what a share is, and pricing it would let a withdrawal
    /// move the pool off its own invariant.
    /// @dev Rounding floors on both legs, so the residue stays with the remaining holders.
    function removeLiquidity(PoolKey calldata key, uint256 sharesToBurn)
        external
        returns (uint256 amount0, uint256 amount1)
    {
        PoolId id = key.toId();
        if (config[id].amplification == 0) revert PoolNotConfigured();
        uint256 held = shares[id][msg.sender];
        if (sharesToBurn == 0 || sharesToBurn > held) revert InsufficientShares();

        Reserves memory r = balances[id];
        uint256 supply = totalShares[id];
        amount0 = Math.mulDiv(r.amount0, sharesToBurn, supply);
        amount1 = Math.mulDiv(r.amount1, sharesToBurn, supply);

        balances[id] = Reserves({amount0: r.amount0 - amount0, amount1: r.amount1 - amount1});
        totalShares[id] = supply - sharesToBurn;
        shares[id][msg.sender] = held - sharesToBurn;

        poolManager.unlock(
            abi.encode(
                LiquidityCallback({key: key, payer: msg.sender, amount0: amount0, amount1: amount1, isAdd: false})
            )
        );
    }

    /// @notice Moves the two legs, inside the lock v4 requires for any token movement.
    /// @dev Reachable only from this contract's own `unlock` calls: v4 calls `unlockCallback`
    /// on the address that called `unlock` and on no other, so the PoolManager guard is what
    /// makes the payload trustworthy rather than free calldata.
    /// @dev On the way in the pair is pulled from the depositor into the PoolManager and
    /// taken back as ERC-6909 claims, which is the form the reserves are held in -- so a
    /// swap can pay its output by burning them without an ERC-20 transfer. On the way out
    /// the claims are burnt and the pair leaves as real tokens.
    function unlockCallback(bytes calldata data) external onlyPoolManager returns (bytes memory) {
        LiquidityCallback memory c = abi.decode(data, (LiquidityCallback));
        if (c.isAdd) {
            c.key.currency0.settle(poolManager, c.payer, c.amount0, false);
            c.key.currency1.settle(poolManager, c.payer, c.amount1, false);
            c.key.currency0.take(poolManager, address(this), c.amount0, true);
            c.key.currency1.take(poolManager, address(this), c.amount1, true);
        } else {
            c.key.currency0.settle(poolManager, address(this), c.amount0, true);
            c.key.currency1.settle(poolManager, address(this), c.amount1, true);
            c.key.currency0.take(poolManager, c.payer, c.amount0, false);
            c.key.currency1.take(poolManager, c.payer, c.amount1, false);
        }
        return "";
    }

    /// @dev The pool has no tick liquidity and never will: the hook prices against its own
    /// reserves, so a position minted here would earn nothing and be unpriceable, silently.
    /// This callback exists for no other purpose.
    function beforeAddLiquidity(address, PoolKey calldata, IPoolManager.ModifyLiquidityParams calldata, bytes calldata)
        external
        view
        onlyPoolManager
        returns (bytes4)
    {
        revert TickLiquidityUnsupported();
    }

    /// @notice The custom curve: prices one swap against this pool's own reserves and pays it
    /// out of them. `beforeSwapReturnDelta` is what makes the returned delta REPLACE v4's
    /// pricing rather than adjust it, which it has to -- the pool carries no tick liquidity
    /// for v4 to price against.
    /// @dev Both swap types are priced. The SPECIFIED leg is whichever `amountSpecified`
    /// names: the input on an exact-input swap, the output on an exact-output one, which is
    /// why the two sign pairs below are mirrored rather than shared. The rule underneath both
    /// is one rule -- the hook is OWED the input (positive; the swapper pays it) and OWES the
    /// output (negative; the swapper receives it) -- and returning the specified delta as
    /// exactly `-amountSpecified` is what leaves v4 a zero-amount swap to run.
    /// @dev `f^ss = 0`, so there is no fee term. `A` is read from THIS pool's row: one hook
    /// serves every currency (D30), so a constant, or another pool's `A`, prices a curve the
    /// reserves are not on.
    /// @dev `params.sqrtPriceLimitX96` is ACCEPTED AND IGNORED, and cannot be otherwise here.
    /// The hook zeroes the swap amount, and `Pool.swap` returns on a zero amount BEFORE it
    /// validates the limit, so the field never reaches the code that would enforce it. A
    /// caller therefore gets NO slippage protection from it: protection has to come from the
    /// router's own `amountOutMinimum`, which `V4Router` already carries (D29). Enforcing the
    /// limit in here would be a second slippage mechanism competing with that one, against a
    /// price the pool's own slot0 no longer tracks -- the curve is the hook's reserves, and
    /// nothing moves slot0 when they move.
    /// @dev A trade the curve cannot price reverts from wherever it failed, deliberately.
    /// `SsammMath` names `DidNotConverge` (extreme skew, which Curve's own solver shares) and
    /// `OutOfDomain` (an unrepresentable pair) precisely so a caller can tell an unpriceable
    /// trade from a defect, and both reach the router intact inside v4's `WrappedError`.
    /// Re-labelling them here as one "unpriceable" error would throw that distinction away
    /// and hide a real bug behind the same selector as a legitimate no-route. What the hook
    /// refuses itself is only what would otherwise reach `SsammMath` as arithmetic rather
    /// than as a curve: an empty pool, a trade that would empty a leg, an amount larger than
    /// v4's own `int128` settlement, and one too small to price at all.
    function beforeSwap(address, PoolKey calldata key, IPoolManager.SwapParams calldata params, bytes calldata)
        external
        onlyPoolManager
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        PoolId id = key.toId();
        uint256 a = config[id].amplification;
        if (a == 0) revert PoolNotConfigured();

        bool zeroForOne = params.zeroForOne;
        Reserves memory r = balances[id];
        (uint256 rIn, uint256 rOut) = zeroForOne ? (r.amount0, r.amount1) : (r.amount1, r.amount0);
        if (rIn == 0 || rOut == 0) revert InsufficientReserves();

        (uint256 amountIn, uint256 amountOut) = _quote(id, a, zeroForOne, rIn, rOut, params.amountSpecified);

        balances[id] = zeroForOne
            ? Reserves({amount0: rIn + amountIn, amount1: rOut - amountOut})
            : Reserves({amount0: rOut - amountOut, amount1: rIn + amountIn});

        // The reserves move as claims, never as tokens: the input arrives as newly minted
        // ERC-6909 and the output is paid by burning the hook's own. Both legs are settled
        // here so that the hook's delta and the delta v4 books against it in `afterSwap` net
        // to zero, which is what lets the swapper's side of the trade stand alone.
        (V4Currency inputCurrency, V4Currency outputCurrency) =
            zeroForOne ? (key.currency0, key.currency1) : (key.currency1, key.currency0);
        inputCurrency.take(poolManager, address(this), amountIn, true);
        outputCurrency.settle(poolManager, address(this), amountOut, true);

        (int128 specified, int128 unspecified) = params.amountSpecified < 0
            ? (_toInt128(amountIn), -_toInt128(amountOut))
            : (-_toInt128(amountOut), _toInt128(amountIn));
        return (IHooks.beforeSwap.selector, toBeforeSwapDelta(specified, unspecified), 0);
    }

    /*  The permission bits below are off, so v4 never calls these. They are external all the
        same, and a hook that answered with its selector would be approving something it had
        not looked at.  */

    function beforeInitialize(address, PoolKey calldata, uint160) external pure returns (bytes4) {
        revert HookNotImplemented();
    }

    function afterInitialize(address, PoolKey calldata, uint160, int24) external pure returns (bytes4) {
        revert HookNotImplemented();
    }

    function afterAddLiquidity(
        address,
        PoolKey calldata,
        IPoolManager.ModifyLiquidityParams calldata,
        BalanceDelta,
        BalanceDelta,
        bytes calldata
    ) external pure returns (bytes4, BalanceDelta) {
        revert HookNotImplemented();
    }

    function beforeRemoveLiquidity(
        address,
        PoolKey calldata,
        IPoolManager.ModifyLiquidityParams calldata,
        bytes calldata
    ) external pure returns (bytes4) {
        revert HookNotImplemented();
    }

    function afterRemoveLiquidity(
        address,
        PoolKey calldata,
        IPoolManager.ModifyLiquidityParams calldata,
        BalanceDelta,
        BalanceDelta,
        bytes calldata
    ) external pure returns (bytes4, BalanceDelta) {
        revert HookNotImplemented();
    }

    function afterSwap(address, PoolKey calldata, IPoolManager.SwapParams calldata, BalanceDelta, bytes calldata)
        external
        pure
        returns (bytes4, int128)
    {
        revert HookNotImplemented();
    }

    function beforeDonate(address, PoolKey calldata, uint256, uint256, bytes calldata) external pure returns (bytes4) {
        revert HookNotImplemented();
    }

    function afterDonate(address, PoolKey calldata, uint256, uint256, bytes calldata) external pure returns (bytes4) {
        revert HookNotImplemented();
    }

    /// @dev The curve, both ways round: returns the pair `(amountIn, amountOut)` in TOKEN
    /// units whichever of the two `amountSpecified` named. `d` is solved from the reserves as
    /// they stand, so every swap prices against the pool's own current invariant.
    /// @dev Rounding favours the pool on both branches -- the output it pays floors, the input
    /// it charges ceils -- so the residue of the 1e12 between an 18-dp and a 6-dp leg stays
    /// with the liquidity rather than with the swapper. That is also why a round trip through
    /// the pair returns strictly less than it sent, with `f^ss = 0` and no fee anywhere.
    function _quote(PoolId id, uint256 a, bool zeroForOne, uint256 rIn, uint256 rOut, int256 amountSpecified)
        private
        view
        returns (uint256 amountIn, uint256 amountOut)
    {
        if (amountSpecified > int256(MAX_SWAP_AMOUNT) || amountSpecified < -int256(MAX_SWAP_AMOUNT)) {
            revert SwapAmountTooLarge();
        }
        bool exactInput = amountSpecified < 0;
        // The specified leg is the INPUT on an exact-input swap and the OUTPUT on an
        // exact-output one, so it is `currency0` exactly when those two flags agree.
        uint256 specifiedWad =
            _toWad(id, exactInput == zeroForOne, uint256(exactInput ? -amountSpecified : amountSpecified));
        if (specifiedWad > MAX_SWAP_AMOUNT) revert SwapAmountTooLarge();

        uint256 rInWad = _toWad(id, zeroForOne, rIn);
        uint256 rOutWad = _toWad(id, !zeroForOne, rOut);
        uint256 dInvariant = SsammMath.d(rInWad, rOutWad, a);

        if (exactInput) {
            amountIn = uint256(-amountSpecified);
            uint256 newInWad = rInWad + specifiedWad;
            uint256 newOutWad = _solveReserve(newInWad, dInvariant, a);
            // `y` is strictly decreasing in `x`, so a solved curve cannot put the new output
            // reserve above the old one. Written as a comparison rather than as a bare
            // subtraction so a solver that did would revert by name instead of underflowing.
            amountOut = _fromWad(id, !zeroForOne, newOutWad < rOutWad ? rOutWad - newOutWad : 0, false);
            if (amountOut == 0) revert SwapAmountTooSmall();
            // Only reachable by draining the output leg to under one of its own token units;
            // refused because a leg at zero leaves a pool `d` can no longer be solved for.
            if (amountOut >= rOut) revert InsufficientReserves();
        } else {
            amountOut = uint256(amountSpecified);
            // Checked BEFORE the curve: `y` goes to zero only as `x` goes to infinity, so the
            // whole leg has no finite price, and `y(0, ...)` divides by zero rather than
            // saying so.
            if (amountOut >= rOut) revert InsufficientReserves();
            uint256 newInWad = _solveReserve(rOutWad - specifiedWad, dInvariant, a);
            amountIn = _fromWad(id, zeroForOne, newInWad > rInWad ? newInWad - rInWad : 0, true);
            // An output too small to charge for would otherwise be handed over free.
            if (amountIn == 0) revert SwapAmountTooSmall();
            if (amountIn > MAX_SWAP_AMOUNT) revert SwapAmountTooLarge();
        }
    }

    /// @dev The counter-reserve on the curve, rounded so the residue stays with the POOL.
    /// @dev `SsammMath.y` closes to within one wei of a root that is irrational, and its
    /// recurrence floors at every step, so its answer lands BELOW that root about seven times
    /// in ten (measured, 3_000 sampled trades). Below the root is the swapper's side of it:
    /// on an exact-input swap the output leg is left short and the swapper is paid a sub-wei
    /// too much, on an exact-output swap the input leg is short and it is charged a sub-wei
    /// too little. Either way `D` falls. The rule that the residue stays protocol-side binds
    /// whatever this POC relaxes about style, and one wei against a 1e21 reserve is immaterial
    /// in size and entirely material in direction -- it is the class of error that compounds.
    /// @dev The correction is DERIVED rather than applied flat. It raises the solved reserve
    /// only while the pool's own invariant is actually short, so the three trades in ten whose
    /// solve already landed on or above the root are charged nothing; a blanket wei would tax
    /// those, and would still be a wei short of the seven sampled trades in a thousand where
    /// `y` lands two wei under the root. The test for shortness is `SsammMath.d` on the
    /// candidate pair, which is the invariant in the terms the contract itself keeps it.
    /// @dev The loop re-checks after every wei rather than trusting the first, because one wei
    /// is NOT always enough to satisfy that test either: at low `A` and heavy skew, roughly
    /// four sampled trades in ten thousand need a second, and
    /// `test_swap_correctsMoreThanOneWeiWhenTheSolverNeedsIt` is one of them.
    /// `MAX_RESERVE_CORRECTION` bounds the walk, and past it `InvariantNotRestored` refuses
    /// the swap rather than letting it settle on an invariant this did not restore.
    /// @dev That revert is UNREACHED at the shipped bound and must not be read as if a test
    /// defended it. No input has been found needing a fourth wei -- the two measurements on
    /// `MAX_RESERVE_CORRECTION` above, 440_000 sampled trades between them, top out at two --
    /// and no test in the suite drives it. It is live code rather than dead: lowering the
    /// bound to 1 makes `test_swap_correctsMoreThanOneWeiWhenTheSolverNeedsIt` revert with
    /// this selector, measured.
    /// @dev It is retained, and it is NOT on the same footing as the subsumed `hooks` clause
    /// in `MetaVifi.registerCurrency`. That one is provably redundant; this one is merely
    /// unobserved. The walk's depth is `y`'s terminal error in wei -- bounded by its `within1`
    /// termination and one floor per step, so about two -- plus up to one more from `d`'s own
    /// one-wei convergence tolerance wherever `dD/dy` is near 1. Both bounds are arguments
    /// about a tail, not a wall: they say a fourth wei is very unlikely, never that it cannot
    /// happen. A guard over a tail has to be a revert, because the alternative is an
    /// under-corrected swap settling silently -- the leak this whole function exists to close.
    /// @dev Direction-agnostic on purpose: `SsammMath` solves a curve and has no notion of a
    /// swapper, and `d` is symmetric in its two reserves, so this reads the same whichever leg
    /// was solved for. Only `beforeSwap` knows which one is the output.
    function _solveReserve(uint256 known, uint256 dInvariant, uint256 a) private pure returns (uint256 solved) {
        solved = SsammMath.y(known, dInvariant, a);
        // A leg solved to nothing is not a reserve pair `d` can be asked about -- it divides by
        // each of them -- so it is handed back untouched for the caller's own
        // `InsufficientReserves` to name, which is where this case landed before there was a
        // correction here to divide by it first. Reachable: `y` floors to zero once the input
        // reserve passes `sqrt(D^3 / 4 A n^n)`, which is inside `MAX_SWAP_AMOUNT`.
        if (solved == 0) return 0;
        // Re-checked after EVERY wei rather than once. One is usually enough and is sometimes
        // two; a single unverified bump would under-correct silently, which is the same leak
        // in a smaller size. `d` is asked about the CANDIDATE pair, so it can exhaust its own
        // budget where that pair is extreme: a trade draining more than ~99.99% of a leg
        // reverts `DidNotConverge` rather than settling. That is the fail-closed posture
        // `beforeSwap` documents, reached one level down, and it is not new here -- the
        // correction has called `d` on this pair since it was introduced.
        for (uint256 added = 0; added <= MAX_RESERVE_CORRECTION; added++) {
            if (SsammMath.d(known, solved, a) >= dInvariant) return solved;
            solved++;
        }
        revert InvariantNotRestored();
    }

    /// @dev Token units -> WAD, and with `_fromWad` below the ONE place in this contract where
    /// the decimal gap is crossed. `SsammMath` is WAD-native and asset-blind; the reserves are
    /// token units; two independent conversions of an 18-dp / 6-dp pair is precisely the
    /// defect that produced two separate zero-leg bugs in this design's predecessor, so every
    /// call site goes through here rather than scaling inline, and both directions read the
    /// one factor `_wadScaleOf` returns.
    function _toWad(PoolId id, bool isCurrency0, uint256 amount) internal view returns (uint256) {
        return amount * _wadScaleOf(id, isCurrency0);
    }

    /// @dev WAD -> token units, the inverse of `_toWad` through the same stored factor: v4
    /// settles in token units, so the curve's answer has to come back down. `roundUp` is the
    /// caller's to choose because the direction that favours the pool differs by leg -- the
    /// output the pool pays rounds DOWN, the input it charges rounds UP.
    function _fromWad(PoolId id, bool isCurrency0, uint256 amountWad, bool roundUp) internal view returns (uint256) {
        uint256 scale = _wadScaleOf(id, isCurrency0);
        return roundUp ? Math.ceilDiv(amountWad, scale) : amountWad / scale;
    }

    /// @dev One leg's frozen scale factor, and the only place a leg is chosen between.
    function _wadScaleOf(PoolId id, bool isCurrency0) private view returns (uint256) {
        PoolConfig storage c = config[id];
        return isCurrency0 ? c.wadScale0 : c.wadScale1;
    }

    /// @dev uint256 -> the `int128` v4 settles in. Through `SafeCast` rather than a plain
    /// cast: a value that did not fit would otherwise wrap into a delta of the opposite sign,
    /// which is a drained pool rather than a failed swap.
    function _toInt128(uint256 amount) private pure returns (int128) {
        return SafeCast.toInt128(SafeCast.toInt256(amount));
    }

    /// @dev Frozen at registration rather than read per call: the factor is a property of the
    /// token, one external call is enough, and a leg whose `decimals()` moved underneath a
    /// live pool would silently re-scale reserves already deposited.
    function _wadScale(V4Currency currency) internal view returns (uint256) {
        address token = V4Currency.unwrap(currency);
        uint8 dec = IERC20Metadata(token).decimals();
        if (dec > 18) revert UnsupportedDecimals(token, dec);
        return 10 ** (18 - dec);
    }

    /// @notice Both legs of a pool, in TOKEN units.
    function reserves(PoolId id) external view returns (uint256 r0, uint256 r1) {
        Reserves memory r = balances[id];
        return (r.amount0, r.amount1);
    }

    /// @notice `A^ss` for a pool, or zero if it was never registered.
    function amplification(PoolId id) external view returns (uint256) {
        return config[id].amplification;
    }

    /// @notice The decimal scales this pool's two legs were FROZEN at, `10 ** (18 - dec)`
    /// each, in the key's own currency order. `(0, 0)` for a pool never configured.
    /// @dev Exposed because `ViFiFactory` needs the same factor twice -- to price the pool at
    /// value parity and to size the Issuer's genesis seed -- and re-deriving it there from a
    /// live `decimals()` made three independent derivations of one number with nothing
    /// checking any of them against the others. The freeze is the whole point (`_wadScale`
    /// says why): a leg whose `decimals()` moves would silently re-scale reserves already
    /// deposited, and a caller reading live would move with it while this contract did not.
    /// Reading it back is what turns that agreement from a comment into a fact.
    function wadScales(PoolId id) external view returns (uint256 scale0, uint256 scale1) {
        PoolConfig storage c = config[id];
        return (c.wadScale0, c.wadScale1);
    }
}
