// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {PoolId} from "v4-core/src/types/PoolId.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @dev The state of vpAMMHook. It lives in each proxy and every later logic reads it, so new variables go at the
/// end and none is reordered or removed. An upgrade calls nothing on a proxy, so a later logic must read zero as a
/// valid value of each new variable
abstract contract vpAMMHookStorage {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Storage Variables                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Each pool's reserves, in the key's currency order.
    mapping(PoolId id => DataTypes.PoolReserves) internal reservesOf;

    /// @dev The pair a pool's price is read from while it is empty or holds under VPAMM_DUST on a leg. Unset
    /// when its currency0 half is zero.
    mapping(PoolId id => DataTypes.PoolReserves) internal lastPriceOf;
}
