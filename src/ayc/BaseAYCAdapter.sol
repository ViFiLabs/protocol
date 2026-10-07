// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {BaseAYCAdapterStorage} from "src/ayc/BaseAYCAdapterStorage.sol";
import {IBaseAYCAdapter} from "src/interfaces/IBaseAYCAdapter.sol";
import {IAYCRegistry} from "src/interfaces/IAYCRegistry.sol";
import {DataTypes} from "src/utils/DataTypes.sol";
import {Errors} from "src/utils/Errors.sol";

/// @notice Core-facing USDC accounting shared by synchronous AYC venues.
/// @dev The gain ceiling is read from the core's fixed admission row. Basis reduction uses
/// capped value (#257), so donations cannot renew the allowance through withdrawals.
abstract contract BaseAYCAdapter is BaseAYCAdapterStorage, ReentrancyGuardTransient {
    using SafeERC20 for IERC20;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                    Modifiers Definition                    */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    modifier onlyMetaVifi() {
        _onlyMetaVifi();
        _;
    }

    constructor(address _metaVifi, address _usdc) BaseAYCAdapterStorage(_metaVifi, _usdc) {}

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     External functions                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IBaseAYCAdapter
    function deposit(uint256 usdcIn) external onlyMetaVifi nonReentrant {
        principal += usdcIn;
        i_usdc.safeTransferFrom(msg.sender, address(this), usdcIn);
        _deploy(usdcIn);
    }

    /// @inheritdoc IBaseAYCAdapter
    function withdrawExact(uint256 usdcOut, address to) external onlyMetaVifi nonReentrant returns (uint256 consumed) {
        uint256 value = usdcOut == 0 ? 0 : valuationInUSDC();
        uint256 beforeBalance = i_usdc.balanceOf(to);
        if (usdcOut != 0) {
            principal = usdcOut >= value ? 0 : Math.mulDiv(principal, value - usdcOut, value);
        }
        _withdraw(usdcOut, to);
        // These are post-interaction invariants. Reverting rolls back this venue's whole pull,
        // including its basis write, before the registry tries the next venue.
        uint256 received = i_usdc.balanceOf(to) - beforeBalance;
        require(received == usdcOut, Errors.AYCAdapter__PaymentMismatch(usdcOut, received));
        if (usdcOut != 0) {
            uint256 afterValue = valuationInUSDC();
            consumed = value > afterValue ? value - afterValue : 0;
        }
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Internal helpers                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    function _onlyMetaVifi() internal view {
        require(msg.sender == i_metaVifi, Errors.AYCAdapter__NotMetaVifi());
    }

    function _deploy(uint256 usdcAmount) internal virtual;
    function _withdraw(uint256 usdcAmount, address to) internal virtual;
    function _grossValueUSD() internal view virtual returns (uint256);

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                User facing Getter functions                */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @inheritdoc IBaseAYCAdapter
    function metaVifi() external view returns (address) {
        return i_metaVifi;
    }

    /// @inheritdoc IBaseAYCAdapter
    function usdc() external view returns (IERC20) {
        return i_usdc;
    }

    /// @inheritdoc IBaseAYCAdapter
    function valuationInUSDC() public view returns (uint256) {
        uint256 gross = _grossValueUSD();
        if (gross == 0 || principal == 0) return 0;
        DataTypes.AdmissionParams memory params = IAYCRegistry(i_metaVifi).admissionParams(address(this));
        uint256 ceiling = principal + Math.mulDiv(principal, params.maxGainBps, 10_000);
        return gross < ceiling ? gross : ceiling;
    }

    /// @inheritdoc IBaseAYCAdapter
    function isSynchronous() external view virtual returns (bool);
}
