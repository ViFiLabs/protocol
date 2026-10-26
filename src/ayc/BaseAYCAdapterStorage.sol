// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {Errors} from "src/utils/Errors.sol";

abstract contract BaseAYCAdapterStorage is IBaseAYCAdapter {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Storage Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @notice The only address that may move this venue's money.
    address internal immutable i_metaVifi;
    IERC20 internal immutable i_usdc;

    /// @inheritdoc IBaseAYCAdapter
    /// @dev A withdrawal cuts it by the share of the capped value paid out. The raw venue value must never
    /// set it, or tokens sent to the adapter could keep a gain allowance alive
    uint256 public override principal; // USDC 6 decimals.

    /// @dev USDC is an argument, so one bytecode serves chains whose USDC addresses differ
    constructor(address _metaVifi, address _usdc) {
        require(_metaVifi != address(0), Errors.AYCAdapter__ZeroMetaVifi());
        require(_usdc != address(0), Errors.AYCAdapter__ZeroUsdc());
        i_metaVifi = _metaVifi;
        i_usdc = IERC20(_usdc);
    }
}
