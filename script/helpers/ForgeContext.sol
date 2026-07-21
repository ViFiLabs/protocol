// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {VmSafe} from "@forge-std/Vm.sol";

/// @notice Forge execution-context guards shared by every script. Never run directly.
/// @dev `VmSafe` is taken explicitly rather than inherited so this stays a plain library, usable
/// from scripts and tests alike.
library ForgeContext {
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
