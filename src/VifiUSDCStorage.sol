// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Immutable bindings and operator approvals for VifiUSDC.
/// @dev The constructor lives here because this contract declares the
/// immutables. No asset balance, NAV value, or settlement price is stored.
abstract contract VifiUSDCStorage {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Storage Variables                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Core read for the live 18d booked NAV.
    IViFiCore internal immutable i_core;

    /// @dev The 6-decimal boundary asset. The vault does not custody it.
    IERC20Metadata internal immutable i_usdc;

    /// @dev DAO timelock role. Its fee powers land after the MVP skeleton.
    address internal immutable i_owner;

    /// @dev Multisig role for bounded epoch parameters, added by a later issue.
    address internal immutable i_curator;

    /// @dev Multisig role for the protocol-wide pause, added by a later issue.
    address internal immutable i_guardian;

    /// @dev ERC-7540 approvals owned by each request controller.
    mapping(address controller => mapping(address operator => bool approved)) internal operators;

    /// @dev Exact scale from USDC-6 amounts to the 18d share and NAV domains.
    uint256 internal constant USDC_TO_WAD_SCALE = 1e12;

    /// @dev The only admitted asset decimal count for this USDC-specific vault.
    uint8 internal constant USDC_DECIMALS = 6;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         Constructor                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @param _core The ViFiCore that supplies NAV and later settlement.
    /// @param _usdc The 6-decimal USDC boundary asset.
    /// @param _owner The immutable DAO owner role.
    /// @param _curator The immutable epoch-parameter role.
    /// @param _guardian The immutable protocol-pause role.
    constructor(IViFiCore _core, IERC20Metadata _usdc, address _owner, address _curator, address _guardian) {
        require(address(_core) != address(0), Errors.VUSDC__ZeroCore());
        require(address(_usdc) != address(0), Errors.VUSDC__ZeroUsdc());
        require(_owner != address(0), Errors.VUSDC__ZeroOwner());
        require(_curator != address(0), Errors.VUSDC__ZeroCurator());
        require(_guardian != address(0), Errors.VUSDC__ZeroGuardian());

        address coreUsdc = _core.usdc();
        require(coreUsdc == address(_usdc), Errors.VUSDC__UsdcMismatch(coreUsdc, address(_usdc)));
        uint8 assetDecimals = _usdc.decimals();
        require(assetDecimals == USDC_DECIMALS, Errors.VUSDC__InvalidUsdcDecimals(assetDecimals));

        i_core = _core;
        i_usdc = _usdc;
        i_owner = _owner;
        i_curator = _curator;
        i_guardian = _guardian;
    }
}
