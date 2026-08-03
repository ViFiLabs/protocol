// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {PlanDecoder} from "src/libraries/PlanDecoder.sol";

/// @notice Exposes `PlanDecoder`'s internal function for direct testing.
/// @dev A wrapper contract makes the calls happen in calldata, not memory,
/// matching the library's production call context.
contract PlanDecoderWrapper {
    function decodePlan(bytes calldata data) external pure returns (uint256[] memory actions, bytes[] memory params) {
        return PlanDecoder.decodePlan(data);
    }
}
