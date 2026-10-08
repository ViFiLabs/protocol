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
    /// @dev A withdrawal removes the same fraction of basis as of the admitted value.
    /// The admitted value is capped BEFORE this calculation. An uncapped venue value must
    /// never determine the basis: a donation could then preserve an unlimited gain allowance.
    uint256 public override principal; // USDC 6 decimals.

    /// @dev An argument rather than a constant, so one adapter bytecode serves Base mainnet and
    /// Base Sepolia, whose USDC deployments differ. `ERC4626Adapter` proves it matches the vault.
    constructor(address _metaVifi, address _usdc) {
        require(_metaVifi != address(0), Errors.AYCAdapter__ZeroMetaVifi());
        require(_usdc != address(0), Errors.AYCAdapter__ZeroUsdc());
        i_metaVifi = _metaVifi;
        i_usdc = IERC20(_usdc);
    }
}
