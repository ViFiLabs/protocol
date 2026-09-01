// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {stdToml} from "@forge-std/StdToml.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {ViFiCore} from "src/ViFiCore.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {ViFiLens} from "src/ViFiLens.sol";
import {Addresses} from "script/helpers/Addresses.sol";

/// @notice Shared deploy library: construction, configuration resolution, and
/// post-deploy verification for every ViFi deployable, one section per
/// contract.
/// @dev The v4-periphery `test/shared/Deploy.sol` shape — a plain library with
/// no forge context — homed in `script/helpers/` per section 7. Deploy scripts
/// and the test suite import the same functions, so tests exercise exactly
/// what scripts run without ever calling a script entry point. Configuration
/// readers take raw file contents as strings; the script shells own the file
/// reads.
library Deploy {
    using stdToml for string;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Configuration                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Governance comes from TOML, never from env vars, and must be set: reject an unset
    /// owner BEFORE broadcasting rather than leaving the core to revert on it downstream.
    function resolveGovernance(string memory toml) internal pure returns (address governance) {
        governance = toml.readAddress(".owner.address");
        require(governance != address(0), "config: owner.address unset");
    }

    /// @dev Returns canonical USDC for a supported deployment chain.
    function resolveUsdc(uint256 chainId) internal pure returns (address usdc) {
        if (chainId == Addresses.BASE_CHAIN_ID) return Addresses.USDC_BASE;
        if (chainId == Addresses.BASE_SEPOLIA_CHAIN_ID) return Addresses.USDC_BASE_SEPOLIA;
        revert("deploy: unsupported chain");
    }

    /// @dev Refuses a chain outside the supported deployment set. A deployable with a
    /// chain-keyed dependency gets this for free from the resolver it already calls
    /// before broadcast; one with no such dependency calls this instead, so every
    /// script refuses the same chains with the same failure. Delegates rather than
    /// restating the table: the supported set is whatever `resolveUsdc` maps.
    function requireSupportedChain(uint256 chainId) internal pure {
        resolveUsdc(chainId);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          ViFiCore                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Deploys a core governed by the supplied address and bound to the
    /// boundary asset its primitives book against. No post-deploy readback:
    /// everything a require could check here is already guaranteed by the
    /// constructor, the v4-periphery `01_PoolManager` shape. The free inputs
    /// are governance and USDC, both guarded before broadcast by
    /// `resolveGovernance` and `resolveUsdc`.
    function core(address governance, address usdc) internal returns (ViFiCore) {
        return new ViFiCore(governance, usdc);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                         ViFiRouter                         */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Deploys a router bound to the supplied core and USDC token. The
    /// one require guards the operator-supplied core address: the constructor
    /// only zero-checks, so binding a dead core would otherwise succeed
    /// silently and irrecoverably. Everything the constructor itself
    /// guarantees is not re-checked.
    function router(IViFiCore core, address usdc) internal returns (ViFiRouter) {
        require(address(core).code.length > 0, "router: core code");
        return new ViFiRouter(core, usdc);
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                          ViFiLens                          */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Deploys the read lens bound to the supplied core. The require
    /// guards the operator-supplied address: the constructor only
    /// zero-checks, so binding a dead core would otherwise succeed.
    function lens(IViFiCore core) internal returns (ViFiLens) {
        require(address(core).code.length > 0, "lens: core code");
        return new ViFiLens(core);
    }
}
