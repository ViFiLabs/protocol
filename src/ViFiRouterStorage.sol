// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Immutable and transient state shared by the ViFiRouter bases.
/// @dev Inherited once through the router's diamond-shaped base graph. The
/// caller slot is transaction-scoped EIP-1153 state and is cleared before a
/// successful execute or quote entry returns.
abstract contract ViFiRouterStorage {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Storage Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Core opened and settled by every router entrypoint.
    IViFiCore internal immutable i_core;

    /// @dev Router-side settlement fact. If the core ever binds USDC itself,
    /// deployment must verify the two bindings agree.
    address internal immutable i_usdc;

    /// @dev USDC's external-token delta key: its address widened to bytes32.
    bytes32 internal immutable i_usdcKey;

    /// @dev Dedicated transient namespace for the original plan caller.
    bytes32 internal constant MSG_SENDER_SLOT = keccak256("vifi.router.msgSender");

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Constructor                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Binds the router to one core and its USDC boundary asset.
    /// @param _core ViFiCore instance used for all sessions.
    /// @param _usdc External USDC token used by expansion and contraction.
    constructor(IViFiCore _core, address _usdc) {
        require(address(_core) != address(0), Errors.VFR__ZeroCore());
        require(_usdc != address(0), Errors.VFR__ZeroUsdc());

        i_core = _core;
        i_usdc = _usdc;
        i_usdcKey = bytes32(uint256(uint160(_usdc)));
    }

    /// @dev Records or clears the original entry caller in transient storage.
    function _setMsgSender(address originalCaller) internal {
        bytes32 slot = MSG_SENDER_SLOT;
        assembly ("memory-safe") {
            tstore(slot, originalCaller)
        }
    }

    /// @dev Returns the transient caller, or zero outside an active entry flow.
    function _storedMsgSender() internal view returns (address originalCaller) {
        bytes32 slot = MSG_SENDER_SLOT;
        assembly ("memory-safe") {
            originalCaller := tload(slot)
        }
    }
}
