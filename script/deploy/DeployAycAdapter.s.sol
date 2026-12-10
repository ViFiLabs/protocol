// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {ERC4626Adapter} from "src/ayc/ERC4626Adapter.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Deploys one AYC venue's `ERC4626Adapter`. Run once per venue.
/// @dev Any key may deploy, the same as `deploy-currency-hooks`: deploying a contract carries
/// no privilege by itself. The privileged step is listing it (`propose-list-adapter`), the
/// Curator's own door, which this script does not call.
contract DeployAycAdapter is ScriptUtils {
    /// @dev Zero `suppliedVenue` takes the network default (Morpho on Base mainnet; Sky has no
    /// Base Sepolia deployment, so a testnet run must pass one, e.g. a mock ERC-4626). Any other venue
    /// must be listed in `[ayc.venues.<chainId>]` of `config.toml`: the adapter gives it an unlimited
    /// USDC approval.
    function run(address metaVifi, address suppliedVenue) external returns (ERC4626Adapter adapter) {
        _requireCode(metaVifi, "core");
        address venue = Deploy.resolveAycVenue(_config(), block.chainid, suppliedVenue);

        vm.startBroadcast(msg.sender);
        adapter = Deploy.aycAdapter(MetaVifi(metaVifi), venue);
        vm.stopBroadcast();

        console.log("MetaVifi:       %s", metaVifi);
        console.log("venue:          %s", venue);
        console.log("ERC4626Adapter: %s", address(adapter));
        console.log("pass this adapter to propose-list-adapter (ADAPTER=) to admit it.");
    }
}
