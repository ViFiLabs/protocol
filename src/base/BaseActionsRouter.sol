// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {SafeCallback} from "src/base/SafeCallback.sol";
import {IMsgSender} from "src/interfaces/IMsgSender.sol";
import {PlanDecoder} from "src/libraries/PlanDecoder.sol";
import {ActionConstants} from "src/libraries/ActionConstants.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Abstract action-plan engine for ViFiCore.
/// @dev Descends from v4-periphery's `base/BaseActionsRouter.sol`. ViFi unlocks
/// `IViFiCore`, decodes uint256 action codes, and dispatches its own append-only
/// table.
abstract contract BaseActionsRouter is IMsgSender, SafeCallback {
    using PlanDecoder for bytes;

    /// @dev Opens one core session and forwards the encoded action plan.
    /// @param unlockData `abi.encode(uint256[] actions, bytes[] params)`.
    /// @return The callback result returned by ViFiCore.
    function _executeActions(bytes calldata unlockData) internal returns (bytes memory) {
        return i_core.unlock(unlockData);
    }

    /// @dev Decodes and executes the plan delivered by ViFiCore inside the lock.
    function _unlockCallback(bytes calldata data) internal virtual override returns (bytes memory) {
        (uint256[] memory actions, bytes[] memory params) = data.decodePlan();
        _executeActionsWithoutUnlock(actions, params);
        return "";
    }

    /// @dev Dispatches each action with its matching params blob in order.
    function _executeActionsWithoutUnlock(uint256[] memory actions, bytes[] memory params) internal {
        uint256 numActions = actions.length;
        require(numActions == params.length, Errors.VFR__ActionsParamsLengthMismatch(numActions, params.length));

        for (uint256 i = 0; i < numActions; i++) {
            _handleAction(actions[i], params[i]);
        }
    }

    /// @dev Decodes and dispatches one append-only action code.
    function _handleAction(uint256 action, bytes memory params) internal virtual;

    /// @inheritdoc IMsgSender
    function msgSender() public view virtual returns (address) {
        return _storedMsgSender();
    }

    /// @dev Resolves caller/router recipient sentinels; other addresses pass through.
    function _mapRecipient(address recipient) internal view returns (address) {
        if (recipient == ActionConstants.MSG_SENDER) return msgSender();
        if (recipient == ActionConstants.ADDRESS_THIS) return address(this);
        return recipient;
    }
}
