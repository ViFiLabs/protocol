// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {BaseHook} from "@uniswap-hooks/src/base/BaseHook.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {StateLibrary} from "v4-core/src/libraries/StateLibrary.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "v4-core/src/types/BeforeSwapDelta.sol";
import {PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "v4-core/src/types/PoolOperation.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {Errors} from "src/utils/Errors.sol";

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
/// initialize a pool naming it, only MetaVifi may swap or add liquidity, and no one may donate
/// @dev v4 passes a hook the address that called swap or modifyLiquidity, not the one that unlocked. The
/// core makes both calls itself, whoever holds the lock, so admitting only MetaVifi covers every
/// protocol path and refuses every other caller.
/// @dev Holds no per-pool state. Removal needs no check: only a position's owner can shrink it, and the
/// core is the only owner.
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
contract vpAMMHook is BaseHook {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    /// @notice An address other than the core's bound factory tried to initialize a pool naming this hook
    error UnauthorizedvpAMMInitialize(address sender);
    /// @notice An address other than the core tried to swap the vpAMM
    error UnauthorizedvpAMMSwap(address sender);
    /// @notice An address other than the core tried to add liquidity to the vpAMM
    error UnauthorizedvpAMMLiquidity(address sender);
    /// @notice Someone tried to donate to the vpAMM; every sender is refused
    error UnauthorizedvpAMMDonation(address sender);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     State variables                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The one address this hook admits.
    address internal immutable i_metaVifi;

    /// @dev Takes only the PoolManager and the core, so the hook is mined after the core is deployed and
    /// before the factory, which takes the hook's address.
    constructor(IPoolManager _poolManager, address _metaVifi) BaseHook(_poolManager) {
        i_metaVifi = _metaVifi;
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          Hooks                             */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Admits only the core's bound factory, so no one can open a currency's vpAMM before genesis does.
    function _beforeInitialize(address sender, PoolKey calldata, uint160) internal view override returns (bytes4) {
        if (sender != MetaVifi(i_metaVifi).factory()) revert UnauthorizedvpAMMInitialize(sender);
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
        if (sender != i_metaVifi) revert UnauthorizedvpAMMSwap(sender);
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
        if (sender != i_metaVifi) revert UnauthorizedvpAMMLiquidity(sender);
        return this.beforeAddLiquidity.selector;
    }

    /// @dev Refuses every sender, the core included, since the core never donates.
    function _beforeDonate(address sender, PoolKey calldata, uint256, uint256, bytes calldata)
        internal
        pure
        override
        returns (bytes4)
    {
        revert UnauthorizedvpAMMDonation(sender);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                   Getter functions                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice Returns the core this hook admits; the factory checks it is the core it registers into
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
