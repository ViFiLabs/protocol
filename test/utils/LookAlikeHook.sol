// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {PoolKey} from "v4-core/src/types/PoolKey.sol";

/// @dev A contract that reports an honest hook's settings through the getters the factory and the
/// core read, and is not the first-party hook. Its code is etched at an address whose low bits are
/// the hook's permission flags.
contract LookAlikeHook {
    uint256 public immutable amplification;
    uint256 public immutable commitmentLock;
    address public immutable metaVifi;
    address public immutable usdc;

    constructor(uint256 a, uint256 tau, address core, address usdc_) {
        amplification = a;
        commitmentLock = tau;
        metaVifi = core;
        usdc = usdc_;
    }

    function currencyId() external pure returns (bytes32) {
        return bytes32(0);
    }

    function poolKey() external pure returns (PoolKey memory key) {
        return key;
    }
}
