// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Actions} from "src/libraries/Actions.sol";
import {ActionConstants} from "src/libraries/ActionConstants.sol";
import {RouterFixtures} from "test/utils/RouterFixtures.sol";

/// @notice Freezes the append-only action wire format: code numbering, params
/// tuple shapes, and the shared sentinels.
/// @dev Two independent gates: the snapshot freeze catches a renumber, the
/// golden literal blobs catch a tuple edit — both survive a plain recompile.
contract ActionsTest is RouterFixtures {
    function test_actions_snapshotFreeze() public {
        vm.snapshotValue("Actions.EXPAND", Actions.EXPAND);
        vm.snapshotValue("Actions.CONTRACT", Actions.CONTRACT);
        vm.snapshotValue("Actions.SWAP", Actions.SWAP);
        vm.snapshotValue("Actions.MODIFY_LIQUIDITY", Actions.MODIFY_LIQUIDITY);
        vm.snapshotValue("Actions.CLAIM", Actions.CLAIM);
        vm.snapshotValue("Actions.SETTLE_ALL", Actions.SETTLE_ALL);
        vm.snapshotValue("Actions.TAKE_ALL", Actions.TAKE_ALL);
    }

    function test_actionConstants_snapshotFreeze() public {
        vm.snapshotValue("ActionConstants.OPEN_DELTA", ActionConstants.OPEN_DELTA);
        vm.snapshotValue("ActionConstants.MSG_SENDER", uint256(uint160(ActionConstants.MSG_SENDER)));
        vm.snapshotValue("ActionConstants.ADDRESS_THIS", uint256(uint160(ActionConstants.ADDRESS_THIS)));
    }

    function test_actions_goldenParamsEncoding() public {
        // Literal ABI words freeze tuple order independently of `abi.encode`.
        bytes memory pair = hex"0000000000000000000000000000000000000000000000000000000000000011"
            hex"0000000000000000000000000000000000000000000000000000000000000022";
        _decode(Actions.EXPAND, pair);
        assertEq(decoder.lastCcy(), bytes32(uint256(0x11)));
        assertEq(decoder.lastAmount(), 0x22);

        _decode(Actions.CONTRACT, pair);
        assertEq(decoder.lastCcy(), bytes32(uint256(0x11)));
        assertEq(decoder.lastAmount(), 0x22);

        bytes memory swapBlob = hex"0000000000000000000000000000000000000000000000000000000000000011"
            hex"0000000000000000000000000000000000000000000000000000000000000033"
            hex"0000000000000000000000000000000000000000000000000000000000000001"
            hex"0000000000000000000000000000000000000000000000000000000000000022";
        _decode(Actions.SWAP, swapBlob);
        assertEq(decoder.lastCcy(), bytes32(uint256(0x11)));
        assertEq(decoder.lastWrapper(), bytes32(uint256(0x33)));
        assertTrue(decoder.lastDirection());
        assertEq(decoder.lastAmount(), 0x22);

        bytes memory modifyBlob = hex"0000000000000000000000000000000000000000000000000000000000000011"
            hex"0000000000000000000000000000000000000000000000000000000000000033"
            hex"0000000000000000000000000000000000000000000000000000000000000003"
            hex"0000000000000000000000000000000000000000000000000000000000001234";
        _decode(Actions.MODIFY_LIQUIDITY, modifyBlob);
        assertEq(decoder.lastCcy(), bytes32(uint256(0x11)));
        assertEq(decoder.lastWrapper(), bytes32(uint256(0x33)));
        assertEq(decoder.lastSharesDelta(), 3);
        assertEq(decoder.lastAddress(), address(0x1234));

        _decode(Actions.CLAIM, pair);
        assertEq(decoder.lastCcy(), bytes32(uint256(0x11)));
        assertEq(decoder.lastAmount(), 0x22);

        _decode(Actions.SETTLE_ALL, pair);
        assertEq(decoder.lastKey(), bytes32(uint256(0x11)));
        assertEq(decoder.lastAmount(), 0x22);
        assertEq(decoder.lastAddress(), address(this));

        bytes memory takeBlob = hex"0000000000000000000000000000000000000000000000000000000000000011"
            hex"0000000000000000000000000000000000000000000000000000000000001234"
            hex"0000000000000000000000000000000000000000000000000000000000000022";
        _decode(Actions.TAKE_ALL, takeBlob);
        assertEq(decoder.lastKey(), bytes32(uint256(0x11)));
        assertEq(decoder.lastAddress(), address(0x1234));
        assertEq(decoder.lastAmount(), 0x22);
    }

    function _decode(uint256 action, bytes memory params) private {
        _executeOne(decoder, action, params);
    }
}
