// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {Test} from "@forge-std/Test.sol";
import {PlanDecoderWrapper} from "test/utils/PlanDecoderWrapper.sol";

/// @notice Round-trip and adversarial coverage for the plan decoder.
contract PlanDecoderTest is Test {
    PlanDecoderWrapper internal wrapper;

    function setUp() public {
        wrapper = new PlanDecoderWrapper();
    }

    function test_decodePlan_roundTripsPlan() public view {
        uint256[] memory actions = new uint256[](2);
        actions[0] = 5;
        actions[1] = 6;
        bytes[] memory params = new bytes[](2);
        params[0] = abi.encode(bytes32(uint256(0x11)), uint256(0x22));
        params[1] = abi.encode(bytes32(uint256(0x33)), address(0x1234), uint256(0x44));

        (uint256[] memory outActions, bytes[] memory outParams) = wrapper.decodePlan(abi.encode(actions, params));

        assertEq(outActions.length, 2);
        assertEq(outActions[0], 5);
        assertEq(outActions[1], 6);
        assertEq(outParams.length, 2);
        assertEq(outParams[0], params[0]);
        assertEq(outParams[1], params[1]);
    }

    function test_decodePlan_roundTripsEmptyPlan() public view {
        (uint256[] memory outActions, bytes[] memory outParams) =
            wrapper.decodePlan(abi.encode(new uint256[](0), new bytes[](0)));

        assertEq(outActions.length, 0);
        assertEq(outParams.length, 0);
    }

    function test_decodePlan_revertsOnTruncatedData() public {
        uint256[] memory actions = new uint256[](1);
        bytes[] memory params = new bytes[](1);
        params[0] = abi.encode(uint256(1));
        bytes memory wellFormed = abi.encode(actions, params);

        bytes memory truncated = new bytes(wellFormed.length - 1);
        for (uint256 i = 0; i < truncated.length; i++) {
            truncated[i] = wellFormed[i];
        }

        vm.expectRevert();
        wrapper.decodePlan(truncated);
    }

    function test_decodePlan_revertsOnQuoteShapedData() public {
        // The quote payload `(uint256, bytes, bytes32)` is not a valid plan.
        bytes memory quoteShaped = abi.encode(uint256(0), abi.encode(bytes32(uint256(0x11)), uint256(1)), bytes32(0));

        vm.expectRevert();
        wrapper.decodePlan(quoteShaped);
    }
}
