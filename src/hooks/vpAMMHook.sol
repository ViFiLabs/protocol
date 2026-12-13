// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {BaseHook} from "@uniswap-hooks/src/base/BaseHook.sol";
import {IHookEvents} from "@uniswap-hooks/src/interfaces/IHookEvents.sol";
import {CurrencySettler} from "@uniswap-hooks/src/utils/CurrencySettler.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {SafeCast} from "v4-core/src/libraries/SafeCast.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "v4-core/src/types/BeforeSwapDelta.sol";
import {Currency as V4Currency, CurrencyLibrary} from "v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {IvpAMMHook} from "src/interfaces/IvpAMMHook.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @dev The reserve a pool leg may fall to before the pool's price is read from the pair it held before the
/// withdrawal that took it there. 1e12 wei of an 18-decimal token
uint256 constant VPAMM_DUST = 1e12;

/*
__      __                              _    _             _
\ \    / /                             | |  | |           | |
 \ \  / / __   __ _ _ __ ___  _ __ ___ | |__| | ___   ___ | | __
  \ \/ / '_ \ / _` | '_ ` _ \| '_ ` _ \|  __  |/ _ \ / _ \| |/ /
   \  /| |_) | (_| | | | | | | | | | | | |  | | (_) | (_) |   <
    \/ | .__/ \__,_|_| |_| |_|_| |_| |_|_|  |_|\___/ \___/|_|\_\
       | |
       |_|
*/

