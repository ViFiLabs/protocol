// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {console} from "@forge-std/console.sol";
import {SusdsAdapter} from "src/ayc/SusdsAdapter.sol";
import {MetaVifi} from "src/MetaVifi.sol";
import {Deploy} from "script/helpers/Deploy.sol";
import {ScriptUtils} from "script/helpers/ScriptUtils.sol";

/// @notice Deploys the sUSDS venue's `SusdsAdapter`, the second AYC venue after Morpho Prime. Base mainnet only.
/// @dev Any key may deploy, the same as `deploy-ayc-adapter`: deploying a contract carries no privilege by itself.
/// The privileged step is listing it (`propose-list-adapter`), the Curator's own door, which this script does not
/// call. The adapter takes its premium bound from `[ayc].susds_max_premium_bps` in `config.toml`, and the venue
/// has no address to pass: `Deploy.susdsAdapter` gives the adapter Base's USDC, sUSDS and PSM3.
contract DeploySusdsAdapter is ScriptUtils {
    function run(address metaVifi) external returns (SusdsAdapter adapter) {
        _requireCode(metaVifi, "core");

        vm.startBroadcast(msg.sender);
        adapter = Deploy.susdsAdapter(MetaVifi(metaVifi), _config(), block.chainid);
        vm.stopBroadcast();

        console.log("MetaVifi:       %s", metaVifi);
        console.log("SusdsAdapter:   %s", address(adapter));
        console.log("pass this adapter to propose-list-adapter (ADAPTER=) to admit it.");
    }
}
