// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {VmSafe} from "@forge-std/Vm.sol";

/// @notice Stateless chain helpers shared by every script. Never run directly.
/// @dev The single source of truth for chain-name mapping and RPC env-key derivation: a script
/// resolves addresses from `config.toml` by canonical chain NAME, so this mapping is what keys the
/// config lookup. Add a chain HERE, not inline in a script.
///
/// `VmSafe` is taken explicitly rather than inherited so this stays a plain library, usable from
/// scripts and tests alike.
library Chains {
    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                     Constant Variables                     */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    uint256 internal constant BASE_CHAIN_ID = 8453;
    uint256 internal constant BASE_SEPOLIA_CHAIN_ID = 84532;
    uint256 internal constant ANVIL_CHAIN_ID = 31337;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                      Chain resolution                      */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Canonical chain NAME for a chain id — the key every per-chain `config.toml` lookup
    /// and `Addresses.sol` constant name is built from. Reverts on an unknown chain rather than
    /// guessing, so a deploy to an unconfigured network fails before it broadcasts.
    function chainNameForChainId(uint256 chainId) internal pure returns (string memory) {
        if (chainId == BASE_CHAIN_ID) return "BASE";
        if (chainId == BASE_SEPOLIA_CHAIN_ID) return "BASE_SEPOLIA";
        if (chainId == ANVIL_CHAIN_ID) return "ANVIL";
        revert("chains: unknown chain id");
    }

    /// @dev Env key holding the RPC URL for a chain, derived from the canonical name: RPC_<NAME>.
    function rpcEnvKey(uint256 chainId) internal pure returns (string memory) {
        return string.concat("RPC_", chainNameForChainId(chainId));
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Context guards                       */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev True under `forge test` / `coverage` / `snapshot`. Scripts gate file-writes and forking
    /// on this so they stay unit-testable without touching the filesystem.
    function isTestContext(VmSafe vm_) internal view returns (bool) {
        return vm_.isContext(VmSafe.ForgeContext.TestGroup);
    }

    /// @dev True under `forge script` (dry run, broadcast or resume).
    function isScriptContext(VmSafe vm_) internal view returns (bool) {
        return vm_.isContext(VmSafe.ForgeContext.ScriptGroup);
    }

    /// @dev True ONLY under `forge script --broadcast`, i.e. a real deploy that actually landed
    /// on-chain. Gate every registry write on this, never on `isScriptContext`: a `--simulate` run
    /// is also a script context, and recording an address from a transaction that was never mined
    /// writes a fiction into the registry.
    function isBroadcastContext(VmSafe vm_) internal view returns (bool) {
        return vm_.isContext(VmSafe.ForgeContext.ScriptBroadcast);
    }
}
