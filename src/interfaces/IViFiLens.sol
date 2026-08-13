// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {Dollars} from "src/utils/Money.sol";

/// @notice Canonical read lens over ViFiCore (spec 3.8.1, the StateView
/// pattern): unprivileged, replaceable, holding no state but the core
/// address. Decodes the published ERC-7201 namespace, the sequential v4
/// balance tables, and the computed transient delta slots into named getters.
/// @dev Every value is a LIVE read of booked ledger state. Reads move with
/// swaps and marks inside a block and MUST NOT be treated as settlement
/// prices or hard floors by integrators. A redeploy supersedes the lens
/// without any core change; consumers pin by address.
interface IViFiLens {
    /**
     * @notice The core this lens decodes.
     * @return core_ The immutable ViFiCore binding.
     */
    function core() external view returns (IViFiCore core_);

    /**
     * @notice Lens suite version, recorded per deployment (see #63 posture).
     * @return version_ Semver string, e.g. "1.0.0".
     */
    function version() external pure returns (string memory version_);

    /**
     * @notice A_U, the singleton allocatable USDC float.
     * @dev Live booked value in 18d WAD; excludes AYC positions and every
     *      VFE bucket. Not a custody read: donations do not move it.
     * @return aU The float. // 18d
     */
    function float() external view returns (Dollars aU);
}