/// @notice The hook for every currency's vpAMM pool, FT against RT. Only the core's bound factory may
/// initialize a pool naming it, only MetaVifi may swap, add liquidity or move reserves, and no one may donate
/// @dev v4 passes a hook the address that called swap or modifyLiquidity, not the one that unlocked. The
/// core makes both calls itself, whoever holds the lock, so admitting only MetaVifi covers every
/// protocol path and refuses every other caller.
/// @dev Keeps each pool's two reserves in a ledger that only deposit and withdraw move, backed by the hook's
/// ERC-6909 claims in the PoolManager. Both calls are core-only and each checks the amounts against the pool's
/// price itself.
/// @dev Initialization is gated because a currency's FT and RT addresses are known before createCurrency
/// runs; without the gate anyone could initialize that key first and make the factory's initialize revert
/// for good. The factory is read from the core at call time, so the core's one-shot setFactory is the
/// only authority.
/// @dev Donations are refused because a donation is the only way fees could reach the core's position on
/// a fee-0 pool; refusing them keeps that position's fees at zero.
/// @dev A swap is refused while the pool carries a Uniswap protocol fee in either direction. The fee is set
/// by the PoolManager's protocol fee controller, not by this hook or the core, and it takes a share of each
/// swap's input out of the pool. Refusing every swap while it is set means no fee accrues and no token
/// leaves the core's custody; liquidity changes pay no protocol fee and stay open.
contract vpAMMHook is BaseHook, IvpAMMHook {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using CurrencySettler for V4Currency;
    using CurrencyLibrary for V4Currency;
    using SafeCast for uint256;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     State variables                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The one address this hook admits.
    address internal immutable i_metaVifi;

    /// @dev Each pool's reserves, in the key's currency order.
    mapping(PoolId id => DataTypes.PoolReserves) internal reservesOf;

    /// @dev The pair a pool's price is read from while it is empty or holds under VPAMM_DUST on a leg. Unset
    /// when its currency0 half is zero.
    mapping(PoolId id => DataTypes.PoolReserves) internal lastPriceOf;

    /// @dev Takes only the PoolManager and the core, so the hook is mined after the core is deployed and
    /// before the factory, which takes the hook's address.
    constructor(IPoolManager _poolManager, address _metaVifi) BaseHook(_poolManager) {
        i_metaVifi = _metaVifi;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    External functions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IvpAMMHook
    /// @dev The price the amounts are checked against is read before they land.
    function deposit(PoolKey calldata key, uint256 amount0, uint256 amount1) external {
        _onlyCoreFor(key);
        PoolId id = key.toId();
        uint128 a0 = amount0.toUint128();
        uint128 a1 = amount1.toUint128();
        (uint256 p0, uint256 p1) = priceReserves(id);
        _requireOnPrice(a0, a1, p0, p1);

        DataTypes.PoolReserves memory r = reservesOf[id];
        uint128 n0 = r.reserve0 + a0;
        uint128 n1 = r.reserve1 + a1;
        _requireBalanced(n0, n1);
        reservesOf[id] = DataTypes.PoolReserves(n0, n1);
        if (n0 >= VPAMM_DUST && n1 >= VPAMM_DUST) delete lastPriceOf[id];

        // The core has already paid both legs and minted this hook the same amount as claims.
        _requireClaims(key.currency0, n0);
        _requireClaims(key.currency1, n1);
        emit IHookEvents.HookModifyLiquidity(PoolId.unwrap(id), msg.sender, -amount0.toInt128(), -amount1.toInt128());
    }

    /// @inheritdoc IvpAMMHook
    /// @dev The amounts are checked against the live reserves, never the stored price.
    function withdraw(PoolKey calldata key, uint256 amount0, uint256 amount1) external {
        _onlyCoreFor(key);
        PoolId id = key.toId();
        uint128 a0 = amount0.toUint128();
        uint128 a1 = amount1.toUint128();
        DataTypes.PoolReserves memory r = reservesOf[id];
        _requireOnPrice(a0, a1, r.reserve0, r.reserve1);

        uint128 n0 = r.reserve0 - a0;
        uint128 n1 = r.reserve1 - a1;
        _requireBalanced(n0, n1);
        reservesOf[id] = DataTypes.PoolReserves(n0, n1);
        // A leg left under VPAMM_DUST makes the live ratio a rounding artefact, so the pair it came from keeps
        // pricing the pool. A pair already stored stays.
        if ((n0 < VPAMM_DUST || n1 < VPAMM_DUST) && r.reserve0 != 0 && lastPriceOf[id].reserve0 == 0) {
            lastPriceOf[id] = r;
        }

        key.currency0.settle(poolManager, address(this), a0, true);
        key.currency0.take(poolManager, msg.sender, a0, false);
        key.currency1.settle(poolManager, address(this), a1, true);
        key.currency1.take(poolManager, msg.sender, a1, false);

        _requireClaims(key.currency0, n0);
        _requireClaims(key.currency1, n1);
        emit IHookEvents.HookModifyLiquidity(PoolId.unwrap(id), msg.sender, amount0.toInt128(), amount1.toInt128());
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Hooks                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Admits only the core's bound factory, so no one can open a currency's vpAMM before genesis does.
    function _beforeInitialize(address sender, PoolKey calldata, uint160) internal view override returns (bytes4) {
        if (sender != MetaVifi(i_metaVifi).factory()) revert Errors.vpAMM__UnauthorizedvpAMMInitialize(sender);
        return this.beforeInitialize.selector;
    }

    /// @dev Admits only the core, and only while the pool's protocol fee is zero in both directions. The
    /// returned delta is zero, so the swap prices on the pool's own liquidity as a hookless pool would.
    function _beforeSwap(address sender, PoolKey calldata key, SwapParams calldata, bytes calldata)
        internal
        view
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        if (sender != i_metaVifi) revert Errors.vpAMM__UnauthorizedvpAMMSwap(sender);
        (,, uint24 protocolFee,) = poolManager.getSlot0(key.toId());
        if (protocolFee != 0) revert Errors.vpAMM__ProtocolFeeSet(protocolFee);
        return (this.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    /// @dev Admits only the core, so the core's position is the pool's only liquidity.
    function _beforeAddLiquidity(address sender, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        internal
        view
        override
        returns (bytes4)
    {
        if (sender != i_metaVifi) revert Errors.vpAMM__UnauthorizedvpAMMLiquidity(sender);
        return this.beforeAddLiquidity.selector;
    }

    /// @dev Refuses every sender, the core included, since the core never donates.
    function _beforeDonate(address sender, PoolKey calldata, uint256, uint256, bytes calldata)
        internal
        pure
        override
        returns (bytes4)
    {
        revert Errors.vpAMM__UnauthorizedvpAMMDonation(sender);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Internal functions                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The core is the only caller of deposit and withdraw, and the key must name this hook.
    function _onlyCoreFor(PoolKey calldata key) internal view {
        if (msg.sender != i_metaVifi) revert Errors.vpAMM__UnauthorizedvpAMMLiquidity(msg.sender);
        if (address(key.hooks) != address(this)) revert Errors.vpAMM__KeyNotThisHook();
    }

    /// @dev Reverts unless (a0, a1) sits on the ratio of (p0, p1): the two cross products differ by less than
    /// the larger reference reserve. A pair with no reference at all, a pool never seeded, passes.
    function _requireOnPrice(uint256 a0, uint256 a1, uint256 p0, uint256 p1) internal pure {
        if (p0 == 0 && p1 == 0) return;
        uint256 left = a0 * p1;
        uint256 right = a1 * p0;
        uint256 skew = left > right ? left - right : right - left;
        uint256 allowed = Math.max(p0, p1);
        if (skew >= allowed) revert Errors.vpAMM__SliceOffPrice(skew, allowed);
    }

    /// @dev A pool is empty or holds both legs.
    function _requireBalanced(uint128 reserve0, uint128 reserve1) internal pure {
        if ((reserve0 == 0) != (reserve1 == 0)) revert Errors.vpAMM__ReservesUnbalanced(reserve0, reserve1);
    }

    /// @dev The hook's claims on currency must cover its reserve of it.
    function _requireClaims(V4Currency currency, uint256 reserve) internal view {
        uint256 claims = poolManager.balanceOf(address(this), currency.toId());
        if (claims < reserve) revert Errors.vpAMM__ClaimsShort(claims, reserve);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Getter functions                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IvpAMMHook
    function reserves(PoolId id) external view returns (uint256 reserve0, uint256 reserve1) {
        DataTypes.PoolReserves memory r = reservesOf[id];
        return (r.reserve0, r.reserve1);
    }

    /// @inheritdoc IvpAMMHook
    function priceReserves(PoolId id) public view returns (uint256 reserve0, uint256 reserve1) {
        DataTypes.PoolReserves memory p = lastPriceOf[id];
        if (p.reserve0 == 0) p = reservesOf[id];
        return (p.reserve0, p.reserve1);
    }

    /// @inheritdoc IvpAMMHook
    function metaVifi() external view returns (address) {
        return i_metaVifi;
    }

    function getHookPermissions() public pure override returns (Hooks.Permissions memory p) {
        p.beforeInitialize = true;
        p.beforeAddLiquidity = true;
        p.beforeSwap = true;
        p.beforeDonate = true;
    }
}
