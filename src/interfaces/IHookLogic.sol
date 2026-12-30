// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @notice What the logic of a hook behind a HookBeacon adds to upgradeId
interface IHookLogic {
    /// @notice Sets up the storage of a new hook proxy
    /// @dev The beacon makes this call once, from the new proxy's constructor, so the caller is the beacon. Anyone
    /// may ask the beacon for a proxy with any config, so it must take only a config of its exact length, and
    /// must not depend on who asked. It must not call an address taken from config, since whoever asks chooses
    /// that address. Every later logic keeps this signature: the beacon builds the call itself and cannot be
    /// changed
    /// @param config The hook's parameters, in the encoding its logic defines
    function initialize(bytes calldata config) external;
}
