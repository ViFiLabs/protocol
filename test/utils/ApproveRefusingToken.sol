// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice An ERC-20 whose `approve` returns false and sets nothing, as some tokens do instead of reverting.
/// Test-only, never deployed on any chain.
/// @dev The adversarial side of the allowance boundary in the AYC adapter constructors: a raw `approve` call
/// ignores the return value, so only a checked allowance makes such a token fail loudly.
contract ApproveRefusingToken is ERC20 {
    constructor() ERC20("Approve Refusing", "REF") {}

    function approve(address, uint256) public pure override returns (bool) {
        return false;
    }
}
