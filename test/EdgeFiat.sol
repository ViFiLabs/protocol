// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice Test-only six-decimal rwaFiat stand-in. A suite etches its code at an address above every vFiat, so the
/// vFiat sorts first in the ssAMM pool: the real cNGN sorts the other way, and this flips the stored reserve order
contract EdgeFiat is ERC20 {
    constructor() ERC20("Edge Fiat", "EFIAT") {}

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}
