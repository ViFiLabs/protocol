// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice One leg of a split: an 18-decimal ERC20 that only the core may mint or burn.
/// @dev 18 decimals whatever the fiat: the core works in WAD and converts at its boundary.
/// @dev FT and RT stay two types on purpose. The core and the factory hold the pair as FT and RT, so the
/// compiler rejects a swapped pair that one shared type would accept.
/// @dev Each leg implements the gate and declares the error, because Solidity does not resolve an inherited
/// error through the derived contract's name.
abstract contract SplitLeg is ERC20 {
    address internal immutable metaVifi;

    constructor(string memory name_, string memory symbol_, address metaVifi_) ERC20(name_, symbol_) {
        metaVifi = metaVifi_;
    }

    /// @dev Implemented by each leg, so each leg owns the error it reverts with.
    function _onlyMetaVifi() internal view virtual;

    modifier onlyMetaVifi() {
        _onlyMetaVifi();
        _;
    }

    /// @notice Mints this leg to a recipient; only the core may call
    /// @dev Reverts with the leg's NotMetaVifi for any other caller
    /// @param to The account that receives the tokens
    /// @param amount The tokens to mint, 18 dp
    function mint(address to, uint256 amount) external onlyMetaVifi {
        _mint(to, amount);
    }

    /// @notice Burns this leg from a holder without an allowance; only the core may call
    /// @dev Spends no allowance: the core burns from its own balance, or from a holder settling a
    /// termination claim. Reverts with the leg's NotMetaVifi for any other caller, and when from holds less
    /// than amount
    /// @param from The account whose tokens are burned
    /// @param amount The tokens to burn, 18 dp
    function burn(address from, uint256 amount) external onlyMetaVifi {
        _burn(from, amount);
    }
}
