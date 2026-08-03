// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Actions} from "src/libraries/Actions.sol";
import {ActionConstants} from "src/libraries/ActionConstants.sol";
import {Errors} from "src/utils/Errors.sol";
import {RouterFixtures} from "test/utils/RouterFixtures.sol";

/// @notice Plan-shape enforcement and recipient mapping in the action engine.
contract BaseActionsRouterTest is RouterFixtures {
    function test_executeActions_revertsOnActionsParamsLengthMismatch() public {
        uint256[] memory actions = new uint256[](1);
        bytes[] memory params = new bytes[](0);
        vm.expectRevert(abi.encodeWithSelector(Errors.VFR__ActionsParamsLengthMismatch.selector, 1, 0));
        productionRouter.execute(abi.encode(actions, params), block.timestamp);
    }

    function test_mapRecipient_resolvesSentinels() public {
        _executeOne(decoder, Actions.TAKE_ALL, abi.encode(CCY_A, ActionConstants.MSG_SENDER, uint256(0)));
        assertEq(decoder.lastAddress(), address(this));

        _executeOne(decoder, Actions.TAKE_ALL, abi.encode(CCY_A, ActionConstants.ADDRESS_THIS, uint256(0)));
        assertEq(decoder.lastAddress(), address(decoder));
    }
}
