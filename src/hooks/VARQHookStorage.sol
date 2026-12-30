// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {PoolKey} from "v4-core/src/types/PoolKey.sol";

/// @dev The state of VARQHook. It lives in each proxy and every later logic reads it, so new variables go at the
/// end and none is reordered or removed. An upgrade calls nothing on a proxy, so a later logic must read zero as a
/// valid value of each new variable
abstract contract VARQHookStorage {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Storage Variables                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev The one key this hook serves, written by _beforeInitialize.
    PoolKey internal boundKey;

    /// @notice The currency this pool trades, written once by the factory through bind
    bytes32 public currencyId;
}
