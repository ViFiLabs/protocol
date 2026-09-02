// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {BeforeSwapDelta} from "v4-core/src/types/BeforeSwapDelta.sol";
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
/// @dev Swap pricing is deliberately absent here and arrives in the next task;
/// `beforeSwap` names itself unimplemented rather than returning a zero delta, which would
/// let v4 fill a swap the curve never priced.
/// @dev There is no `BaseHook` in the vendored v4-periphery (D28), so this implements
/// `IHooks` directly -- inherited rather than restated, so a signature that drifted from
/// v4's would fail to compile instead of silently never being called. Every callback is
/// guarded on the PoolManager.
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
    error HookNotImplemented();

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
        if (supply == 0) {
            sharesMinted = dAfter;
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
        totalShares[id] = supply + sharesMinted;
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

    /// @dev The custom curve, and the next task's. Left naming itself rather than returning
    /// a zero delta: a zero delta tells v4 to fill the swap out of tick liquidity that does
    /// not exist.
    function beforeSwap(address, PoolKey calldata, IPoolManager.SwapParams calldata, bytes calldata)
        external
        view
        onlyPoolManager
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        revert HookNotImplemented();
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

    /// @dev Token units -> WAD, and the ONE place in this contract where the decimal gap is
    /// crossed. `SsammMath` is WAD-native and asset-blind; the reserves are token units; two
    /// independent conversions of an 18-dp / 6-dp pair is precisely the defect that produced
    /// two separate zero-leg bugs in this design's predecessor, so every call site goes
    /// through here rather than scaling inline.
    function _toWad(PoolId id, bool isCurrency0, uint256 amount) internal view returns (uint256) {
        PoolConfig storage c = config[id];
        return amount * (isCurrency0 ? c.wadScale0 : c.wadScale1);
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
}
