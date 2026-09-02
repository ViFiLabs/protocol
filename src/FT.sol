// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice The fiat-tracking leg of a split, minted only by the core.
/// @dev 18 decimals regardless of the corridor's fiat convention: the core's maths is
/// WAD-native and converts at the boundary, so the token never carries a scale.
contract FT is ERC20 {
    error NotMetaVifi();

    address public immutable core;

    constructor(string memory name_, string memory symbol_, address core_) ERC20(name_, symbol_) {
        core = core_;
    }

    modifier onlyCore() {
        if (msg.sender != core) revert NotMetaVifi();
        _;
    }

    function mint(address to, uint256 amount) external onlyCore {
        _mint(to, amount);
    }

    function burn(address from, uint256 amount) external onlyCore {
        _burn(from, amount);
    }
}
