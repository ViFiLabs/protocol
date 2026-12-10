// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {VARQLibCollectCopy} from "./VARQLibCollectCopy.sol";

// The contraction's collect step on a scene of its own: this contract stands in for the core, holds the tokens and is
// paid by its caller's callback; the entry forwards its arguments unchanged.
contract VARQCollectHarness {
    function collect(address token, bytes32 id, uint256 owed, bytes calldata data) external {
        VARQLibCollectCopy.collectStep(IERC20(token), id, owed, data);
    }
}
