// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {VifiUSDC} from "src/VifiUSDC.sol";
import {Dollars} from "src/utils/Money.sol";

/// @notice Test-only core boundary for VifiUSDC read-surface tests.
contract MockVifiUSDCCore {
    address public immutable usdc;

    uint256 internal navValue;
    bool internal navDisabled;

    constructor(address _usdc) {
        usdc = _usdc;
    }

    function setNav(uint256 newNav) external {
        navValue = newNav;
    }

    function setNavDisabled(bool disabled) external {
        navDisabled = disabled;
    }

    function nav() external view returns (Dollars) {
        require(!navDisabled, "MockVifiUSDCCore: nav disabled");
        return Dollars.wrap(navValue);
    }
}

/// @notice Test-only share supply seam for the read surface that precedes deposits.
contract VifiUSDCHarness is VifiUSDC {
    constructor(IViFiCore _core, IERC20Metadata _usdc, address _owner, address _curator, address _guardian)
        VifiUSDC(_core, _usdc, _owner, _curator, _guardian)
    {}

    function mintShares(address to, uint256 shares) external {
        _mint(to, shares);
    }
}
