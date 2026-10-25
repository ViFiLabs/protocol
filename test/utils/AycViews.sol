// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IAYCRegistry} from "src/interfaces/core/IAYCRegistry.sol";

/// @dev The core reports its AYC total and frozen sum through one view, `aycStatus`, to stay
/// under EIP-170. These read one field of it.
function aycValueOf(IAYCRegistry core) view returns (uint256 total) {
    (total,,) = core.aycStatus();
}

function aycFrozenHeldOf(IAYCRegistry core) view returns (uint256 held) {
    (,, held) = core.aycStatus();
}
