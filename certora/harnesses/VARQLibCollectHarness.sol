// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {VARQLib} from "src/lib/VARQLib.sol";

// The expansion's collect step as MetaVifi.expansion runs it: the library's own external collect, by delegatecall on
// this contract, which stands in for the core and is paid by its caller's callback.
contract VARQLibCollectHarness {
    function collect(address token, bytes32 id, uint256 owed, bytes calldata data) external {
        VARQLib.collect(IERC20(token), id, owed, data);
    }
}
