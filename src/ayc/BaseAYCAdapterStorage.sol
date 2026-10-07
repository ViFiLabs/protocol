// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {Errors} from "src/utils/Errors.sol";

abstract contract BaseAYCAdapterStorage is IBaseAYCAdapter {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Storage Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    address internal immutable i_metaVifi;
    IERC20 internal immutable i_usdc;

    /// @inheritdoc IBaseAYCAdapter
    uint256 public override principal; // USDC 6 decimals.

    constructor(address _metaVifi, address _usdc) {
        require(_metaVifi != address(0), Errors.AYCAdapter__ZeroMetaVifi());
        require(_usdc != address(0), Errors.AYCAdapter__ZeroUsdc());
        i_metaVifi = _metaVifi;
        i_usdc = IERC20(_usdc);
    }
}
