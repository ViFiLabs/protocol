// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {stdJson} from "@forge-std/StdJson.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";
import {IViFiCore} from "src/interfaces/IViFiCore.sol";
import {ViFiRouter} from "src/ViFiRouter.sol";
import {Addresses} from "script/helpers/Addresses.sol";

/// @notice Deploy logic for `ViFiRouter`, shared by its script and test suite.
library ViFiRouterDeploy {
    using stdJson for string;

    uint256 internal constant BASE_CHAIN_ID = 8453;
    uint256 internal constant BASE_SEPOLIA_CHAIN_ID = 84532;

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                       Configuration                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev A deployed core is produced state, so the router resolves it from
    /// Foundry's committed run-latest artifact rather than TOML or an env var.
    function resolveCore(string memory broadcastJson) internal pure returns (IViFiCore core) {
        core = IViFiCore(broadcastJson.readAddress(".transactions[0].contractAddress"));
        require(address(core) != address(0), "router: core unset");
    }

    /// @dev Returns canonical USDC for a supported deployment chain.
    function resolveUsdc(uint256 chainId) internal pure returns (address usdc) {
        if (chainId == BASE_CHAIN_ID) return Addresses.USDC_BASE;
        if (chainId == BASE_SEPOLIA_CHAIN_ID) return Addresses.USDC_BASE_SEPOLIA;
        revert("router: unsupported chain");
    }

    /// @dev Returns the committed ViFiCore broadcast artifact path for `chainId`.
    function coreBroadcastPath(uint256 chainId) internal pure returns (string memory) {
        return string.concat("broadcast/DeployViFiCore.s.sol/", Strings.toString(chainId), "/run-latest.json");
    }

    /*´:°•.°+.*•´.*:˚.°*.˚•´.°:°•.°•.*•´.*:˚.°*.˚•´.°:°•.°+.*•´.*:*/
    /*                        Deploy logic                        */
    /*.•°:°.´+˚.*°.˚:*.´•*.+°.•°:´*.´•*.•°.•°:°.´:•˚°.*°.˚:*.´+°.•*/

    /// @dev Deploys a router bound to the supplied core and USDC token.
    function deploy(IViFiCore core, address usdc) internal returns (ViFiRouter router) {
        router = new ViFiRouter(core, usdc);
    }

    /// @dev Reverts unless deployed bytecode and immutable wiring match intent.
    function verify(ViFiRouter router, IViFiCore core, address usdc) internal view {
        require(address(router).code.length > 0, "router: no code");
        require(address(router.core()) == address(core), "router: core");
        require(router.usdc() == usdc, "router: usdc");
    }
}
