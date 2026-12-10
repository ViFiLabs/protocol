// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {BUFFER_FLOOR_DIVISOR} from "src/MetaVifi.sol";
import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";
import {ICustodian} from "src/interfaces/core/ICustodian.sol";
import {Addresses} from "script/helpers/Addresses.sol";

/// @dev The core reports its AYC total and frozen sum through one view, `aycStatus`, to stay
/// under EIP-170. These read one field of it.
function aycValueOf(IAYCRegistry metaVifi) view returns (uint256 total) {
    (total,,) = metaVifi.aycStatus();
}

function aycFrozenHeldOf(IAYCRegistry metaVifi) view returns (uint256 held) {
    (,, held) = metaVifi.aycStatus();
}

/// @dev The buffer floor `deployIdle` leaves idle, one percent of `navL()`, USDC 6 dp.
function idleFloorOf(ICustodian metaVifi) view returns (uint256) {
    return metaVifi.navL() / BUFFER_FLOOR_DIVISOR;
}

/// @dev The most `deployIdle` takes now: every idle USDC dollar above the buffer floor.
function deployableIdleOf(ICustodian metaVifi) view returns (uint256) {
    return IERC20(Addresses.USDC).balanceOf(address(metaVifi)) - idleFloorOf(metaVifi);
}
