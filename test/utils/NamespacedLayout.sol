// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {AycLib} from "src/lib/AycLib.sol";
import {OtcLib} from "src/lib/OtcLib.sol";

/// @notice Test-only: declares each namespaced struct of the core's libraries as a variable, so that forge inspect
/// prints its layout for tooling/check_storage_layout.py. Nothing deploys it
/// @dev The slots here are not the ones in the proxy: each struct lives at its own namespaced location. Only the
/// members of each struct are compared
contract NamespacedLayout {
    AycLib.AycStorage internal aycStorage;
    OtcLib.OtcStorage internal otcStorage;
}
