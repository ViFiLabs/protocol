// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IBeacon} from "@openzeppelin/contracts/proxy/beacon/IBeacon.sol";
import {DataTypes} from "src/utils/DataTypes.sol";

/// @notice The beacon of one kind of hook. It names the logic that every proxy of that kind runs, and it deploys
/// and lists those proxies
/// @dev The ssAMM, VARQ and vpAMM hooks each have their own. A beacon itself cannot be upgraded
interface IHookBeacon is IBeacon {
    /// @notice Every proxy of this beacon now runs implementation
    event Upgraded(address indexed implementation);

    /// @notice The beacon deployed proxy and listed it
    event ProxyDeployed(address indexed proxy, bytes32 salt);

    /// @notice Returns the proxy for salt and config, deploying it first if it is not there yet
    /// @dev Open to anyone. The beacon builds the initialize call from config, so the caller supplies no call data.
    /// The address depends on this beacon, salt and config and not on the logic, so a proxy deployed before an
    /// upgrade is returned as it is, without another initialize. Its address must carry the hook's permission bits,
    /// so mine salt for them over the creation code: a BeaconProxy of this beacon that calls initialize(config). The
    /// proxy may have been deployed by another caller and may be in use already
    /// @param salt The CREATE2 salt
    /// @param config The hook's parameters, passed to its initialize
    /// @return proxy The listed proxy
    function deploy(bytes32 salt, bytes calldata config) external returns (address proxy);

    /// @notice Sets the logic that every proxy of this beacon runs, from the next call on
    /// @dev Only the core's upgrader, and not inside a v4 lock. The logic must be built for this beacon's kind and
    /// core, must be the logic contract itself and not a proxy of it, and its address must carry the hook's bits. The
    /// beacon cannot check that the logic has initialize: without it, deploy reverts until the next upgrade
    /// @param next The new logic
    function upgradeTo(address next) external;

    /// @notice Returns the logic that every proxy of this beacon runs
    function implementation() external view override returns (address);

    /// @notice Returns whether this beacon deployed proxy
    /// @dev It says only where the proxy came from. Anyone may have it deployed with any config, so it does not
    /// say that the core admitted the hook or that its parameters are acceptable
    /// @param proxy The address to look up
    function isProxy(address proxy) external view returns (bool);
}
